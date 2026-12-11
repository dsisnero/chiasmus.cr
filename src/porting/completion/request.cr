module Porting::Completion
  private module Validation
    def self.invalid(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidCompletion, message)
    end

    def self.text(value : String, label : String) : Nil
      invalid("Expected a nonblank UTF-8 #{label} without NUL") if !value.valid_encoding? || value.blank? || value.includes?('\0')
    end

    def self.id(id : String) : Nil
      if !id.valid_encoding? || id.blank? || id.includes?('\0')
        ProjectError.raise_for(FailureCode::InvalidID, "Expected an exact nonblank UTF-8 inventory ID without NUL")
      end
    end

    def self.digest(value : String) : Nil
      invalid("Expected a lowercase SHA-256 verification receipt key") unless value.matches?(/\A[0-9a-f]{64}\z/)
    end

    def self.path(value : String) : Nil
      text(value, "completion file path")
      if Path[value].absolute? || value.includes?('\\') || value.split('/').any?(&.in?("", ".", ".."))
        invalid("Expected a normalized relative completion file path")
      end
    end

    def self.unique(values : Array(String), label : String) : Nil
      invalid("Repeated #{label}") unless values.uniq.size == values.size
    end
  end

  # Versioned certificate of an exact ledger transition and the evidence it adopted.
  record Receipt,
    operation_id : OperationID,
    request_version : Int32,
    request_sha256 : String,
    id : String,
    before_revision : Revision,
    after_revision : Revision,
    baseline_sha256 : String,
    policy_sha256 : String,
    profile_sha256 : String,
    evidence_sha256 : String,
    before_ledger_sha256 : String,
    after_ledger_sha256 : String,
    result_sha256 : String do
    include JSON::Serializable
    include JSON::Serializable::Strict

    def consistent?(changeset : Changeset) : Bool
      @request_version == Request::DIGEST_VERSION && @id == changeset.id &&
        @before_revision == changeset.before_revision && @after_revision == changeset.after_revision &&
        @before_revision.project_id == @after_revision.project_id && @after_revision.number > 0 &&
        @before_revision.number == @after_revision.number - 1 && valid_fingerprints?(changeset) &&
        Request.new(@id, @evidence_sha256, @before_revision, @operation_id, @policy_sha256, @profile_sha256).sha256 == @request_sha256
    rescue ProjectError
      false
    end

    private def valid_fingerprints?(changeset : Changeset) : Bool
      {@baseline_sha256, @before_ledger_sha256, @after_ledger_sha256}.each { |digest| Validation.digest(digest) }
      @result_sha256 == Digest::SHA256.hexdigest(changeset.after_json)
    end
  end

  # An immutable completion command, with every input to identity and policy bound.
  struct Request
    DIGEST_VERSION = 1
    getter id : String
    getter evidence : String
    getter expected_revision : Revision
    getter operation_id : OperationID
    getter sha256 : String

    def initialize(@id : String, @evidence : String, @expected_revision : Revision, @operation_id : OperationID,
                   @policy_sha256 : String, @profile_sha256 : String)
      Validation.id(@id)
      Validation.digest(@evidence)
      Validation.digest(@policy_sha256)
      Validation.digest(@profile_sha256)
      UpdateRequest.validate_operation_id!(@operation_id)
      UpdateRequest.validate_revision!(@expected_revision)
      @sha256 = Digest::SHA256.hexdigest(digest_input)
    end

    def check_revision!(revision : Revision) : Nil
      UpdateRequest.check_revision!(@expected_revision, revision)
    end

    def check_configuration!(assessor : Assessor) : Nil
      unless @policy_sha256 == assessor.policy.sha256 && @profile_sha256 == assessor.profile.sha256
        Validation.invalid("Completion request and configured assessor do not match")
      end
    end

    def changeset(before_json : String, revision : Revision) : Changeset
      check_revision!(revision)
      fields = RawJSON.object(before_json)
      unless fields["id"]?.try { |value| JSON.parse(value).as_s? } == @id
        ProjectError.raise_for(FailureCode::MissingID, "Row payload does not match inventory ID #{@id.inspect}")
      end
      decision = RawJSON.object(fields["decision"])
      decision["recorded_status"] = "ported".to_json
      fields["decision"] = RawJSON.write_object(decision)
      after_revision = Revision.new(revision.project_id, revision.number + 1)
      Changeset.new(@id, revision, after_revision, before_json, RawJSON.write_object(fields))
    end

    def receipt(changeset : Changeset, before : ProjectSnapshot, after : ProjectSnapshot) : Receipt
      baseline = RawJSON.object(before.seed_json)["baseline"]?
      Receipt.new(@operation_id, DIGEST_VERSION, @sha256, @id, changeset.before_revision,
        changeset.after_revision, Digest::SHA256.hexdigest(baseline || ""), @policy_sha256, @profile_sha256, @evidence,
        before.inventory.provenance.sha256, after.inventory.provenance.sha256, Digest::SHA256.hexdigest(changeset.after_json))
    end

    private def digest_input : String
      JSON.build do |json|
        json.object do
          json.field "version", DIGEST_VERSION
          json.field "command", "complete"
          json.field "operation_id", @operation_id.value
          json.field "project_id", @expected_revision.project_id
          json.field "expected_revision", @expected_revision.number
          json.field "policy_sha256", @policy_sha256
          json.field "profile_sha256", @profile_sha256
          json.field "id", @id
          json.field "evidence_sha256", @evidence
        end
      end
    end
  end
end
