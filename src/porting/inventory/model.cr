require "digest/sha256"
require "json"
require "set"

module Porting::Inventory
  # The adapter that produced a snapshot or will read a file.
  enum Format
    LegacyTSV
    JSON
  end

  # The exact source bytes used to produce a read-only snapshot.
  record Provenance, format : Format, source : String, sha256 : String do
    def self.for_content(format : Format, source : String, content : String) : self
      new(format, source, Digest::SHA256.hexdigest(content))
    end
  end

  # Optional declared discovery scope. An absent list leaves that part unspecified.
  struct Scope
    include JSON::Serializable

    @include_paths : Array(String)?
    @exclude_patterns : Array(String)?

    def initialize(include_paths : Array(String)? = nil, exclude_patterns : Array(String)? = nil)
      @include_paths = include_paths.try(&.dup)
      @exclude_patterns = exclude_patterns.try(&.dup)
    end

    def include_paths : Array(String)?
      @include_paths.try(&.dup)
    end

    def exclude_patterns : Array(String)?
      @exclude_patterns.try(&.dup)
    end
  end

  # Optional source identity and extraction inputs recorded with the ledger.
  record Baseline,
    source_revision : String? = nil,
    source_manifest_sha256 : String? = nil,
    parser_mode : String? = nil do
    include JSON::Serializable
  end

  # Declared schema version, kind vocabulary and scope. Legacy declarations
  # can leave these values unspecified.
  struct Schema
    getter version : Int32?
    getter scope : Scope?
    getter baseline : Baseline?
    @declared_kinds : Array(String)?

    def initialize(@version : Int32? = nil, declared_kinds : Array(String)? = nil,
                   @scope : Scope? = nil, @baseline : Baseline? = nil)
      @declared_kinds = declared_kinds.try(&.dup)
    end

    def declared_kinds : Array(String)?
      @declared_kinds.try(&.dup)
    end
  end

  # Stable failure categories for the inventory read contract.
  enum DiagnosticCode
    MalformedInput
    UnsupportedSchema
    DuplicateSourceID
    InvalidAlias
    ArchiveMismatch
    ReadFailed
  end

  # A position denotes a physical TSV line or a one-based JSON row ordinal.
  record Diagnostic,
    code : DiagnosticCode,
    source : String,
    message : String,
    position : Int32? = nil,
    previous_position : Int32? = nil

  # Validation error used by adapters before constructing a read failure.
  class Invalid < ArgumentError
    getter diagnostic : Diagnostic

    def initialize(@diagnostic : Diagnostic)
      super(@diagnostic.message)
    end
  end

  # Validation shared by the structure readers of a portable document.
  private record FieldReader, source : String, position : Int32? = nil do
    def optional_string(fields : Hash(String, JSON::Any), name : String) : String?
      value = fields[name]?
      return if value.nil? || value.raw.nil?

      value.as_s? || invalid("Expected #{name} to be a string")
    end

    def string(fields : Hash(String, JSON::Any), name : String) : String
      optional_string(fields, name) || invalid("Missing #{name} string")
    end

    def nonblank_string(fields : Hash(String, JSON::Any), name : String) : String
      value = string(fields, name)
      invalid("Blank #{name}") if value.blank?
      value
    end

    def invalid(message : String) : NoReturn
      raise Invalid.new(Diagnostic.new(DiagnosticCode::MalformedInput, source, message, position))
    end
  end

  # Description of a declaration. The row's ID remains an opaque exact key.
  record Subject, kind : String, language : String? = nil, name : String? = nil

  # A recorded workflow decision. Its status preserves values written by the ledger author.
  record Decision, recorded_status : String, notes : String? = nil

  # A locator for implementation, tests, evidence or another declared role.
  record Reference, role : String, locator : String, scheme : String

  # A ledger row and its recorded decision. Raw values retain structured data
  # and distinguish explicit null from an absent field.
  struct Row
    getter id : String
    getter subject : Subject
    getter decision : Decision
    getter position : Int32
    @legacy_columns : Array(String)?
    @references : Array(Reference)

    def initialize(fields : Hash(String, JSON::Any), @position : Int32, source : String, legacy_columns : Array(String)? = nil)
      @fields = fields.clone
      @legacy_columns = legacy_columns.try(&.dup)
      reader = FieldReader.new(source, @position)
      @id = reader.nonblank_string(@fields, "id")
      subject = @fields["subject"]?.try(&.as_h?) || reader.invalid("Expected a subject object")
      decision = @fields["decision"]?.try(&.as_h?) || reader.invalid("Expected a decision object")
      @subject = Subject.new(reader.nonblank_string(subject, "kind"), reader.optional_string(subject, "language"), reader.optional_string(subject, "name"))
      @decision = Decision.new(reader.nonblank_string(decision, "recorded_status"), reader.optional_string(decision, "notes"))
      @references = read_references(reader)
    end

    def references : Array(Reference)
      @references.dup
    end

    def field?(name : String) : JSON::Any?
      @fields[name]?.try(&.clone)
    end

    def fields : Hash(String, JSON::Any)
      @fields.clone
    end

    def legacy_columns : Array(String)?
      @legacy_columns.try(&.dup)
    end

    private def read_references(reader : FieldReader) : Array(Reference)
      value = @fields["references"]?
      return [] of Reference if value.nil? || value.raw.nil?

      entries = value.as_a? || reader.invalid("Expected a references array")
      entries.map do |entry|
        fields = entry.as_h? || reader.invalid("Expected a reference object")
        Reference.new(reader.nonblank_string(fields, "role"), reader.string(fields, "locator"), reader.nonblank_string(fields, "scheme"))
      end
    end
  end

  # Ordered, read-only inventory rows with exact key lookup and optional aliases.
  class Snapshot
    include Enumerable(Row)

    getter schema : Schema
    getter provenance : Provenance
    RESERVED_FIELDS = {"schema_version", "kinds", "scope", "baseline", "aliases", "rows", "legacy_tsv"}
    @aliases : Identity::AliasMap

    def initialize(rows : Enumerable(Row), @schema : Schema, @provenance : Provenance,
                   aliases : Enumerable(Identity::ReviewedAlias) = [] of Identity::ReviewedAlias,
                   extensions : Hash(String, JSON::Any) = {} of String => JSON::Any)
      @rows = rows.to_a.dup
      @rows_by_id = Hash(String, Row).new
      @extensions = extensions.clone
      @extensions.each_key do |name|
        if RESERVED_FIELDS.includes?(name)
          raise Invalid.new(Diagnostic.new(DiagnosticCode::MalformedInput, @provenance.source, "Reserved document extension #{name.inspect}"))
        end
      end
      kinds = kind_index
      @rows.each do |row|
        if kinds && !kinds.includes?(row.subject.kind)
          malformed("Row kind #{row.subject.kind.inspect} is outside the declared kinds", row.position)
        end
        add_row(row)
      end
      @aliases = build_aliases(aliases)
      if digest = @schema.baseline.try(&.source_manifest_sha256)
        unless digest.matches?(/\A[0-9A-Fa-f]{64}\z/)
          malformed("Expected baseline.source_manifest_sha256 to contain 64 hexadecimal digits")
        end
      end
    end

    def each(& : Row ->) : Nil
      @rows.each { |row| yield row }
    end

    def rows : Array(Row)
      @rows.dup
    end

    def row?(source_id : String) : Row?
      @rows_by_id[source_id]?
    end

    def resolve?(source_id : String) : Row?
      @rows_by_id[source_id]? || @aliases.resolve?(source_id).try { |key| @rows_by_id[key]? }
    end

    def aliases : Array(Identity::ReviewedAlias)
      @aliases.aliases
    end

    def document_field?(name : String) : JSON::Any?
      @extensions[name]?.try(&.clone)
    end

    def extensions : Hash(String, JSON::Any)
      @extensions.clone
    end

    # Exact TSV bytes attached by a validated storage adapter.
    def legacy_archive : String?
      nil
    end

    # Column names for the retained TSV archive when a header was declared.
    def legacy_header : Array(String)?
      nil
    end

    # Exact original JSON, if this snapshot came from that adapter.
    def json_source : String?
      nil
    end

    private def kind_index : Set(String)?
      kinds = @schema.declared_kinds
      return unless kinds

      index = Set(String).new
      kinds.each do |kind|
        malformed("Blank kind in declaration") if kind.blank?
        malformed("Repeated kind #{kind.inspect} in declaration") unless index.add?(kind)
      end
      index
    end

    private def malformed(message : String, position : Int32? = nil) : NoReturn
      raise Invalid.new(Diagnostic.new(DiagnosticCode::MalformedInput, @provenance.source, message, position))
    end

    private def add_row(row : Row) : Nil
      if previous = @rows_by_id[row.id]?
        message = "Duplicate source ID #{row.id.inspect}"
        raise Invalid.new(Diagnostic.new(DiagnosticCode::DuplicateSourceID, @provenance.source, message, row.position, previous.position))
      end
      @rows_by_id[row.id] = row
    end

    private def build_aliases(aliases : Enumerable(Identity::ReviewedAlias)) : Identity::AliasMap
      index = Identity::AliasMap.new(aliases)
      index.aliases.each do |entry|
        key = entry.legacy_id
        invalid_alias("Alias #{key.inspect} shadows an exact source ID") if @rows_by_id.has_key?(key)
        target = index.resolve?(key)
        unless target && @rows_by_id.has_key?(target)
          invalid_alias("Alias #{key.inspect} resolves to an absent source ID #{target.inspect}")
        end
      end
      index
    rescue error : Identity::AliasMap::Invalid
      invalid_alias(error.message || "Invalid reviewed alias")
    end

    private def invalid_alias(message : String) : NoReturn
      raise Invalid.new(Diagnostic.new(DiagnosticCode::InvalidAlias, @provenance.source, message))
    end
  end

  # A complete validated snapshot.
  record ReadSuccess, snapshot : Snapshot

  # A failed read carries a diagnostic instead of a partially indexed result.
  record ReadFailure, diagnostic : Diagnostic

  # The read result from a decoder or a store.
  alias ReadResult = ReadSuccess | ReadFailure

  # A source of read-only ledger snapshots.
  abstract class LedgerStore
    abstract def read : Channel(ReadResult)
  end
end
