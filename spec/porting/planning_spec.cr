require "spec"
require "../../src/porting"

private alias Plan = Porting::Planning
private alias Assessment = Porting::Completion::Assessment
private alias Criterion = Porting::Completion::Criterion
private alias Status = Porting::Completion::Status
private alias Finding = Porting::Completion::Finding
private alias Reconciliation = Porting::Reconciliation

private POLICY_SHA256   = "a" * 64
private EVIDENCE_SHA256 = "b" * 64

private def planning_snapshot(*ids : String, revision = 1_i64, baseline : String? = "revision-1",
                              aliases = [] of Porting::Identity::ReviewedAlias, notes : String? = nil) : Porting::ProjectSnapshot
  rows = ids.map do |id|
    {id: id, subject: {kind: "function"}, decision: {recorded_status: "ported", notes: notes},
     references: [{role: "test", locator: "spec/example_spec.cr", scheme: "path"}]}
  end
  raw = {schema_version: 1, baseline: {source_revision: baseline}, aliases: aliases, rows: rows}.to_json
  inventory = Porting::Inventory::JSONDocument.decode(raw, "planning.json").as(Porting::Inventory::ReadSuccess).snapshot
  Porting::ProjectSnapshot.new(Porting::Revision.new("planning", revision), inventory, raw)
end

private def planning_report(ids : Enumerable(String)) : Reconciliation::Report
  mappings = ids.map do |id|
    name = id.starts_with?("ambiguous-") ? "ambiguous" : id
    Reconciliation::Mapping.new(id, name, "function", name, "cr:#{id}", name, "method", "matched")
  end
  surfaces = ids.map { |id| Porting::Surface::SurfaceReport.new(id, "cr:#{id}", "surface_match", true, 1, 1, true, "Int32", "Int32", "-") }
  Reconciliation::Report.new(Reconciliation::ReportStatus::Analyzed, mappings, surfaces, nil, [] of Reconciliation::Diagnostic)
end

private def planning_assessment(id : String, snapshot : Porting::ProjectSnapshot, *,
                                test_status = Status::Missing, source_status = Status::Satisfied,
                                policy_sha256 = POLICY_SHA256, evidence_sha256 : String? = nil) : Assessment
  findings = {
    Criterion::Identity, Criterion::Transition, Criterion::Baseline, Criterion::Source, Criterion::Target, Criterion::Verification,
  }.map do |criterion|
    status = criterion.source? ? source_status : Status::Satisfied
    Finding.new(criterion, status, "Fixture #{criterion}")
  end.to_a
  [Criterion::ReviewedMapping, Criterion::ExecutedTest].each do |criterion|
    name = criterion.to_s.underscore
    status = criterion.executed_test? ? test_status : Status::Satisfied
    check_status = Porting::Verification::CheckStatus::Passed if status.satisfied?
    findings << Finding.new(criterion, status, "Fixture #{criterion}", name,
      Porting::Verification::Selection.new("#{id}/#{name}", Porting::Verification::Granularity::Case),
      check_status: check_status)
  end
  Assessment.new(id, snapshot.revision, policy_sha256, evidence_sha256, findings)
end

private def planning_inputs(snapshot : Porting::ProjectSnapshot, *, scope : Array(String) = snapshot.inventory.rows.map(&.id),
                            dependencies = [] of Plan::Dependency, assessments = [] of Assessment,
                            policies = assessments.to_h { |report| {report.id, POLICY_SHA256} },
                            reconciliation : Reconciliation::Report? = planning_report(snapshot.inventory.rows.map(&.id)),
                            retirements = [] of Porting::Migration::RetiredIdentity, version = Plan::Inputs::VERSION) : Plan::Inputs
  Plan::Inputs.new(snapshot, scope: scope, dependencies: dependencies, reconciliation: reconciliation,
    assessments: assessments, policies: policies, retirements: retirements, version: version)
end

private def planning_retirement(id : String, replacement : String? = nil) : Porting::Migration::RetiredIdentity
  Porting::Migration::RetiredIdentity.new(id, replacement, Porting::OperationID.new("retire-#{id}"), "c" * 64, "historical data")
end

