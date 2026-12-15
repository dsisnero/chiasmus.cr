require "json"

module Porting
  # The durable project identity and its monotonic, project-wide generation.
  record Revision, project_id : String, number : Int64 do
    include JSON::Serializable
  end

  # A caller-chosen opaque token, unique across committed operations in a project.
  record OperationID, value : String do
    include JSON::Serializable
  end

  # Stable categories for project operations that cannot return their value.
  enum FailureCode
    InvalidConfiguration
    InvalidSeed
    InvalidStore
    MissingStore
    UninitializedStore
    StoreExists
    StorageBusy
    StorageFailed
    InvalidID
    MissingID
    InvalidOperationID
    InvalidRevision
    RevisionConflict
    OperationConflict
    InvalidPatch
    ForbiddenTransition
    InvalidVerification
    MissingVerificationInput
    VerificationInputFailed
    InvalidCompletion
    CompletionUnsupported
    CompletionRejected
    InvalidBaseline
    BaselineMismatch
    InvalidMigration
    MigrationUnsupported
    IdentityConflict
    PlanUnsupported
  end

  # A conflict reports the current revision when it was available.
  record Failure, code : FailureCode, message : String, current_revision : Revision? = nil

  # The value or typed failure of a project operation.
  struct Outcome(T)
    def initialize(@result : T | Failure)
    end

    def success? : Bool
      !@result.is_a?(Failure)
    end

    def failure? : Failure?
      @result.as?(Failure)
    end

    def value! : T
      if failure = failure?
        raise ProjectError.new(failure)
      end
      @result.as(T)
    end
  end

  # Validation failures shared by pure update logic and storage implementations.
  class ProjectError < Exception
    getter failure : Failure

    def initialize(@failure : Failure)
      super(@failure.message)
    end

    def self.raise_for(code : FailureCode, message : String, current_revision : Revision? = nil) : NoReturn
      raise new(Failure.new(code, message, current_revision))
    end
  end

  # A committed inventory and the exact immutable import, including any TSV archive.
  record ProjectSnapshot, revision : Revision, inventory : Inventory::Snapshot, seed_json : String do
    # The effective baseline may advance independently of the original import.
    def baseline_sha256 : String
      self.class.baseline_sha256(Inventory::JSONDocument.export(@inventory))
    end

    def self.baseline_sha256(inventory_json : String) : String
      Digest::SHA256.hexdigest(RawJSON.object(inventory_json)["baseline"]? || "")
    end
  end

  # The exact raw row payloads proposed by a dry run or retained in update history.
  record Changeset,
    id : String,
    before_revision : Revision,
    after_revision : Revision,
    before_json : String,
    after_json : String do
    include JSON::Serializable
  end

  # An ordinary edit receipt. Result and request digests use SHA-256.
  record UpdateReceipt,
    operation_id : OperationID,
    request_version : Int32,
    request_sha256 : String,
    id : String,
    before_revision : Revision,
    after_revision : Revision,
    baseline_sha256 : String,
    policy_sha256 : String,
    result_sha256 : String do
    include JSON::Serializable
  end

  # Storage-independent project commands. Each operation sends one outcome.
  abstract class Project
    abstract def read : Channel(Outcome(ProjectSnapshot))
    abstract def update_id(id : String, patch : UpdatePatch, *, expected_revision : Revision, operation_id : OperationID) : Channel(Outcome(UpdateReceipt))
    abstract def dry_run_update_id(id : String, patch : UpdatePatch, *, expected_revision : Revision, operation_id : OperationID) : Channel(Outcome(Changeset))
    abstract def receipt(operation_id : OperationID) : Channel(Outcome(UpdateReceipt?))
    abstract def history(operation_id : OperationID) : Channel(Outcome(Changeset?))
  end
end
