require "base64"
require "./legacy_tsv"

module Porting::Inventory
  # Versioned, dependency-free JSON document adapter for ledger snapshots.
  module JSONDocument
    VERSION = 1

    def self.decode(content : String, source : String) : ReadResult
      unless content.valid_encoding?
        return ReadFailure.new(Diagnostic.new(DiagnosticCode::MalformedInput, source, "Expected UTF-8 JSON"))
      end

      Reader.new(content, source).decode
    rescue error : Invalid
      ReadFailure.new(error.diagnostic)
    rescue error : JSON::ParseException
      ReadFailure.new(Diagnostic.new(DiagnosticCode::MalformedInput, source, error.message || "Malformed JSON document"))
    end

    # Native documents retain their exact bytes. A legacy conversion records
    # the complete TSV archive alongside its structured row projection.
    def self.export(snapshot : Snapshot) : String
      if original = snapshot.json_source
        return original
      end
      if version = snapshot.schema.version
        unless version == VERSION
          message = "Unsupported inventory schema version #{version}"
          raise Invalid.new(Diagnostic.new(DiagnosticCode::UnsupportedSchema, snapshot.provenance.source, message))
        end
      end

      exported = JSON.build do |json|
        json.object do
          json.field "schema_version", VERSION
          if baseline = snapshot.schema.baseline
            json.field "baseline", baseline
          end
          if scope = snapshot.schema.scope
            json.field "scope", scope
          end
          if kinds = snapshot.schema.declared_kinds
            json.field "kinds", kinds
          end
          aliases = snapshot.aliases
          json.field "aliases", aliases unless aliases.empty?
          json.field "rows" do
            json.array { snapshot.each { |row| write_object(row.fields, json) } }
          end
          if archive = snapshot.legacy_archive
            json.field "legacy_tsv", {base64: Base64.strict_encode(archive), sha256: Digest::SHA256.hexdigest(archive)}
          end
          snapshot.extensions.to_a.sort_by!(&.first).each do |name, value|
            json.field(name) { write_value(value, json) }
          end
        end
      end
      return exported if exported.valid_encoding?

      raise Invalid.new(Diagnostic.new(DiagnosticCode::MalformedInput, snapshot.provenance.source, "Expected UTF-8 JSON"))
    rescue error : JSON::Error
      message = error.message || "Invalid JSON value"
      raise Invalid.new(Diagnostic.new(DiagnosticCode::MalformedInput, snapshot.provenance.source, message))
    end

    private def self.write_object(fields : Hash(String, JSON::Any), json : JSON::Builder) : Nil
      json.object do
        fields.to_a.sort_by!(&.first).each do |key, value|
          json.field(key) { write_value(value, json) }
        end
      end
    end

    private def self.write_value(value : JSON::Any, json : JSON::Builder) : Nil
      case raw = value.raw
      when Hash
        write_object(raw, json)
      when Array
        json.array { raw.each { |item| write_value(item, json) } }
      else
        value.to_json(json)
      end
    end

    private class ImportedSnapshot < Snapshot
      @reserved : Hash(String, JSON::Any)

      def initialize(rows : Array(Row), schema : Schema, provenance : Provenance, aliases : Array(Identity::ReviewedAlias),
                     fields : Hash(String, JSON::Any), @legacy_archive : String?, @legacy_header : Array(String)?, @json_source : String)
        @reserved = fields.select { |name, _| RESERVED_FIELDS.includes?(name) }.clone
        extensions = fields.reject { |name, _| RESERVED_FIELDS.includes?(name) }
        super(rows, schema, provenance, aliases, extensions)
      end

      getter legacy_archive : String?
      getter json_source : String

      def legacy_header : Array(String)?
        @legacy_header.try(&.dup)
      end

      def document_field?(name : String) : JSON::Any?
        @reserved[name]?.try(&.clone) || super
      end
    end

    # Per-read parsing and validation state.
    private class Reader
      def initialize(@content : String, @source : String)
      end

      def decode : ReadResult
        fields = document_fields
        schema = read_schema(fields)
        rows = read_rows(fields["rows"]?)
        aliases = read_aliases(fields["aliases"]?)
        archive = read_archive(fields.delete("legacy_tsv"))
        header = nil
        if archive
          original = archive_snapshot(archive)
          rows = validate_archive(original, rows, schema)
          header = original.legacy_header
        end
        fields.delete("rows")
        provenance = Provenance.for_content(Format::JSON, @source, @content)
        ReadSuccess.new(ImportedSnapshot.new(rows, schema, provenance, aliases, fields, archive, header, @content))
      end

      private def document_fields : Hash(String, JSON::Any)
        parser = JSON::PullParser.new(@content)
        root = read_value(parser)
        invalid("Unexpected content after the JSON document") unless parser.kind.eof?
        root.as_h? || invalid("Expected a JSON object")
      end

      private def read_value(parser : JSON::PullParser) : JSON::Any
        case parser.kind
        when .begin_object?
          fields = Hash(String, JSON::Any).new
          parser.read_object do |key|
            invalid("Duplicate JSON field #{key.inspect} at line #{parser.location.first}") if fields.has_key?(key)
            fields[key] = read_value(parser)
          end
          JSON::Any.new(fields)
        when .begin_array?
          values = [] of JSON::Any
          parser.read_array { values << read_value(parser) }
          JSON::Any.new(values)
        when .null?, .bool?, .int?, .float?, .string?
          JSON::Any.new(parser)
        else
          invalid("Expected a JSON value")
        end
      end

      private def read_schema(fields : Hash(String, JSON::Any)) : Schema
        version = fields["schema_version"]?.try(&.as_i64?) || invalid("Expected an integer schema_version")
        unless version == VERSION
          fail_read(DiagnosticCode::UnsupportedSchema, "Unsupported inventory schema version #{version}")
        end
        kinds = strings(fields["kinds"]?, "kinds")
        schema_scope = optional_object(fields["scope"]?, "scope").try do |scope|
          Scope.new(strings(scope["include_paths"]?, "scope.include_paths"), strings(scope["exclude_patterns"]?, "scope.exclude_patterns"))
        end
        baseline = optional_object(fields["baseline"]?, "baseline").try do |inputs|
          checked = FieldReader.new(@source)
          digest = checked.optional_string(inputs, "source_manifest_sha256")
          Baseline.new(checked.optional_string(inputs, "source_revision"), digest, checked.optional_string(inputs, "parser_mode"))
        end
        Schema.new(VERSION, kinds, schema_scope, baseline)
      end

      private def read_rows(value : JSON::Any?) : Array(Row)
        rows = value.try(&.as_a?) || invalid("Expected a rows array")
        rows.map_with_index(1) do |entry, position|
          fields = entry.as_h? || invalid("Expected a row object", position)
          Row.new(fields, position, @source)
        end
      end

      private def read_aliases(value : JSON::Any?) : Array(Identity::ReviewedAlias)
        return [] of Identity::ReviewedAlias if value.nil? || value.raw.nil?

        entries = value.as_a? || invalid("Expected an aliases array")
        checked = FieldReader.new(@source)
        entries.map do |entry|
          fields = entry.as_h? || invalid("Expected an alias object")
          Identity::ReviewedAlias.new(checked.string(fields, "legacy_id"), checked.string(fields, "target_id"), checked.string(fields, "provenance"))
        end
      end

      private def read_archive(value : JSON::Any?) : String?
        fields = optional_object(value, "legacy_tsv")
        return unless fields

        checked = FieldReader.new(@source)
        encoded = checked.string(fields, "base64")
        expected_hash = checked.string(fields, "sha256")
        raw = Base64.decode_string(encoded)
        unless Base64.strict_encode(raw) == encoded && Digest::SHA256.hexdigest(raw) == expected_hash
          fail_read(DiagnosticCode::ArchiveMismatch, "Legacy TSV archive or SHA-256 does not match")
        end
        raw
      rescue error : Base64::Error
        fail_read(DiagnosticCode::ArchiveMismatch, error.message || "Invalid legacy TSV archive encoding")
      end

      private def archive_snapshot(content : String) : Snapshot
        decoded = LegacyTSV.decode(content, "#{@source}#legacy_tsv")
        case decoded
        in ReadFailure
          fail_read(DiagnosticCode::ArchiveMismatch, decoded.diagnostic.message)
        in ReadSuccess
          decoded.snapshot
        end
      end

      private def validate_archive(original : Snapshot, rows : Array(Row), schema : Schema) : Array(Row)
        historic_rows = original.rows
        unless rows.size == historic_rows.size && schema.declared_kinds == original.schema.declared_kinds
          fail_read(DiagnosticCode::ArchiveMismatch, "Legacy TSV archive and JSON projection have different rows or declared kinds")
        end
        rows.zip(historic_rows).map do |current, historic|
          archive_row(current, historic)
        end
      end

      private def archive_row(current : Row, historic : Row) : Row
        unless current.id == historic.id && current.subject.kind == historic.subject.kind &&
               current.decision == historic.decision && current.references == historic.references &&
               current.field?("decision").try(&.["notes"]?) == historic.field?("decision").try(&.["notes"]?)
          fail_read(DiagnosticCode::ArchiveMismatch, "Legacy TSV archive and JSON projection differ for #{historic.id.inspect}", current.position)
        end
        Row.new(current.fields, current.position, @source, historic.legacy_columns)
      end

      private def strings(value : JSON::Any?, name : String) : Array(String)?
        return if value.nil? || value.raw.nil?

        entries = value.as_a? || invalid("Expected a #{name} array")
        entries.map { |entry| entry.as_s? || invalid("Expected strings in #{name}") }
      end

      private def optional_object(value : JSON::Any?, name : String) : Hash(String, JSON::Any)?
        return if value.nil? || value.raw.nil?

        value.as_h? || invalid("Expected a #{name} object")
      end

      private def invalid(message : String, position : Int32? = nil) : NoReturn
        fail_read(DiagnosticCode::MalformedInput, message, position)
      end

      private def fail_read(code : DiagnosticCode, message : String, position : Int32? = nil) : NoReturn
        raise Invalid.new(Diagnostic.new(code, @source, message, position))
      end
    end
  end
end