describe Porting::Planning do
  it "blocks recorded ported items without M8 assessments, even with structural matches and spec links" do
    snapshot = planning_snapshot("work", "prerequisite")
    dependency = Plan::Dependency.new("work", "prerequisite")
    inputs = planning_inputs(snapshot, scope: ["work"], dependencies: [dependency], reconciliation: nil)
    proposal = Plan.plan(inputs).receive

    proposal.ready.should be_empty
    blocked = proposal.blocked.first
    blocked.id.should eq("work")
    codes = blocked.diagnostics.map(&.code)
    codes.should contain(Plan::DiagnosticCode::MissingAssessment)
    codes.should contain(Plan::DiagnosticCode::MissingReconciliation)
    codes.should contain(Plan::DiagnosticCode::UnfinishedPrerequisite)
    proposal.fresh?(inputs).should be_true
  end

  it "ranks actionable gaps after checking required prerequisites and keeps prior completion separate" do
    snapshot = planning_snapshot("a-work", "b-peer", "c-peer", "d-gated", "proof")
    assessments = [
      planning_assessment("a-work", snapshot, source_status: Status::Missing),
      planning_assessment("b-peer", snapshot),
      planning_assessment("c-peer", snapshot),
      planning_assessment("d-gated", snapshot),
      planning_assessment("proof", snapshot, test_status: Status::Satisfied, evidence_sha256: EVIDENCE_SHA256),
    ]
    dependencies = [Plan::Dependency.new("a-work", "proof"), Plan::Dependency.new("d-gated", "b-peer")]
    proposal = Plan.plan(planning_inputs(snapshot, assessments: assessments, dependencies: dependencies)).receive

    proposal.ready.map(&.id).should eq(%w[a-work c-peer b-peer])
    work = proposal.ready.first
    work.mapping.try(&.status).should eq("matched")
    work.surface.try(&.status).should eq("surface_match")
    work.reasons.should contain("2 unmet assessed criteria")
    work.prerequisites.should eq(["proof"])
    proposal.blocked.map(&.id).should eq(["d-gated"])
    proposal.units.select(&.state.satisfied?).map(&.id).should eq(["proof"])

    external = Plan.plan(planning_inputs(snapshot, scope: ["a-work"], assessments: assessments, dependencies: dependencies)).receive
    external.units.map(&.id).should eq(["a-work"])
    external.ready.first.prerequisites.should eq(["proof"])
  end

  it "resolves reviewed aliases, diagnoses retired identities, and rejects name guessing" do
    aliases = [
      Porting::Identity::ReviewedAlias.new("reviewed", "exact", "review"),
      Porting::Identity::ReviewedAlias.new("former", "exact", "migration"),
    ]
    snapshot = planning_snapshot("exact", "needs-old", "needs-name", "needs-missing", "ambiguous-a", "ambiguous-b", aliases: aliases)
    candidates = %w[exact needs-old needs-name needs-missing]
    assessments = candidates.map { |id| planning_assessment(id, snapshot) }
    dependencies = [
      Plan::Dependency.new("needs-old", "former"),
      Plan::Dependency.new("needs-name", "ambiguous"),
      Plan::Dependency.new("needs-missing", "does-not-exist"),
    ]
    proposal = Plan.plan(planning_inputs(snapshot, scope: candidates + %w[reviewed former], assessments: assessments,
      dependencies: dependencies, retirements: [planning_retirement("former", "exact")])).receive

    proposal.ready.map(&.id).should eq(["exact"])
    proposal.units.map(&.id).sort.should eq(candidates.sort)
    retired = proposal.diagnostics.find(&.code.retired_identity?)
    retired.try(&.related_ids).should eq(["exact"])
    proposal.diagnostics.find(&.code.reviewed_alias?).try(&.id).should eq("reviewed")
    proposal.diagnostics.find(&.code.ambiguous_identity?).try(&.related_ids).should eq(%w[ambiguous-a ambiguous-b])
    proposal.diagnostics.find(&.code.unknown_identity?).try(&.id).should eq("does-not-exist")
    proposal.blocked.find(&.id.==("needs-old")).try(&.prerequisites).should eq([] of String)
  end

  it "keeps active exact IDs visible even when a retirement assertion conflicts" do
    snapshot = planning_snapshot("exact", "consumer")
    assessments = [planning_assessment("exact", snapshot, test_status: Status::Satisfied, evidence_sha256: EVIDENCE_SHA256),
                   planning_assessment("consumer", snapshot)]
    inputs = planning_inputs(snapshot, assessments: assessments, retirements: [planning_retirement("exact")],
      dependencies: [Plan::Dependency.new("consumer", "exact")])
    proposal = Plan.plan(inputs).receive

    proposal.ready.should be_empty
    proposal.blocked.map(&.id).sort.should eq(%w[consumer exact])
    proposal.diagnostics.map(&.code).should contain(Plan::DiagnosticCode::ConflictingRetirement)
  end

  it "fails closed for an unresolved dependent and an unsupported version" do
    snapshot = planning_snapshot("exact")
    assessments = [planning_assessment("exact", snapshot)]
    dependency = Plan::Dependency.new("unknown", "exact")
    proposal = Plan.plan(planning_inputs(snapshot, assessments: assessments, dependencies: [dependency])).receive

    proposal.blocked.map(&.id).should eq(["exact"])
    proposal.diagnostics.any?(&.id.==("unknown")).should be_true
    unsupported = Plan.plan(planning_inputs(snapshot, version: 2)).receive
    unsupported.units.should be_empty
    unsupported.diagnostics.first.code.should eq(Plan::DiagnosticCode::UnsupportedVersion)
  end

  it "keeps structural diagnostics local when a reconciliation report is partial" do
    ids = %w[good bad-mapping bad-surface absent duplicate partial-target]
    snapshot = planning_snapshot("good", "bad-mapping", "bad-surface", "absent", "duplicate", "partial-target")
    base = planning_report(ids)
    mappings = base.mappings.reject(&.source_id.==("absent")).map do |mapping|
      mapping.source_id == "bad-mapping" ? mapping.copy_with(status: "unknown") : mapping
    end
    mappings << mappings.find!(&.source_id.==("duplicate"))
    surfaces = base.surfaces.map do |surface|
      surface.source_id == "bad-surface" ? surface.copy_with(status: "unsupported") : surface
    end
    diagnostics = [Reconciliation::Diagnostic.new(Reconciliation::DiagnosticCode::MissingSignature,
      Porting::Rules::Normalizer::Side::Target, "cr:partial-target", "Signature absent")]
    report = Reconciliation::Report.new(Reconciliation::ReportStatus::Partial, mappings, surfaces, nil, diagnostics)
    assessments = ids.map { |id| planning_assessment(id, snapshot) }
    proposal = Plan.plan(planning_inputs(snapshot, assessments: assessments, reconciliation: report)).receive
    blocked = proposal.blocked.to_h { |unit| {unit.id, unit.diagnostics.map(&.code)} }

    proposal.ready.map(&.id).should eq(["good"])
    proposal.reconciliation_diagnostics.should eq(diagnostics)
    blocked["bad-mapping"].should contain(Plan::DiagnosticCode::UnsupportedMapping)
    blocked["bad-surface"].should contain(Plan::DiagnosticCode::UnmodeledSurface)
    blocked["absent"].should contain(Plan::DiagnosticCode::MissingMapping)
    blocked["duplicate"].should contain(Plan::DiagnosticCode::AmbiguousMapping)
    blocked["partial-target"].should contain(Plan::DiagnosticCode::UnmodeledSurface)
  end

  it "diagnoses unusable reconciliation and missing callable surface projections" do
    snapshot = planning_snapshot("exact")
    assessment = planning_assessment("exact", snapshot)
    base = planning_report(["exact"])
    [Reconciliation::ReportStatus::Failed, Reconciliation::ReportStatus::NoEvidence].each do |status|
      report = Reconciliation::Report.new(status, base.mappings, base.surfaces, nil, [] of Reconciliation::Diagnostic)
      proposal = Plan.plan(planning_inputs(snapshot, assessments: [assessment], reconciliation: report)).receive
      proposal.blocked.first.diagnostics.map(&.code).should contain(Plan::DiagnosticCode::UnusableReconciliation)
    end
    report = Reconciliation::Report.new(Reconciliation::ReportStatus::Partial, base.mappings,
      [] of Porting::Surface::SurfaceReport, nil, [] of Reconciliation::Diagnostic)
    proposal = Plan.plan(planning_inputs(snapshot, assessments: [assessment], reconciliation: report)).receive
    proposal.blocked.first.diagnostics.map(&.code).should contain(Plan::DiagnosticCode::MissingSurface)
  end

  it "accepts actual M8 policy findings with configured selections and evidence still missing" do
    snapshot = planning_snapshot("exact")
    select_case = Porting::Verification::Selection.new("exact-case", Porting::Verification::Granularity::Case)
    tool = Porting::Verification::Tool.new("/fixture-runner", "1")
    check = Porting::Verification::Check.new("fixture-check", tool, [] of Porting::Verification::Argument, [select_case])
    inputs = [
      Porting::Verification::Input.new(Porting::Verification::Root::Source, Porting::Verification::InputRole::Source, "file.ts"),
      Porting::Verification::Input.new(Porting::Verification::Root::Target, Porting::Verification::InputRole::Target, "file.cr"),
      Porting::Verification::Input.new(Porting::Verification::Root::Target, Porting::Verification::InputRole::Test, "spec/example_spec.cr"),
    ]
    profile = Porting::Verification::Profile.new("fixture", "1", "/fixture-source", "/fixture-target", inputs, [check])
    test_reference = Porting::Inventory::Reference.new("test", "spec/example_spec.cr", "path")
    target_reference = Porting::Inventory::Reference.new("target_symbol", "target", "symbol")
    link = Porting::Completion::Link.new(test_reference, test_reference.locator)
    requirements = [
      Porting::Completion::Requirement.new(Criterion::ReviewedMapping, check.id, select_case),
      Porting::Completion::Requirement.new(Criterion::ExecutedTest, check.id, select_case, link),
    ]
    policy = Porting::Completion::Policy.new("exact", "1", source_paths: ["file.ts"],
      targets: [Porting::Completion::Link.new(target_reference, "file.cr")], requirements: requirements)
    verification = Finding.new(Criterion::Verification, Status::Missing, "No stored receipt")
    assessment = policy.evaluate("exact", snapshot, profile, nil, nil, verification)
    proposal = Plan.plan(planning_inputs(snapshot, assessments: [assessment], policies: {"exact" => policy.sha256})).receive
    proposal.ready.map(&.id).should eq(["exact"])
    proposal.ready.first.assessment.try(&.evidence_sha256).should be_nil
    proposal.ready.first.assessment.try(&.ready?).should be_false
  end

  it "excludes skipped and intentional divergence rows from work units" do
    raw = {
      schema_version: 1,
      baseline:       {source_revision: "revision-1"},
      rows:           [
        {id: "skip", subject: {kind: "function"}, decision: {recorded_status: "skipped", notes: "not ported"}},
        {id: "diverge", subject: {kind: "function"}, decision: {recorded_status: "intentional_divergence", notes: "different"}},
        {id: "work", subject: {kind: "function"}, decision: {recorded_status: "missing"}},
      ],
    }.to_json
    inventory = Porting::Inventory::JSONDocument.decode(raw, "planning.json").as(Porting::Inventory::ReadSuccess).snapshot
    snapshot = Porting::ProjectSnapshot.new(Porting::Revision.new("planning", 1_i64), inventory, raw)
    inputs = planning_inputs(snapshot, scope: %w[skip diverge work], reconciliation: planning_report(%w[skip diverge work]))
    proposal = Plan.plan(inputs).receive
    proposal.units.map(&.id).should eq(["work"])
    proposal.diagnostics.should be_empty
  end

  it "reports SCCs and self-cycles without expanding the requested scope" do
    snapshot = planning_snapshot("a", "b", "c", "outside", "safe", "self")
    assessments = snapshot.inventory.rows.map { |row| planning_assessment(row.id, snapshot) }
    dependencies = [
      Plan::Dependency.new("a", "b"), Plan::Dependency.new("b", "c"), Plan::Dependency.new("c", "b"),
      Plan::Dependency.new("outside", "outside"), Plan::Dependency.new("self", "self"),
    ]
    scope = %w[a b safe self]
    proposal = Plan.plan(planning_inputs(snapshot, scope: scope, assessments: assessments, dependencies: dependencies)).receive
    proposal.cycles.should eq([%w[b c], ["self"]])
    proposal.ready.map(&.id).should eq(["safe"])
    proposal.blocked.map(&.id).sort.should eq(%w[a b self])
    proposal.blocked.find(&.id.==("b")).try(&.diagnostics.find(&.code.dependency_cycle?)).try(&.related_ids).should eq(%w[b c])
    proposal.blocked.find(&.id.==("a")).try(&.diagnostics.any?(&.code.dependency_cycle?)).should be_false

    assessments = assessments.reject(&.id.==("c"))
    assessments << planning_assessment("c", snapshot, test_status: Status::Satisfied, evidence_sha256: EVIDENCE_SHA256)
    reviewed = Plan.plan(planning_inputs(snapshot, scope: scope, assessments: assessments, dependencies: dependencies)).receive
    reviewed.cycles.should eq([["self"]])
    reviewed.ready.map(&.id).should contain("b")
    reviewed.blocked.map(&.id).should contain("a")
  end

  it "blocks stale, wrong-policy, unsupported, ambiguous, and incomplete assessments" do
    ids = {"stale", "changed", "unsupported", "duplicate", "incomplete", "wrong-alias"}
    snapshot = planning_snapshot(*ids, aliases: [Porting::Identity::ReviewedAlias.new("alias", "wrong-alias", "fixture")])
    assessments = [
      planning_assessment("stale", planning_snapshot("stale", revision: 0_i64)),
      planning_assessment("changed", snapshot, policy_sha256: "d" * 64),
      planning_assessment("unsupported", snapshot, test_status: Status::Unsupported),
      planning_assessment("duplicate", snapshot),
      planning_assessment("duplicate", snapshot),
      Assessment.new("incomplete", snapshot.revision, POLICY_SHA256, EVIDENCE_SHA256, [
        Finding.new(Criterion::Identity, Status::Satisfied, "Insufficient proof"),
      ]),
      planning_assessment("alias", snapshot),
    ]
    proposal = Plan.plan(planning_inputs(snapshot, assessments: assessments)).receive
    by_id = proposal.blocked.to_h { |item| {item.id, item.diagnostics.map(&.code)} }

    by_id["stale"].should contain(Plan::DiagnosticCode::StaleAssessment)
    by_id["changed"].should contain(Plan::DiagnosticCode::StaleAssessment)
    by_id["unsupported"].should contain(Plan::DiagnosticCode::UnsupportedCriterion)
    by_id["duplicate"].should contain(Plan::DiagnosticCode::AmbiguousAssessment)
    by_id["incomplete"].should contain(Plan::DiagnosticCode::IncompleteAssessment)
    by_id["wrong-alias"].should contain(Plan::DiagnosticCode::MissingAssessment)
    proposal.ready.should be_empty
  end

  it "does not let all-satisfied statuses stand in for valid exact selections or evidence" do
    snapshot = planning_snapshot("no-evidence", "bad-sha", "bad-selection")
    no_evidence = planning_assessment("no-evidence", snapshot, test_status: Status::Satisfied)
    bad_sha = planning_assessment("bad-sha", snapshot, evidence_sha256: "bad")
    bad_selection = planning_assessment("bad-selection", snapshot)
    findings = bad_selection.findings.map do |finding|
      finding.criterion.executed_test? ? finding.copy_with(selection: Porting::Verification::Selection.new("", Porting::Verification::Granularity::Case)) : finding
    end
    bad_selection = Assessment.new(bad_selection.id, snapshot.revision, POLICY_SHA256, nil, findings)
    proposal = Plan.plan(planning_inputs(snapshot, assessments: [no_evidence, bad_sha, bad_selection])).receive
    proposal.ready.should be_empty
    proposal.blocked.size.should eq(3)
    proposal.blocked.all? { |unit| unit.diagnostics.any?(&.code.incomplete_assessment?) }.should be_true
  end

  it "publishes stable bytes for shuffled inputs and concurrent calls through a closing channel" do
    snapshot = planning_snapshot("a", "b", "c")
    scope = %w[b c a]
    dependencies = [Plan::Dependency.new("c", "a"), Plan::Dependency.new("b", "a")]
    assessments = scope.map { |id| planning_assessment(id, snapshot) }
    policies = assessments.to_h { |assessment| {assessment.id, assessment.policy_sha256} }
    inputs = planning_inputs(snapshot, scope: scope, dependencies: dependencies, assessments: assessments, policies: policies,
      reconciliation: planning_report(scope))
    reversed_assessments = assessments.reverse.map do |item|
      Assessment.new(item.id, item.revision, item.policy_sha256, item.evidence_sha256, item.findings.reverse)
    end
    reordered = planning_inputs(snapshot, scope: scope.reverse, dependencies: dependencies.reverse, assessments: reversed_assessments,
      policies: policies.to_a.reverse.to_h, reconciliation: planning_report(scope.reverse))

    scope.clear
    dependencies.clear
    assessments.clear
    policies.clear
    inputs.scope.clear
    inputs.policies.clear

    context = Fiber::ExecutionContext::Parallel.new("planning-spec", 2)
    runs = Array.new(5) do
      result = Channel(String).new(1)
      context.spawn do
        answer = Plan.plan(inputs)
        result.send(answer.receive.to_json)
      ensure
        result.close
      end
      result
    end
    answer = Plan.plan(reordered)
    proposal = answer.receive
    answer.receive?.should be_nil
    proposal.fresh?(inputs).should be_true
    proposal.units.size.should eq(3)
    proposal.units.clear
    proposal.units.first.assessment.try(&.findings.clear)
    proposal.units.first.diagnostics.clear
    runs.each do |answer|
      answer.receive.should eq(proposal.to_json)
      answer.receive?.should be_nil
    end
  end

  it "binds freshness to exact inventory, effective baseline, dependencies, scope and policy evidence" do
    snapshot = planning_snapshot("a", "b")
    assessments = [planning_assessment("a", snapshot)]
    inputs = planning_inputs(snapshot, assessments: assessments)
    proposal = Plan.plan(inputs).receive

    proposal.fresh?(planning_inputs(planning_snapshot("a", "b", revision: 2_i64), assessments: assessments)).should be_false
    proposal.fresh?(planning_inputs(planning_snapshot("a", "b", baseline: "retrieved"), assessments: assessments)).should be_false
    proposal.fresh?(planning_inputs(planning_snapshot("a", "b", notes: "edited"), assessments: assessments)).should be_false
    proposal.fresh?(planning_inputs(snapshot, assessments: assessments, scope: ["a"])).should be_false
    proposal.fresh?(planning_inputs(snapshot, assessments: assessments, policies: {"a" => "e" * 64})).should be_false
    proposal.fresh?(planning_inputs(snapshot, assessments: [planning_assessment("a", snapshot, evidence_sha256: EVIDENCE_SHA256)])).should be_false
    proposal.fresh?(planning_inputs(snapshot, assessments: assessments, dependencies: [Plan::Dependency.new("a", "b")])).should be_false
    proposal.fresh?(planning_inputs(snapshot, assessments: assessments, retirements: [planning_retirement("previous", "a")])).should be_false
    proposal.fresh?(planning_inputs(snapshot, assessments: assessments, reconciliation: planning_report(["a"]))).should be_false
  end

  it "retains explicit empty scopes and diagnoses missing baseline for scoped work" do
    snapshot = planning_snapshot("exact", baseline: nil)
    empty = Plan.plan(planning_inputs(snapshot, scope: [] of String)).receive
    empty.units.should be_empty
    empty.cycles.should be_empty
    empty.diagnostics.map(&.code).should contain(Plan::DiagnosticCode::MissingBaseline)

    blocked = Plan.plan(planning_inputs(snapshot, assessments: [planning_assessment("exact", snapshot)])).receive
    blocked.blocked.first.diagnostics.map(&.code).should contain(Plan::DiagnosticCode::MissingBaseline)
  end
end
