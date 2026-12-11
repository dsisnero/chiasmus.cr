module Porting::Completion
  # Each criterion must be satisfied for the exact item to be eligible.
  enum Criterion
    Identity
    Transition
    Baseline
    Source
    Target
    Verification
    ReviewedMapping
    ExecutedTest
    Surface
    Oracle
    Review

    def proof? : Bool
      in?(ReviewedMapping, ExecutedTest, Surface, Oracle, Review)
    end
  end

  # A stable assessment outcome. Only Satisfied can authorize completion.
  enum Status
    Satisfied
    Unmet
    Missing
    Stale
    Unsupported
    NoEvidence
  end

  # An individual policy result, including exact execution selection when applicable.
  record Finding, criterion : Criterion, status : Status, message : String,
    check_id : String? = nil, selection : Verification::Selection? = nil,
    freshness : Verification::Freshness? = nil, check_status : Verification::CheckStatus? = nil do
    include JSON::Serializable
  end

  # Read-only findings for one versioned project snapshot and policy.
  class Assessment
    include JSON::Serializable
    getter id : String
    getter revision : Revision
    getter policy_sha256 : String
    getter evidence_sha256 : String?
    @findings : Array(Finding)

    def initialize(@id : String, @revision : Revision, @policy_sha256 : String, @evidence_sha256 : String?,
                   findings : Array(Finding))
      @findings = findings.dup
    end

    def findings : Array(Finding)
      @findings.dup
    end

    def ready? : Bool
      !@findings.empty? && @findings.all?(&.status.satisfied?)
    end

    def require_ready! : Nil
      blockers = @findings.reject(&.status.satisfied?)
      return if !@findings.empty? && blockers.empty?

      detail = blockers.map { |finding| "#{finding.criterion}: #{finding.message}" }.join("; ")
      ProjectError.raise_for(FailureCode::CompletionRejected, detail, @revision)
    end
  end
end
