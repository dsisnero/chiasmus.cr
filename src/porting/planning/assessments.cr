require "./models"

module Porting::Planning
  private class Assessments
    @assessments : Hash(String, Array(Completion::Assessment))

    REQUIRED_CRITERIA = {
      Completion::Criterion::Identity, Completion::Criterion::Transition, Completion::Criterion::Baseline,
      Completion::Criterion::Source, Completion::Criterion::Target, Completion::Criterion::Verification,
      Completion::Criterion::ReviewedMapping, Completion::Criterion::ExecutedTest,
    }

    private record Entry, assessment : Completion::Assessment?, issue : Diagnostic? do
      def satisfied? : Bool
        return false if issue

        if current = assessment
          current.ready? && !current.evidence_sha256.nil?
        else
          false
        end
      end
    end

    def initialize(inputs : Inputs)
      @revision = inputs.revision
      @policies = inputs.policies
      @assessments = inputs.assessments.group_by(&.id)
    end

    def for_id(id : String) : Entry
      group = @assessments[id]?
      assessment = group.try(&.first?)
      issue = if group && group.size > 1
                Diagnostic.new(DiagnosticCode::AmbiguousAssessment, "Multiple assessments for one exact ID", id)
              elsif assessment
                validate(id, assessment)
              else
                Diagnostic.new(DiagnosticCode::MissingAssessment, "No M8 assessment for this exact active ID", id)
              end
      Entry.new(group.try(&.size) == 1 ? assessment : nil, issue)
    end

    private def validate(id : String, assessment : Completion::Assessment) : Diagnostic?
      expected = @policies[id]?
      return Diagnostic.new(DiagnosticCode::MissingPolicy, "No expected policy for this exact ID", id) unless expected
      unless digest?(expected)
        return Diagnostic.new(DiagnosticCode::InvalidPolicy, "Expected policy SHA-256 is malformed", id)
      end
      unless assessment.revision == @revision && assessment.policy_sha256 == expected
        return Diagnostic.new(DiagnosticCode::StaleAssessment, "Assessment revision or policy differs from current inputs", id)
      end
      validate_findings(id, assessment)
    end

    private def validate_findings(id : String, assessment : Completion::Assessment) : Diagnostic?
      findings = assessment.findings
      if findings.any?(&.status.unsupported?)
        return Diagnostic.new(DiagnosticCode::UnsupportedCriterion, "The assessment requires an unsupported capability", id)
      end
      if findings.any?(&.status.stale?)
        return Diagnostic.new(DiagnosticCode::StaleAssessment, "The assessment reports stale evidence or inputs", id)
      end
      unless complete_findings?(findings)
        return Diagnostic.new(DiagnosticCode::IncompleteAssessment, "Assessment lacks required criteria or exact configured proof selections", id)
      end
      if findings.any? { |finding| unresolved_configuration?(finding) }
        return Diagnostic.new(DiagnosticCode::UnmetPlanningCriterion, "Identity, transition, baseline or input policy needs a separate decision", id)
      end
      evidence = assessment.evidence_sha256
      if (evidence && !digest?(evidence)) || (assessment.ready? && !evidence)
        return Diagnostic.new(DiagnosticCode::IncompleteAssessment, "Assessment needs a valid verification evidence SHA-256", id)
      end
      nil
    end

    private def unresolved_configuration?(finding : Completion::Finding) : Bool
      case finding.criterion
      when .identity?, .transition?, .baseline?
        !finding.status.satisfied?
      when .source?, .target?
        finding.status.no_evidence?
      else
        false
      end
    end

    private def digest?(value : String) : Bool
      value.matches?(/\A[0-9a-f]{64}\z/)
    end

    private def complete_findings?(findings : Array(Completion::Finding)) : Bool
      unless findings.all? { |finding| Completion::Criterion.values.includes?(finding.criterion) && Completion::Status.values.includes?(finding.status) }
        return false
      end

      by_criterion = findings.group_by(&.criterion)
      REQUIRED_CRITERIA.all? do |criterion|
        entries = by_criterion[criterion]?
        entries && (criterion.proof? || entries.size == 1)
      end && findings.all? { |finding| !finding.criterion.proof? || exact_proof?(finding) }
    end

    private def exact_proof?(finding : Completion::Finding) : Bool
      finding.check_id.try { |id| !id.blank? } == true &&
        finding.selection.try { |selection| !selection.id.blank? && Verification::Granularity.values.includes?(selection.granularity) } == true &&
        (!finding.status.satisfied? || finding.check_status.try(&.passed?) == true)
    end
  end
end
