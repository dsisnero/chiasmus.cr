module Porting::Completion
  private module Tasks
    def self.run(type : T.class, &work : -> T) : Channel(Outcome(T)) forall T
      answer = Channel(Outcome(T)).new(1)
      spawn deliver(answer, work)
      answer
    end

    private def self.deliver(answer : Channel(Outcome(T)), work : Proc(T)) : Nil forall T
      answer.send(Outcome(T).new(work.call))
    rescue error : ProjectError
      answer.send(Outcome(T).new(error.failure))
    rescue error : JSON::ParseException | IO::Error
      answer.send(Outcome(T).new(Failure.new(FailureCode::VerificationInputFailed, error.message || "Completion assessment failed")))
    ensure
      answer.close
    end
  end

  # Capability implemented by completion-aware project adapters. The adapter
  # invokes the configured assessor on its own consistent transaction snapshot.
  module Store
    abstract def preview_completion(request : Request, assessor : Assessor) : Channel(Outcome(Changeset))
    abstract def commit_completion(request : Request, assessor : Assessor) : Channel(Outcome(Receipt))
    abstract def completion_receipt(operation_id : OperationID) : Channel(Outcome(Receipt?))
    abstract def latest_completion(id : String) : Channel(Outcome(Receipt?))
  end

  # Resolves authoritative receipt data and fingerprints the live files without
  # using the verifier's project reader. An adapter can hold its write lock here.
  class Assessor
    getter policy : Policy
    getter profile : Verification::Profile

    def initialize(@verifier : Verification::Verifier, @policy : Policy, @profile : Verification::Profile)
    end

    def assess(id : String, snapshot : ProjectSnapshot, evidence : String?, *, adoption : Receipt? = nil,
               current_revision : Proc(Revision)? = nil) : Channel(Outcome(Assessment))
      Tasks.run(Assessment) { assess_snapshot(id, snapshot, evidence, adoption, current_revision) }
    end

    private def assess_snapshot(id : String, snapshot : ProjectSnapshot, evidence : String?,
                                adoption : Receipt?, current_revision : Proc(Revision)?) : Assessment
      receipt = if evidence && @policy.id == id && snapshot.inventory.row?(id)
                  @verifier.stored_receipt(evidence).receive.value!
                end
      if receipt && receipt.id == id
        verification = verify_receipt(snapshot, receipt, adoption, current_revision)
      else
        verification = absent_receipt(receipt)
        receipt = nil
      end
      @policy.evaluate(id, snapshot, @profile, evidence, receipt, verification)
    end

    private def verify_receipt(snapshot : ProjectSnapshot, receipt : Verification::Receipt,
                               adoption : Receipt?, current_revision : Proc(Revision)?) : Finding
      if adoption && receipt.revision != snapshot.revision
        return adoption_finding(snapshot, receipt, adoption, current_revision)
      end
      freshness = @verifier.freshness_against(receipt, @profile, snapshot).receive.value!
      observed_finding(snapshot, receipt, freshness, current_revision)
    end

    private def adoption_finding(snapshot : ProjectSnapshot, receipt : Verification::Receipt,
                                 adoption : Receipt, current_revision : Proc(Revision)?) : Finding
      unless adoption.id == receipt.id && adoption.evidence_sha256 == receipt.sha256 &&
             adoption.before_revision == receipt.revision && adoption.before_ledger_sha256 == receipt.inputs.ledger_sha256 &&
             adoption.baseline_sha256 == receipt.inputs.baseline_sha256
        return Finding.new(Criterion::Verification, Status::Unmet, "Certificate and stored verification receipt do not match")
      end
      unless adoption.after_revision == snapshot.revision && adoption.after_ledger_sha256 == snapshot.inventory.provenance.sha256
        return stale(Verification::Freshness.new(Verification::FreshnessReason::LedgerChanged))
      end
      if adoption.policy_sha256 != @policy.sha256
        return Finding.new(Criterion::Verification, Status::Stale, "Completion policy changed since certification")
      end
      if adoption.profile_sha256 != @profile.sha256
        return stale(Verification::Freshness.new(Verification::FreshnessReason::ProfileChanged))
      end

      freshness = @verifier.external_freshness(receipt, @profile, snapshot).receive.value!
      observed_finding(snapshot, receipt, freshness, current_revision)
    end

    private def observed_finding(snapshot : ProjectSnapshot, receipt : Verification::Receipt, freshness : Verification::Freshness,
                                 current_revision : Proc(Revision)?) : Finding
      return stale(freshness) unless freshness.fresh?
      if current_revision && current_revision.call != snapshot.revision
        return stale(Verification::Freshness.new(Verification::FreshnessReason::LedgerChanged))
      end
      return Finding.new(Criterion::Verification, Status::Satisfied, "Stored execution evidence is fresh") if receipt.evidence?

      status = if receipt.checks.any?(&.status.unsupported?)
                 Status::Unsupported
               elsif receipt.checks.any? { |check| check.status.collection_empty? || check.status.collection_unknown? }
                 Status::NoEvidence
               else
                 Status::Unmet
               end
      Finding.new(Criterion::Verification, status, "Stored verification run contains unsuccessful checks")
    end

    private def absent_receipt(receipt : Verification::Receipt?) : Finding
      if receipt
        Finding.new(Criterion::Verification, Status::Unmet, "Stored verification receipt belongs to a different inventory ID")
      else
        missing = Verification::Freshness.new(Verification::FreshnessReason::MissingReceipt)
        Finding.new(Criterion::Verification, Status::Missing, "No stored verification receipt was found", freshness: missing)
      end
    end

    private def stale(freshness : Verification::Freshness) : Finding
      message = freshness.diagnostic || "Stored verification evidence is stale: #{freshness.reason.to_s.underscore}"
      Finding.new(Criterion::Verification, Status::Stale, message, freshness: freshness)
    end
  end

  # Explicit portable completion facade. Check is read-only and never invokes a runner.
  class Service
    def initialize(@project : Project, verifier : Verification::Verifier, policy : Policy, profile : Verification::Profile)
      @assessor = Assessor.new(verifier, policy, profile)
    end

    def check(id : String, *, evidence : String? = nil) : Channel(Outcome(Assessment))
      Tasks.run(Assessment) do
        Validation.id(id)
        Validation.digest(evidence) if evidence
        snapshot = read
        adoption = adoption_for(id, evidence)
        selected = evidence || adoption.try(&.evidence_sha256)
        @assessor.assess(id, snapshot, selected, adoption: adoption, current_revision: -> { read.revision }).receive.value!
      end
    end

    def dry_run_complete(id : String, *, evidence : String, expected_revision : Revision,
                         operation_id : OperationID) : Channel(Outcome(Changeset))
      Tasks.run(Changeset) do
        store!.preview_completion(request(id, evidence, expected_revision, operation_id), @assessor).receive.value!
      end
    end

    def complete(id : String, *, evidence : String, expected_revision : Revision,
                 operation_id : OperationID) : Channel(Outcome(Receipt))
      Tasks.run(Receipt) do
        store!.commit_completion(request(id, evidence, expected_revision, operation_id), @assessor).receive.value!
      end
    end

    def receipt(operation_id : OperationID) : Channel(Outcome(Receipt?))
      Tasks.run(Receipt?) { store!.completion_receipt(operation_id).receive.value! }
    end

    private def adoption_for(id : String, evidence : String?) : Receipt?
      return unless @assessor.policy.id == id
      if store = @project.as?(Store)
        adoption = store.latest_completion(id).receive.value!
        if adoption && (evidence.nil? || adoption.evidence_sha256 == evidence)
          adoption
        end
      end
    end

    private def read : ProjectSnapshot
      @project.read.receive.value!
    end

    private def store! : Store
      @project.as?(Store) || ProjectError.raise_for(FailureCode::CompletionUnsupported, "Project does not support completion writes")
    end

    private def request(id : String, evidence : String, revision : Revision, operation_id : OperationID) : Request
      Request.new(id, evidence, revision, operation_id, @assessor.policy.sha256, @assessor.profile.sha256)
    end
  end
end
