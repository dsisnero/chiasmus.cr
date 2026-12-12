require "../completion"
require "../migration"
require "../reconciliation/service"

module Porting::Planning
  # A directed constraint. The dependent may start only after the prerequisite
  # has a current, satisfied M8 assessment with evidence.
  record Dependency, dependent_id : String, prerequisite_id : String do
    include JSON::Serializable
  end

  # A stable cause for a planning constraint or diagnostic.
  enum DiagnosticCode
    UnsupportedVersion
    MissingBaseline
    MissingReconciliation
    UnusableReconciliation
    ReviewedAlias
    RetiredIdentity
    UnknownIdentity
    AmbiguousIdentity
    ConflictingRetirement
    MissingMapping
    MissingSurface
    UnmodeledSurface
    AmbiguousMapping
    UnsupportedMapping
    MissingPolicy
    InvalidPolicy
    MissingAssessment
    AmbiguousAssessment
    StaleAssessment
    UnsupportedCriterion
    IncompleteAssessment
    UnmetPlanningCriterion
    UnresolvedDependent
    UnfinishedPrerequisite
    DependencyCycle
  end

  # Diagnostic IDs use the caller spelling where supplied. Related IDs identify
  # resolved targets, candidates or prerequisite cycle members.
  class Diagnostic
    include JSON::Serializable

    getter code : DiagnosticCode
    getter message : String
    getter id : String?

    def initialize(@code : DiagnosticCode, @message : String, @id : String? = nil,
                   related_ids : Enumerable(String) = [] of String)
      @related_ids = related_ids.to_a.dup
    end

    def related_ids : Array(String)
      @related_ids.dup
    end
  end

  # Current immutable inputs captured by the caller. Explicit scope is a set of
  # inventory IDs. The assessment roster is keyed by each assessment's exact
  # ID and checked against the independently supplied exact-ID policy digests.
  class Inputs
    VERSION = 1

    getter version : Int32
    getter revision : Revision
    getter baseline : Inventory::Baseline?
    getter baseline_sha256 : String
    getter inventory_sha256 : String
    getter reconciliation : Reconciliation::Report?
    getter sha256 : String
    @inventory : Inventory::Snapshot
    @scope : Array(String)
    @dependencies : Array(Dependency)
    @assessments : Array(Completion::Assessment)
    @policies : Hash(String, String)
    @retirements : Array(Migration::RetiredIdentity)

    def initialize(project : ProjectSnapshot, *, scope : Enumerable(String), dependencies : Enumerable(Dependency),
                   @reconciliation : Reconciliation::Report?, assessments : Enumerable(Completion::Assessment),
                   policies : Hash(String, String), retirements : Enumerable(Migration::RetiredIdentity) = [] of Migration::RetiredIdentity,
                   @version : Int32 = VERSION)
      @inventory = project.inventory
      @revision = project.revision
      @baseline = @inventory.schema.baseline
      exact_inventory = Inventory::JSONDocument.export(@inventory)
      @inventory_sha256 = Digest::SHA256.hexdigest(exact_inventory)
      @baseline_sha256 = ProjectSnapshot.baseline_sha256(exact_inventory)
      @scope = scope.to_a.dup.uniq!.sort!
      @dependencies = dependencies.to_a.dup.uniq!.sort_by! { |edge| {edge.dependent_id, edge.prerequisite_id} }
      @assessments = assessments.map do |assessment|
        Completion::Assessment.new(assessment.id, assessment.revision, assessment.policy_sha256, assessment.evidence_sha256,
          assessment.findings.sort_by!(&.to_json))
      end
      @policies = policies.dup
      @retirements = retirements.to_a.dup
      @sha256 = fingerprint
    end

    def scope : Array(String)
      @scope.dup
    end

    def dependencies : Array(Dependency)
      @dependencies.dup
    end

    def assessments : Array(Completion::Assessment)
      @assessments.dup
    end

    def policies : Hash(String, String)
      @policies.dup
    end

    def retirements : Array(Migration::RetiredIdentity)
      @retirements.dup
    end

    def rows : Array(Inventory::Row)
      @inventory.rows
    end

    def exact_row?(id : String) : Inventory::Row?
      @inventory.row?(id)
    end

    def resolved_row?(id : String) : Inventory::Row?
      @inventory.resolve?(id)
    end

    private def fingerprint : String
      Digest::SHA256.hexdigest({
        version: @version, revision: @revision, inventory: @inventory_sha256, transport: @inventory.provenance.sha256,
        baseline: @baseline_sha256, scope: @scope, dependencies: @dependencies, policies: @policies.to_a.sort!,
        reconciliation: reconciliation_digest, assessments: assessment_inputs, retirements: retirement_inputs,
      }.to_json)
    end

    private def reconciliation_digest : String?
      report = @reconciliation
      return unless report

      Digest::SHA256.hexdigest({
        status: report.status, mappings: report.mappings.map(&.to_json).sort!,
        surfaces: report.surfaces.map(&.to_json).sort!, divergences: report.divergences.try(&.map(&.to_json).sort!),
        diagnostics: report.diagnostics.map(&.to_json).sort!,
      }.to_json)
    end

    private def assessment_inputs : Array(String)
      @assessments.map do |assessment|
        {
          id: assessment.id, revision: assessment.revision, policy: assessment.policy_sha256,
          evidence: assessment.evidence_sha256, findings: assessment.findings.map(&.to_json).sort!,
        }.to_json
      end.sort!
    end

    private def retirement_inputs : Array(String)
      @retirements.map do |retirement|
        {retirement.id, retirement.replacement_id, retirement.operation_id, retirement.manifest_sha256, retirement.payload}.to_json
      end.sort!
    end
  end

  # Ready means there is actionable work under the supplied constraints.
  # Satisfied means the supplied assessment can fulfill a prerequisite.
  enum State
    Ready
    Blocked
    Satisfied
  end

  # A proposal for one exact, active inventory identity.
  class Unit
    include JSON::Serializable

    getter id : String
    getter state : State
    getter recorded_status : String
    getter priority_score : Int32
    getter assessment : Completion::Assessment?
    getter mapping : Reconciliation::Mapping?
    getter surface : Surface::SurfaceReport?

    def initialize(@id : String, @state : State, @recorded_status : String, @priority_score : Int32,
                   @assessment : Completion::Assessment?, @mapping : Reconciliation::Mapping?,
                   @surface : Surface::SurfaceReport?, reasons : Array(String), prerequisites : Array(String),
                   diagnostics : Array(Diagnostic))
      @reasons = reasons.dup
      @prerequisites = prerequisites.dup
      @diagnostics = diagnostics.dup
    end

    def reasons : Array(String)
      @reasons.dup
    end

    def prerequisites : Array(String)
      @prerequisites.dup
    end

    def diagnostics : Array(Diagnostic)
      @diagnostics.dup
    end
  end

  # An ordered, read-only result tied to one exact canonical input fingerprint.
  class Proposal
    include JSON::Serializable

    VERSION = 1
    getter version : Int32
    getter revision : Revision
    getter input_sha256 : String
    getter baseline_sha256 : String
    @cycles : Array(Array(String))
    @reconciliation_diagnostics : Array(Reconciliation::Diagnostic)

    def initialize(inputs : Inputs, units : Array(Unit), diagnostics : Array(Diagnostic), cycles : Array(Array(String)))
      @version = VERSION
      @revision = inputs.revision
      @input_sha256 = inputs.sha256
      @baseline_sha256 = inputs.baseline_sha256
      @units = units.dup
      @diagnostics = diagnostics.dup
      @cycles = cycles.map(&.dup)
      @reconciliation_diagnostics = inputs.reconciliation.try(&.diagnostics.sort_by!(&.to_json)) || [] of Reconciliation::Diagnostic
    end

    def units : Array(Unit)
      @units.dup
    end

    def ready : Array(Unit)
      @units.select(&.state.ready?)
    end

    def blocked : Array(Unit)
      @units.select(&.state.blocked?)
    end

    def diagnostics : Array(Diagnostic)
      @diagnostics.dup
    end

    def cycles : Array(Array(String))
      @cycles.map(&.dup)
    end

    def reconciliation_diagnostics : Array(Reconciliation::Diagnostic)
      @reconciliation_diagnostics.dup
    end

    def fresh?(inputs : Inputs) : Bool
      @version == VERSION && @input_sha256 == inputs.sha256
    end
  end
end
