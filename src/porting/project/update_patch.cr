require "digest/sha256"
require "./raw_json"

module Porting
  # An omitted patch field keeps its existing value or absence.
  struct Omitted
  end

  # The workflow states that ordinary updates can assign.
  enum WorkflowStatus
    Missing
    InProgress
    Partial
    Skipped
    IntentionalDivergence

    def wire_name : String
      to_s.underscore
    end

    def ordinary? : Bool
      self == Missing || self == InProgress || self == Partial
    end

    def self.from_wire?(name : String) : self?
      values.find { |value| value.wire_name == name }
    end
  end

  # An edit to notes, editable reference roles and workflow status.
  struct UpdatePatch
    alias Notes = String | Nil | Omitted
    alias References = Array(Inventory::Reference) | Nil | Omitted

    # Changes to transition rules or the editable role list require a new fingerprint.
    POLICY_SHA256  = Digest::SHA256.hexdigest("update_id/v2: missing,in_progress,partial,skipped,intentional_divergence; ordinary-state transitions and terminal non-work; implementation,target_symbol,test,documentation")
    private EDITABLE_ROLES = {"implementation", "target_symbol", "test", "documentation"}
    private FIELDS         = {"notes", "references", "status"}

    getter notes : Notes
    getter status : WorkflowStatus?

    def initialize(*, @notes : Notes = Omitted.new, references : References = Omitted.new, @status : WorkflowStatus? = nil)
      @references = references.is_a?(Array) ? references.dup : references
    end

    def references : References
      references = @references
      references.is_a?(Array) ? references.dup : references
    end

    # Parse a closed JSON patch object, keeping omitted, null and empty values distinct.
    def self.decode(content : String) : Outcome(self)
      reject("Expected UTF-8 JSON") unless content.valid_encoding?
      fields = RawJSON.object(content)
      fields.each_key { |name| reject("Unknown patch field #{name.inspect}") unless FIELDS.includes?(name) }
      patch = new(notes: read_notes(fields["notes"]?), references: read_references(fields["references"]?),
        status: read_status(fields["status"]?))
      patch.validate!
      Outcome(self).new(patch)
    rescue error : ProjectError
      Outcome(self).new(error.failure)
    rescue error : JSON::ParseException
      Outcome(self).new(Failure.new(FailureCode::InvalidPatch, error.message || "Malformed patch JSON"))
    end

    def validate! : Nil
      if @status.nil? && @notes.is_a?(Omitted) && @references.is_a?(Omitted)
        self.class.reject("At least one patch field is required")
      end
      if (status = @status) && !WorkflowStatus.values.includes?(status)
        self.class.reject("Invalid workflow status")
      end
      notes = @notes
      self.class.reject("Expected UTF-8 notes") if notes.is_a?(String) && !notes.valid_encoding?
      references = @references
      references.each { |reference| validate_reference(reference) } if references.is_a?(Array)
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        notes = @notes
        json.field("notes", notes) unless notes.is_a?(Omitted)
        references = @references
        json.field("references") { write_references(references, json) } unless references.is_a?(Omitted)
        if status = @status
          json.field "status", status.wire_name
        end
      end
    end

    # Replay the typed patch on a previously validated raw row payload.
    def apply(row_json : String, expected_id : String) : String
      fields = RawJSON.object(row_json)
      unless self.class.string(fields["id"]?, "row ID") == expected_id
        ProjectError.raise_for(FailureCode::MissingID, "Row payload does not match inventory ID #{expected_id.inspect}")
      end
      update_decision(fields)
      update_references(fields)
      validate_disposition(fields)
      RawJSON.write_object(fields)
    end

    private def update_decision(fields : Hash(String, String)) : Nil
      notes, status = @notes, @status
      return if notes.is_a?(Omitted) && status.nil?

      decision = RawJSON.object(fields["decision"])
      if status
        current = JSON.parse(decision["recorded_status"]).as_s
        unless (workflow = WorkflowStatus.from_wire?(current)) && workflow.ordinary?
          ProjectError.raise_for(FailureCode::ForbiddenTransition, "Ordinary updates cannot replace the recorded status #{current.inspect}")
        end
        decision["recorded_status"] = status.wire_name.to_json
      end
      decision["notes"] = notes.to_json unless notes.is_a?(Omitted)
      fields["decision"] = RawJSON.write_object(decision)
    end

    private def validate_disposition(fields : Hash(String, String)) : Nil
      status = @status
      return if status.nil? || status.ordinary?

      decision = RawJSON.object(fields["decision"])
      notes = decision["notes"]?
      valid_notes = notes.try do |raw|
        text = JSON.parse(raw).as_s?
        text && !text.blank?
      end || false
      self.class.reject("Status #{status.wire_name.inspect} requires nonblank notes") unless valid_notes
      return unless status == WorkflowStatus::IntentionalDivergence

      raw = fields["references"]?
      references = raw && raw != "null" ? RawJSON.array(raw) : [] of String
      documented = references.any? do |entry|
        reference = self.class.read_reference(RawJSON.object(entry))
        reference.role == "documentation" && !reference.locator.blank? && reference.locator != "-"
      end
      self.class.reject("Status \"intentional_divergence\" requires a documentation reference") unless documented
    end

    private def update_references(fields : Hash(String, String)) : Nil
      replacement = @references
      return if replacement.is_a?(Omitted)

      raw = fields["references"]?
      existing = raw && raw != "null" ? RawJSON.array(raw) : [] of String
      managed = Hash(Inventory::Reference, Deque(String)).new { |index, key| index[key] = Deque(String).new }
      retained = existing.reject do |entry|
        reference = self.class.read_reference(RawJSON.object(entry))
        if EDITABLE_ROLES.includes?(reference.role)
          managed[reference] << entry
          true
        else
          false
        end
      end
      if replacement
        replacement.each do |reference|
          retained << (managed[reference].shift? || self.class.reference_fields(reference).to_json)
        end
      end
      fields["references"] = retained.empty? && replacement.nil? ? "null" : RawJSON.write_array(retained)
    end

    protected def self.reject(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidPatch, message)
    end

    private def validate_reference(reference : Inventory::Reference) : Nil
      unless EDITABLE_ROLES.includes?(reference.role)
        self.class.reject("Reference role #{reference.role.inspect} cannot be edited")
      end
      if reference.scheme.blank? || !reference.scheme.valid_encoding? || !reference.locator.valid_encoding?
        self.class.reject("Expected a nonblank UTF-8 reference scheme and a UTF-8 locator")
      end
    end

    private def self.read_notes(raw : String?) : Notes
      return Omitted.new unless raw
      return nil if raw == "null"

      string(raw, "notes")
    end

    private def self.read_status(raw : String?) : WorkflowStatus?
      return unless raw

      status = string(raw, "status")
      WorkflowStatus.from_wire?(status) || reject("Workflow status #{status.inspect} cannot be assigned by update")
    end

    private def self.read_references(raw : String?) : References
      return Omitted.new unless raw
      return nil if raw == "null"

      RawJSON.array(raw).map do |element|
        fields = RawJSON.object(element)
        reject("Each reference requires exactly role, locator and scheme") unless fields.size == 3
        read_reference(fields)
      end
    end

    protected def self.read_reference(fields : Hash(String, String)) : Inventory::Reference
      Inventory::Reference.new(string(fields["role"]?, "reference role"), string(fields["locator"]?, "reference locator"),
        string(fields["scheme"]?, "reference scheme"))
    end

    protected def self.string(raw : String?, name : String) : String
      raw.try { |value| JSON.parse(value).as_s? } || reject("Expected a string for #{name}")
    end

    protected def self.reference_fields(reference : Inventory::Reference) : NamedTuple(role: String, locator: String, scheme: String)
      {role: reference.role, locator: reference.locator, scheme: reference.scheme}
    end

    private def write_references(references : Array(Inventory::Reference)?, json : JSON::Builder) : Nil
      if references
        json.array { references.each { |reference| self.class.reference_fields(reference).to_json(json) } }
      else
        json.null
      end
    end
  end
end
