require "digest/sha256"

module Porting
  # An immutable, validated request with a versioned ordered-JSON digest.
  struct UpdateRequest
    DIGEST_VERSION = 1

    getter id : String
    getter expected_revision : Revision
    getter operation_id : OperationID
    getter sha256 : String

    def initialize(@id : String, @patch : UpdatePatch, @expected_revision : Revision, @operation_id : OperationID)
      if @id.blank? || !@id.valid_encoding?
        ProjectError.raise_for(FailureCode::InvalidID, "Expected a nonblank UTF-8 inventory ID")
      end
      self.class.validate_operation_id!(@operation_id)
      self.class.validate_revision!(@expected_revision)
      @patch.validate!
      @sha256 = Digest::SHA256.hexdigest(digest_input)
    end

    def self.validate_operation_id!(operation_id : OperationID) : Nil
      value = operation_id.value
      if value.blank? || !value.valid_encoding? || value.includes?('\0')
        ProjectError.raise_for(FailureCode::InvalidOperationID, "Expected a nonblank UTF-8 operation ID without NUL")
      end
    end

    def self.validate_revision!(revision : Revision) : Nil
      if revision.number < 0 || revision.project_id.blank? || !revision.project_id.valid_encoding?
        ProjectError.raise_for(FailureCode::InvalidRevision, "Expected a project revision with a nonnegative generation")
      end
    end

    def check_revision!(current_revision : Revision) : Nil
      self.class.check_revision!(@expected_revision, current_revision)
    end

    def self.check_revision!(expected_revision : Revision, current_revision : Revision) : Nil
      unless expected_revision == current_revision
        ProjectError.raise_for(FailureCode::RevisionConflict, "Expected revision does not match the project revision", current_revision)
      end
      if current_revision.number == Int64::MAX
        ProjectError.raise_for(FailureCode::InvalidRevision, "Project revision space is exhausted", current_revision)
      end
    end

    def changeset(before_json : String, current_revision : Revision) : Changeset
      check_revision!(current_revision)
      after_revision = Revision.new(current_revision.project_id, current_revision.number + 1)
      Changeset.new(@id, current_revision, after_revision, before_json, @patch.apply(before_json, @id))
    end

    def receipt(changeset : Changeset, baseline_sha256 : String) : UpdateReceipt
      UpdateReceipt.new(@operation_id, DIGEST_VERSION, @sha256, @id, changeset.before_revision,
        changeset.after_revision, baseline_sha256, UpdatePatch::POLICY_SHA256, Digest::SHA256.hexdigest(changeset.after_json))
    end

    private def digest_input : String
      JSON.build do |json|
        json.object do
          json.field "version", DIGEST_VERSION
          json.field "command", "update_id"
          json.field "operation_id", @operation_id.value
          json.field "project_id", @expected_revision.project_id
          json.field "expected_revision", @expected_revision.number
          json.field "policy_sha256", UpdatePatch::POLICY_SHA256
          json.field "id", @id
          json.field "patch", @patch
        end
      end
    end
  end
end
