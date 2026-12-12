require "./project"

module Porting::BaselineRefresh
  # Inputs that can change which declarations an exact ID represents.
  enum MetadataChange
    ParserMode
    ParserVersion
    Tool
    ToolVersion
    Scope
    Kinds
  end

  private record Header,
    source_revision : String,
    source_manifest_sha256 : String,
    parser_mode : String,
    parser_version : String,
    tool : String,
    tool_version : String,
    include_paths : Array(String),
    exclude_patterns : Array(String),
    kinds : Array(String) do
    def self.read(inventory : Inventory::Snapshot) : self
      inputs = inventory.document_field?("baseline").try(&.as_h?) || invalid("Expected an explicit baseline object")
      source_revision = text(inputs, "source_revision")
      source_manifest_sha256 = text(inputs, "source_manifest_sha256")
      invalid("Expected baseline.source_manifest_sha256 to be a lowercase SHA-256") unless valid_digest?(source_manifest_sha256)
      parser_mode = text(inputs, "parser_mode")
      invalid("Expected baseline.parser_mode to be regex or tree-sitter") unless parser_mode.in?("regex", "tree-sitter")
      parser_version = text(inputs, "parser_version")
      tool = text(inputs, "tool")
      tool_version = text(inputs, "tool_version")
      includes, excludes = scope(inventory.schema.scope)
      kinds = inventory.schema.declared_kinds || invalid("Expected an explicit kinds list")
      kinds.each { |kind| invalid("Invalid kind #{kind.inspect}") unless kind.matches?(/\A[[:alnum:]_.-]+\z/) }
      new(source_revision, source_manifest_sha256, parser_mode, parser_version, tool, tool_version, includes, excludes, kinds.sort!)
    end

    def self.valid_digest?(value : String) : Bool
      value.matches?(/\A[0-9a-f]{64}\z/)
    end

    def changes_from(old : self) : Array(MetadataChange)
      changes = [] of MetadataChange
      changes << MetadataChange::ParserMode unless @parser_mode == old.parser_mode
      changes << MetadataChange::ParserVersion unless @parser_version == old.parser_version
      changes << MetadataChange::Tool unless @tool == old.tool
      changes << MetadataChange::ToolVersion unless @tool_version == old.tool_version
      changes << MetadataChange::Scope unless {@include_paths, @exclude_patterns} == {old.include_paths, old.exclude_patterns}
      changes << MetadataChange::Kinds unless @kinds == old.kinds
      changes
    end

    private def self.scope(scope : Inventory::Scope?) : {Array(String), Array(String)}
      includes = scope.try(&.include_paths) || invalid("Expected explicit scope.include_paths")
      excludes = scope.try(&.exclude_patterns) || invalid("Expected explicit scope.exclude_patterns")
      invalid("Expected at least one scope.include_paths entry") if includes.empty?
      {paths(includes, "include_paths", root: true), paths(excludes, "exclude_patterns")}
    end

    private def self.paths(values : Array(String), name : String, *, root : Bool = false) : Array(String)
      seen = Set(String).new
      values.each do |path|
        unless (root && path == ".") || relative?(path)
          invalid("Invalid scope.#{name} entry #{path.inspect}")
        end
        invalid("Repeated scope.#{name} entry #{path.inspect}") unless seen.add?(path)
      end
      values.sort!
    end

    private def self.relative?(path : String) : Bool
      !path.includes?('\0') && !path.includes?('\\') && !path.matches?(/\A[A-Za-z]:/) &&
        path.split('/').none? { |part| part.blank? || part.in?(".", "..") }
    end

    private def self.text(inputs : Hash(String, JSON::Any), field : String) : String
      value = inputs[field]?.try(&.as_s?) || invalid("Expected baseline.#{field}")
      invalid("Expected a nonblank baseline.#{field} without NUL") if value.blank? || value.includes?('\0')
      value
    end

    private def self.invalid(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidBaseline, message)
    end
  end

  # An immutable, byte-pinned discovery projection. Its external discovery
  # fingerprint is separate from the fingerprint of this JSON artifact.
  class Manifest
    ACTIVE_FINGERPRINT_FIELD = "refresh_manifest_sha256"

    @subjects : Hash(String, Inventory::Subject)
    @payloads : Hash(String, String)

    getter content : String
    getter sha256 : String
    getter baseline_json : String
    getter scope_json : String
    getter kinds_json : String

    delegate source_revision, source_manifest_sha256, parser_mode, parser_version, tool, tool_version, to: @header

    def self.decode(content : String, *, expected_sha256 : String) : Outcome(self)
      Outcome(self).new(new(content, expected_sha256))
    rescue error : ProjectError
      Outcome(self).new(error.failure)
    end

    private def initialize(@content : String, @sha256 : String)
      unless Header.valid_digest?(@sha256) && Digest::SHA256.hexdigest(@content) == @sha256
        ProjectError.raise_for(FailureCode::InvalidBaseline, "Refresh manifest content SHA-256 does not match the expected fingerprint")
      end
      snapshot = case decoded = Inventory::JSONDocument.decode(@content, "refresh manifest #{@sha256}")
                 in Inventory::ReadSuccess then decoded.snapshot
                 in Inventory::ReadFailure
                   ProjectError.raise_for(FailureCode::InvalidBaseline, decoded.diagnostic.message)
                 end
      @header = Header.read(snapshot)
      fields = RawJSON.object(@content)
      @baseline_json = fields["baseline"]
      if RawJSON.object(@baseline_json).has_key?(ACTIVE_FINGERPRINT_FIELD)
        ProjectError.raise_for(FailureCode::InvalidBaseline, "Refresh manifests cannot supply the store's effective baseline fingerprint field")
      end
      @scope_json = fields["scope"]
      @kinds_json = fields["kinds"]
      payloads = RawJSON.array(fields["rows"])
      @subjects = subjects(snapshot)
      @subjects.each_key do |id|
        ProjectError.raise_for(FailureCode::InvalidBaseline, "Manifest ID contains NUL") if id.includes?('\0')
      end
      @payloads = snapshot.to_h { |row| {row.id, payloads[row.position - 1]} }
    end

    def kinds : Array(String)
      @header.kinds.dup
    end

    def include_paths : Array(String)
      @header.include_paths.dup
    end

    def exclude_patterns : Array(String)
      @header.exclude_patterns.dup
    end

    def ids : Array(String)
      @subjects.keys.sort!
    end

    def subject?(id : String) : Inventory::Subject?
      @subjects[id]?
    end

    def payload(id : String) : String
      @payloads[id]
    end

    def metadata_changes_from(old : self) : Array(MetadataChange)
      @header.changes_from(old.header)
    end

    def matches?(inventory : Inventory::Snapshot, *, allow_active_marker : Bool = false) : Bool
      @header == Header.read(inventory) && @subjects == subjects(inventory) && matches_metadata?(inventory, allow_active_marker)
    rescue ProjectError
      false
    end

    protected getter header : Header

    private def subjects(inventory : Inventory::Snapshot) : Hash(String, Inventory::Subject)
      inventory.to_h { |row| {row.id, row.subject} }
    end

    private def matches_metadata?(inventory : Inventory::Snapshot, allow_active_marker : Bool) : Bool
      fields = RawJSON.object(Inventory::JSONDocument.export(inventory))
      baseline = RawJSON.object(fields["baseline"])
      applied = baseline.delete(ACTIVE_FINGERPRINT_FIELD)
      (applied.nil? || (allow_active_marker && applied == @sha256.to_json)) && baseline == RawJSON.object(@baseline_json) &&
        RawJSON.object(fields["scope"]) == RawJSON.object(@scope_json) && RawJSON.array(fields["kinds"]) == RawJSON.array(@kinds_json)
    end
  end

  # An advisory correspondence based on the same declared kind and name.
  record Correspondence, old_id : String, new_id : String, ambiguous : Bool do
    include JSON::Serializable

    def ambiguous? : Bool
      @ambiguous
    end
  end

  # A versioned, deterministic comparison with no authority to write a ledger.
  class Proposal
    include JSON::Serializable
    include JSON::Serializable::Strict

    VERSION = 1

    getter version : Int32
    getter old_manifest_sha256 : String
    getter new_manifest_sha256 : String

    # :nodoc:
    def initialize(@old_manifest_sha256 : String, @new_manifest_sha256 : String,
                   survivors : Array(String), additions : Array(String), retirements : Array(String),
                   identity_conflicts : Array(String), metadata_changes : Array(MetadataChange), correspondences : Array(Correspondence))
      @version = VERSION
      @survivors = survivors.dup
      @additions = additions.dup
      @retirements = retirements.dup
      @identity_conflicts = identity_conflicts.dup
      @metadata_changes = metadata_changes.dup
      @correspondences = correspondences.dup
    end

    {% for field, type in {survivors: String, additions: String, retirements: String, identity_conflicts: String,
                           metadata_changes: MetadataChange, correspondences: Correspondence} %}
      def {{field.id}} : Array({{type}})
        @{{field.id}}.dup
      end
    {% end %}

    def migration_needed? : Bool
      !@metadata_changes.empty? || !@identity_conflicts.empty? || !@additions.empty? || !@retirements.empty?
    end

    def sha256 : String
      Digest::SHA256.hexdigest(to_json)
    end
  end

  # An explicit old/new comparison. It reads no files or project state.
  record Request, old_manifest : Manifest, new_manifest : Manifest do
    def proposal : Proposal
      old_ids = @old_manifest.ids
      new_ids = @new_manifest.ids
      survivors, conflicts = (old_ids & new_ids).partition do |id|
        @old_manifest.subject?(id) == @new_manifest.subject?(id)
      end
      additions = new_ids - old_ids
      retirements = old_ids - new_ids
      Proposal.new(@old_manifest.sha256, @new_manifest.sha256, survivors, additions, retirements, conflicts,
        @new_manifest.metadata_changes_from(@old_manifest), correspondences(retirements, additions))
    end

    private def correspondences(retirements : Array(String), additions : Array(String)) : Array(Correspondence)
      old_names = group_names(@old_manifest, retirements)
      new_names = group_names(@new_manifest, additions)
      matches = [] of Correspondence
      old_names.each do |kind_and_name, previous|
        next unless targets = new_names[kind_and_name]?

        ambiguous = previous.size > 1 || targets.size > 1
        previous.each do |old_id|
          targets.each { |new_id| matches << Correspondence.new(old_id, new_id, ambiguous) }
        end
      end
      matches.sort_by! { |match| {match.old_id, match.new_id} }
    end

    private def group_names(manifest : Manifest, ids : Array(String)) : Hash(Tuple(String, String), Array(String))
      names = {} of Tuple(String, String) => Array(String)
      ids.each do |id|
        subject = manifest.subject?(id)
        next unless subject && (name = subject.name)
        next if name.blank?

        (names[{subject.kind, name}] ||= [] of String) << id
      end
      names
    end
  end
end
