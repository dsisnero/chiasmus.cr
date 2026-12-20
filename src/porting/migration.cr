require "./refresh"

module Porting::Migration
  # The optional project capability for explicit reviewed baseline publication.
  module Store
    abstract def dry_run_migrate_id(old_id : String, new_id : String?, migration : Review, *, expected_revision : Revision,
                                    operation_id : OperationID) : Channel(Outcome(Plan))
    abstract def migrate_id(old_id : String, new_id : String?, migration : Review, *, expected_revision : Revision,
                            operation_id : OperationID) : Channel(Outcome(Receipt))
    abstract def migration_receipt(operation_id : OperationID) : Channel(Outcome(Receipt?))
    abstract def migration_history(operation_id : OperationID) : Channel(Outcome(History?))
    abstract def retired_id(id : String) : Channel(Outcome(RetiredIdentity?))
    abstract def baseline_manifest(sha256 : String? = nil) : Channel(Outcome(BaselineRefresh::Manifest?))
  end

  # An individually reviewed pair of exact IDs.
  record Mapping, old_id : String, new_id : String do
    include JSON::Serializable
    include JSON::Serializable::Strict
  end

  # Approval of the complete refresh proposal and its exact carry-forward pairs.
  class Review
    @mappings : Array(Mapping)

    getter refresh : BaselineRefresh::Request
    getter proposal : BaselineRefresh::Proposal
    getter reviewer : String
    getter basis : String

    def initialize(@refresh : BaselineRefresh::Request, proposal_sha256 : String, *, @reviewer : String, @basis : String,
                   mappings : Array(Mapping))
      @proposal = @refresh.proposal
      if @proposal.sha256 != proposal_sha256
        invalid("Review does not identify the exact refresh proposal")
      end
      [@reviewer, @basis].each do |value|
        invalid("Expected a nonblank UTF-8 reviewer and review basis without NUL") if value.blank? || !value.valid_encoding? || value.includes?('\0')
      end
      @mappings = mappings.sort_by { |pair| {pair.old_id, pair.new_id} }
      validate_mappings
    end

    def mappings : Array(Mapping)
      @mappings.dup
    end

    private def validate_mappings : Nil
      if @mappings.empty?
        return unless @proposal.retirements.empty?

        invalid("Review must approve at least one explicit identity mapping")
      end
      sources = @proposal.retirements.to_set
      targets = @proposal.additions.to_set
      @mappings.each do |pair|
        unless sources.delete(pair.old_id) && targets.delete(pair.new_id)
          invalid("Reviewed pairs must map distinct retired exact IDs to distinct added exact IDs")
        end
      end
    end

    private def invalid(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidMigration, message)
    end
  end

  # The current row archived by a publication, with its optional successor.
  record Retirement, id : String, replacement_id : String? do
    include JSON::Serializable
  end

  # A read alias added, removed or redirected through a reviewed chain.
  record AliasChange, id : String, before_target : String?, after_target : String? do
    include JSON::Serializable
  end

  # Retired exact identity as it stood in its original active baseline.
  record RetiredIdentity, id : String, replacement_id : String?, operation_id : OperationID,
    manifest_sha256 : String, payload : String

  # The complete effect of one reviewed refresh at a bound ledger revision.
  class Plan
    include JSON::Serializable
    include JSON::Serializable::Strict

    getter proposal : BaselineRefresh::Proposal
    getter before_revision : Revision
    getter after_revision : Revision
    getter before_ledger_sha256 : String
    getter after_ledger_sha256 : String
    getter before_baseline_sha256 : String
    getter after_baseline_sha256 : String
    getter reviewer : String
    getter basis : String

    # :nodoc:
    def initialize(request : Request, before_json : String, after_json : String,
                   active_ids : Array(String), additions : Array(String), retirements : Array(Retirement), alias_changes : Array(AliasChange))
      @proposal = request.review.proposal
      @before_revision = request.expected_revision
      @after_revision = request.after_revision
      @before_ledger_sha256 = Digest::SHA256.hexdigest(before_json)
      @after_ledger_sha256 = Digest::SHA256.hexdigest(after_json)
      @before_baseline_sha256 = ProjectSnapshot.baseline_sha256(before_json)
      @after_baseline_sha256 = ProjectSnapshot.baseline_sha256(after_json)
      @reviewer = request.review.reviewer
      @basis = request.review.basis
      @mappings = request.review.mappings
      @active_ids = active_ids.dup
      @additions = additions.dup
      @retirements = retirements.dup
      @alias_changes = alias_changes.dup
    end

    {% for field, type in {mappings: Mapping, active_ids: String, additions: String, retirements: Retirement, alias_changes: AliasChange} %}
      def {{field.id}} : Array({{type}})
        @{{field.id}}.dup
      end
    {% end %}

    def sha256 : String
      Digest::SHA256.hexdigest(to_json)
    end
  end

  # Exact before/after ledger images, including aliases and raw JSON fields.
  record History, plan : Plan, before_inventory_json : String, after_inventory_json : String do
    include JSON::Serializable
    include JSON::Serializable::Strict
  end

  # Durable receipt for publishing an approved candidate, without certification.
  record Receipt,
    operation_id : OperationID,
    request_version : Int32,
    request_sha256 : String,
    old_id : String,
    new_id : String?,
    before_revision : Revision,
    after_revision : Revision,
    old_manifest_sha256 : String,
    new_manifest_sha256 : String,
    plan_sha256 : String do
    include JSON::Serializable
    include JSON::Serializable::Strict

    def consistent?(changeset : Changeset, history : History) : Bool
      plan = history.plan
      @request_version == Request::DIGEST_VERSION && @old_id == changeset.id &&
        valid_transition?(changeset, plan) &&
        @old_manifest_sha256 == plan.proposal.old_manifest_sha256 && @new_manifest_sha256 == plan.proposal.new_manifest_sha256 &&
        valid_mapping?(plan) && @plan_sha256 == plan.sha256 &&
        valid_image?(@old_id, changeset.before_json, history.before_inventory_json, plan.before_ledger_sha256, plan.before_baseline_sha256) &&
        valid_result?(changeset, history, plan) &&
        @request_sha256 == Request.digest(@old_id, @new_id, @before_revision, @operation_id, plan.proposal.sha256,
          plan.reviewer, plan.basis, plan.mappings)
    end

    private def valid_mapping?(plan : Plan) : Bool
      if new_id = @new_id
        plan.mappings.includes?(Mapping.new(@old_id, new_id))
      else
        plan.mappings.empty? && plan.retirements.any? { |entry| entry.id == @old_id && entry.replacement_id.nil? }
      end
    end

    private def valid_result?(changeset : Changeset, history : History, plan : Plan) : Bool
      if new_id = @new_id
        valid_image?(new_id, changeset.after_json, history.after_inventory_json, plan.after_ledger_sha256, plan.after_baseline_sha256)
      else
        changeset.after_json == changeset.before_json &&
          Digest::SHA256.hexdigest(history.after_inventory_json) == plan.after_ledger_sha256 &&
          ProjectSnapshot.baseline_sha256(history.after_inventory_json) == plan.after_baseline_sha256
      end
    end

    private def valid_transition?(changeset : Changeset, plan : Plan) : Bool
      @before_revision == changeset.before_revision && @after_revision == changeset.after_revision &&
        @before_revision == plan.before_revision && @after_revision == plan.after_revision &&
        @before_revision.project_id == @after_revision.project_id && @after_revision.number > 0 &&
        @before_revision.number == @after_revision.number - 1
    end

    private def valid_image?(id : String, row : String, inventory : String, ledger_sha256 : String, baseline_sha256 : String) : Bool
      return false unless Digest::SHA256.hexdigest(inventory) == ledger_sha256 && ProjectSnapshot.baseline_sha256(inventory) == baseline_sha256
      return false unless RawJSON.object(row)["id"]? == id.to_json

      rows = RawJSON.object(inventory)["rows"]?
      !rows.nil? && RawJSON.array(rows).includes?(row)
    rescue JSON::ParseException
      false
    end
  end

  # :nodoc:
  struct Request
    DIGEST_VERSION = 1

    getter old_id : String
    getter new_id : String?
    getter review : Review
    getter expected_revision : Revision
    getter operation_id : OperationID
    getter sha256 : String

    def initialize(@old_id : String, @new_id : String?, @review : Review, @expected_revision : Revision, @operation_id : OperationID)
      UpdateRequest.validate_operation_id!(@operation_id)
      UpdateRequest.validate_revision!(@expected_revision)
      if new_id = @new_id
        unless @review.mappings.includes?(Mapping.new(@old_id, new_id))
          ProjectError.raise_for(FailureCode::InvalidMigration, "Primary migration pair was not explicitly reviewed")
        end
      elsif !@review.mappings.empty? || !@review.proposal.retirements.includes?(@old_id)
        ProjectError.raise_for(FailureCode::InvalidMigration, "Primary migration retirement was not explicitly reviewed")
      end
      @sha256 = self.class.digest(@old_id, @new_id, @expected_revision, @operation_id, @review.proposal.sha256,
        @review.reviewer, @review.basis, @review.mappings)
    end

    def self.digest(old_id : String, new_id : String?, revision : Revision, operation_id : OperationID, proposal_sha256 : String,
                    reviewer : String, basis : String, mappings : Array(Mapping)) : String
      encoded = {version: DIGEST_VERSION, command: "migrate_id", operation_id: operation_id.value, revision: revision,
                 old_id: old_id, new_id: new_id, proposal_sha256: proposal_sha256, reviewer: reviewer, basis: basis, mappings: mappings}.to_json
      Digest::SHA256.hexdigest(encoded)
    end

    def check_revision!(revision : Revision) : Nil
      UpdateRequest.check_revision!(@expected_revision, revision)
    end

    def after_revision : Revision
      check_revision!(@expected_revision)
      Revision.new(@expected_revision.project_id, @expected_revision.number + 1)
    end

    def receipt(plan : Plan) : Receipt
      Receipt.new(@operation_id, DIGEST_VERSION, @sha256, @old_id, @new_id, @expected_revision, after_revision,
        @review.proposal.old_manifest_sha256, @review.proposal.new_manifest_sha256, plan.sha256)
    end
  end
end

require "./migration/publication"
