require "spec"
require "../../src/porting"

private alias Reconciliation = Porting::Reconciliation
private alias Inventory = Porting::Inventory
private alias PortDom = Porting::PortDom
private alias Rules = Porting::Rules
private alias RuleSide = Porting::Rules::Normalizer::Side

private module ReconciliationServiceFixture
  def self.ledger(json : String) : Inventory::Snapshot
    Inventory::JSONDocument.decode(json, "reconciliation.json").as(Inventory::ReadSuccess).snapshot
  end

  def self.method_snapshot(id : String, signature : String?) : Reconciliation::Snapshot
    Reconciliation::Snapshot.new([
      Reconciliation::Entity.new(id, "refresh", "method", "fixture", signature: signature),
    ])
  end

  def self.same_named_methods : Tuple(Reconciliation::Snapshot, Reconciliation::Snapshot)
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("b-source", "fetch", "method", "owners/B/source.java", signature: "()"),
      Reconciliation::Entity.new("a-source", "fetch", "method", "owners/A/source.java", signature: "()"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("b-target", "fetch", "method", "b.cr", "B.fetch", "()"),
      Reconciliation::Entity.new("a-target", "fetch", "method", "a.cr", "A.fetch", "()"),
    ])
    {source, target}
  end

  def self.named_row(name : String) : Inventory::Snapshot
    ledger(<<-JSON)
      {"schema_version":1,"rows":[{"id":"portable-row","subject":{"kind":"method","name":#{name.to_json}},
       "decision":{"recorded_status":"missing"}}]}
      JSON
  end
end

describe "standalone reconciliation service" do
  it "rejects incomplete declaration identity instead of analyzing blank names or keys" do
    target = ReconciliationServiceFixture.method_snapshot("target", "()")
    [
      Reconciliation::Entity.new("", "refresh", "method", "fixture"),
      Reconciliation::Entity.new("source", "refresh", " ", "fixture"),
      Reconciliation::Entity.new("source", " ", "method", "fixture"),
    ].each do |entity|
      source = Reconciliation::Snapshot.new([entity])
      report = Reconciliation.reconcile(source, target, Rules::RuleSet.new)
      report.status.should eq(Reconciliation::ReportStatus::Failed)
      report.mappings.should be_empty
      report.surfaces.should be_empty
      report.divergences.should be_nil
    end
  end

  it "reports no evidence with an empty source snapshot and preserves a ported claim" do
    inventory = ReconciliationServiceFixture.ledger(<<-JSON)
      {"schema_version":1,"rows":[{"id":"entry","subject":{"kind":"method","name":"refresh"},
       "decision":{"recorded_status":"ported"},
       "references":[{"role":"test","locator":"spec/refresh_spec.cr","scheme":"path"}]}]}
      JSON
    source = Reconciliation::Snapshot.new([] of Reconciliation::Entity)
    target = ReconciliationServiceFixture.method_snapshot("target", "()")
    original = Inventory::JSONDocument.export(inventory)

    report = Reconciliation.reconcile(source, target, Rules::RuleSet.new, inventory)

    report.status.should eq(Reconciliation::ReportStatus::NoEvidence)
    report.diagnostics.should eq([Reconciliation::Diagnostic.new(:no_source_definitions)])
    report.mappings.should be_empty
    report.surfaces.should be_empty
    finding = report.divergences.try(&.first) || raise "Expected an inventory finding"
    finding.inventory_status.should eq("ported")
    finding.map_status.should eq("no_facts")
    finding.target_id.should be_nil
    Inventory::JSONDocument.export(inventory).should eq(original)
  end

  it "distinguishes absent and blank signatures from a known zero-argument method" do
    source = ReconciliationServiceFixture.method_snapshot("source", "()")
    target = ReconciliationServiceFixture.method_snapshot("target", "()")
    rules = Rules::RuleSet.new

    known = Reconciliation.reconcile(source, target, rules)
    known.status.should eq(Reconciliation::ReportStatus::Analyzed)
    known.diagnostics.should be_empty
    known.surfaces.first.status.should eq("surface_match")
    known.surfaces.first.source_arity.should eq(0)
    known.surfaces.first.target_arity.should eq(0)
    known.divergences.should be_nil

    absent = Reconciliation.reconcile(ReconciliationServiceFixture.method_snapshot("source", nil), target, rules)
    blank = Reconciliation.reconcile(source, ReconciliationServiceFixture.method_snapshot("target", " "), rules)
    [
      {absent, RuleSide::Source, "source"},
      {blank, RuleSide::Target, "target"},
    ].each do |report, side, id|
      report.status.should eq(Reconciliation::ReportStatus::Partial)
      report.diagnostics.should eq([Reconciliation::Diagnostic.new(:missing_signature, side, id)])
      surface = report.surfaces.first
      surface.status.should eq("surface_unmodeled")
      surface.arity_match.should be_false
      surface.return_type_match.should be_false
    end
  end

  it "uses explicit zero-argument surfaces and diagnoses a supplied empty list for a callable" do
    source = ReconciliationServiceFixture.method_snapshot("source", nil)
    target = ReconciliationServiceFixture.method_snapshot("target", "()")
    rules = Rules::RuleSet.new
    explicit = PortDom::MethodSurface.new("source", "refresh")

    known = Reconciliation.reconcile(source, target, rules, source_methods: [explicit])
    known.status.should eq(Reconciliation::ReportStatus::Analyzed)
    known.diagnostics.should be_empty
    known.surfaces.first.status.should eq("surface_match")

    missing = Reconciliation.reconcile(source, target, rules, source_methods: [] of PortDom::MethodSurface)
    missing.status.should eq(Reconciliation::ReportStatus::Partial)
    missing.diagnostics.should eq([Reconciliation::Diagnostic.new(:missing_method_surface, RuleSide::Source, "source")])
    missing.surfaces.first.status.should eq("surface_unmodeled")
  end

  it "diagnoses duplicate entity IDs and suppresses definitive surfaces for them" do
    repeated = Reconciliation::Entity.new("source", "refresh", "method", "fixture", signature: "()")
    source = Reconciliation::Snapshot.new([repeated, repeated, repeated])
    target = ReconciliationServiceFixture.method_snapshot("target", "()")

    report = Reconciliation.reconcile(source, target, Rules::RuleSet.new)

    report.status.should eq(Reconciliation::ReportStatus::Partial)
    report.diagnostics.should eq([Reconciliation::Diagnostic.new(:duplicate_entity_id, RuleSide::Source, "source")])
    report.mappings.map(&.source_id).should eq(%w[source source source])
    report.surfaces.map(&.status).should eq(["surface_unmodeled"] * 3)
    report.surfaces.any?(&.arity_match).should be_false
  end

  it "diagnoses duplicate method IDs as well as unknown and noncallable typed method IDs" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("source", "refresh", "method", "fixture"),
      Reconciliation::Entity.new("source-class", "Worker", "class", "fixture"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("target", "refresh", "method", "fixture", signature: "()"),
      Reconciliation::Entity.new("target-class", "Worker", "class", "fixture"),
    ])
    methods = [
      PortDom::MethodSurface.new("source", "refresh", [PortDom::Param.new("value")]),
      PortDom::MethodSurface.new("source", "refresh"),
      PortDom::MethodSurface.new("unknown", "custom"),
      PortDom::MethodSurface.new("source-class", "Worker"),
    ]

    report = Reconciliation.reconcile(source, target, Rules::RuleSet.new, source_methods: methods)

    report.status.should eq(Reconciliation::ReportStatus::Partial)
    report.diagnostics.should eq([
      Reconciliation::Diagnostic.new(:duplicate_method_id, RuleSide::Source, "source"),
      Reconciliation::Diagnostic.new(:unknown_surface_entity, RuleSide::Source, "unknown"),
      Reconciliation::Diagnostic.new(:unknown_surface_entity, RuleSide::Source, "source-class"),
    ])
    refresh = report.surfaces.find { |finding| finding.source_id == "source" } || raise "Expected refresh surface"
    refresh.status.should eq("surface_unmodeled")
    report.surfaces.any?(&.arity_match).should be_false
  end

  it "joins exact IDs and reviewed aliases and uses the target snapshot's file paths" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("legacy-priority", "Build", "class", "original/build.java"),
      Reconciliation::Entity.new("canonical-priority", "Read", "class", "original/read.java"),
      Reconciliation::Entity.new("legacy::class::Misleading", "Write", "class", "original/write.java"),
      Reconciliation::Entity.new("lookalike", "Pretend", "class", "original/pretend.java"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("build", "Build", "class", "actual/build.cr"),
      Reconciliation::Entity.new("unrelated/path::method::Other", "Read", "class", "actual/read.cr"),
      Reconciliation::Entity.new("write", "Write", "class", "actual/write.cr"),
      Reconciliation::Entity.new("pretend", "Pretend", "class", "actual/pretend.cr"),
    ])
    inventory = ReconciliationServiceFixture.ledger(<<-JSON)
      {"schema_version":1,
       "aliases":[
         {"legacy_id":"legacy-priority","target_id":"canonical-priority","provenance":"review 1"},
         {"legacy_id":"legacy::class::Misleading","target_id":"canonical-write","provenance":"review 2"}
       ],
       "rows":[
         {"id":"canonical-priority","subject":{"kind":"class","name":"Pretend"},"decision":{"recorded_status":"missing"}},
         {"id":"canonical-write","subject":{"kind":"class"},"decision":{"recorded_status":"deferred"}},
         {"id":"original/pretend.java::class::Pretend","subject":{"kind":"class"},"decision":{"recorded_status":"ported"},
          "references":[{"role":"target_symbol","locator":"Pretend","scheme":"name"},{"role":"implementation","locator":"actual/pretend.cr","scheme":"path"}]}
       ]}
      JSON

    report = Reconciliation.reconcile(source, target, Rules::RuleSet.new, inventory)

    report.status.should eq(Reconciliation::ReportStatus::Partial)
    report.diagnostics.map(&.code).should eq([Reconciliation::DiagnosticCode::MissingInventoryIdentity])
    findings = report.divergences || raise "Expected inventory findings"
    findings.map do |finding|
      {finding.source_id, finding.entity_id, finding.target_id, finding.target_file, finding.inventory_status, finding.map_status, finding.divergence}
    end.should eq([
      {"canonical-priority", "canonical-priority", "unrelated/path::method::Other", "actual/read.cr", "missing", "matched", "falsely_missing"},
      {"canonical-write", "legacy::class::Misleading", "write", "actual/write.cr", "deferred", "matched", "-"},
      {"original/pretend.java::class::Pretend", nil, nil, nil, "ported", "unresolved_identity", "-"},
    ])
    inventory.rows.map(&.decision.recorded_status).should eq(%w[missing deferred ported])
  end

  it "scopes subject-name fallback with the supplied inventory owner" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("north-source", "fetch", "method", "north.java", "North.Fetch", "()"),
      Reconciliation::Entity.new("west-source", "fetch", "method", "west.java", "West.Fetch", "()"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("north-target", "fetch", "method", "north.cr", "North.fetch", "()"),
      Reconciliation::Entity.new("west-target", "fetch", "method", "west.cr", "West.fetch", "()"),
    ])
    inventory = ReconciliationServiceFixture.ledger(<<-JSON)
      {"schema_version":1,"rows":[{"id":"portable-row","subject":{"kind":"method","name":"FETCH"},
       "decision":{"recorded_status":"missing"}}]}
      JSON
    rules = Rules::RuleSet.new(match_owner: true, owner_aliases: [Rules::Rename.new("Select", "West")])

    report = Reconciliation.reconcile(source, target, rules, inventory, inventory_owners: {"portable-row" => "Legacy::Select"})

    finding = report.divergences.try(&.first) || raise "Expected a scoped inventory finding"
    finding.entity_id.should eq("west-source")
    finding.target_id.should eq("west-target")
    finding.target_file.should eq("west.cr")
    finding.target_owner.should eq("west")
  end

  it "honors an explicit inventory owner when multiple source names match exactly" do
    source, target = ReconciliationServiceFixture.same_named_methods
    inventory = ReconciliationServiceFixture.named_row("fetch")
    rules = Rules::RuleSet.new(match_owner: true)

    report = Reconciliation.reconcile(source, target, rules, inventory, inventory_owners: {"portable-row" => "A"})

    report.mappings.map(&.target_id).should eq(%w[b-target a-target])
    finding = report.divergences.try(&.first) || raise "Expected a scoped inventory finding"
    finding.entity_id.should eq("a-source")
    finding.target_id.should eq("a-target")
    finding.target_owner.should eq("a")
  end

  it "reports exact and canonical name fallback collisions as ambiguous inventory bindings" do
    source, target = ReconciliationServiceFixture.same_named_methods
    rules = Rules::RuleSet.new(match_owner: true)

    ["fetch", "FETCH"].each do |name|
      inventory = ReconciliationServiceFixture.named_row(name)
      report = Reconciliation.reconcile(source, target, rules, inventory)

      report.status.should eq(Reconciliation::ReportStatus::Partial)
      finding = report.divergences.try(&.first) || raise "Expected an ambiguous inventory finding"
      finding.source_id.should eq("portable-row")
      finding.map_status.should eq("ambiguous")
      finding.inventory_status.should eq("missing")
      finding.entity_id.should be_nil
      finding.target_id.should be_nil
      finding.divergence.should eq("-")
      report.diagnostics.map do |diagnostic|
        {diagnostic.code, diagnostic.side, diagnostic.entity_id}
      end.should eq([{Reconciliation::DiagnosticCode::AmbiguousInventoryBinding, RuleSide::Source, "portable-row"}])
    end
  end

  it "uses typed rule values despite colliding YAML extension keys" do
    source = Reconciliation::Snapshot.new([Reconciliation::Entity.new("source", "PDDocument", "class", "source.java")])
    target = Reconciliation::Snapshot.new([Reconciliation::Entity.new("target", "File", "class", "target.cr")])
    rules = Rules::RuleSet.new(
      source: Rules::Side.new(strip_prefix: ["PD"]),
      renames: [Rules::Rename.new("Document", "File")],
    )
    rules.yaml_unmapped["source"] = YAML::Any.new("unmapped metadata")
    rules.yaml_unmapped["renames"] = YAML::Any.new("unmapped rename metadata")

    report = Reconciliation.reconcile(source, target, rules)

    report.status.should eq(Reconciliation::ReportStatus::Analyzed)
    report.mappings.first.target_id.should eq("target")
    report.mappings.first.basis.should eq("renamed")
    rules.source.strip_prefix.should eq(["PD"])
    rules.yaml_unmapped["source"].as_s.should eq("unmapped metadata")
  end

  it "returns a failed report when legacy multibyte-prefix normalization raises" do
    source = Reconciliation::Snapshot.new([Reconciliation::Entity.new("source", "漢x", "class", "source.java")])
    target = Reconciliation::Snapshot.new([Reconciliation::Entity.new("target", "x", "class", "target.cr")])
    rules = Rules::RuleSet.new(source: Rules::Side.new(strip_prefix: ["漢"]))

    report = Reconciliation.reconcile(source, target, rules)

    report.status.should eq(Reconciliation::ReportStatus::Failed)
    report.diagnostics.map(&.code).should eq([Reconciliation::DiagnosticCode::InvalidNormalization])
    report.diagnostics.first.message.should_not be_nil
    report.mappings.should be_empty
    report.surfaces.should be_empty
    report.divergences.should be_nil
  end

  it "keeps reports independent of input and output collections" do
    source = ReconciliationServiceFixture.method_snapshot("source", nil)
    target = ReconciliationServiceFixture.method_snapshot("target", "(value)")
    inventory = ReconciliationServiceFixture.ledger(<<-JSON)
      {"schema_version":1,"rows":[{"id":"source","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}}]}
      JSON
    params = [PortDom::Param.new("value")]
    methods = [PortDom::MethodSurface.new("source", "refresh", params)]
    report = Reconciliation.reconcile(source, target, Rules::RuleSet.new, inventory, source_methods: methods)

    params.clear
    methods.clear
    report.mappings.clear
    report.surfaces.clear
    report.divergences.try(&.clear)

    report.mappings.size.should eq(1)
    report.surfaces.first.source_arity.should eq(1)
    report.surfaces.first.status.should eq("surface_match")
    report.divergences.try(&.size).should eq(1)

    partial = Reconciliation.reconcile(source, target, Rules::RuleSet.new)
    partial.diagnostics.clear
    partial.diagnostics.map(&.code).should eq([Reconciliation::DiagnosticCode::MissingSignature])
  end

  it "returns identical ordered findings across repeated and parallel requests" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("raise", "raise_level", "method", "source", signature: "() -> int"),
      Reconciliation::Entity.new("lower", "lower_level", "method", "source"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("low", "lower_level", "method", "target", signature: "()"),
      Reconciliation::Entity.new("high", "raise_level", "method", "target", signature: "() -> Int32"),
    ])
    rules = Rules::RuleSet.new(
      source: Rules::Side.new(type_map: {"int" => "integer"}),
      target: Rules::Side.new(type_map: {"Int32" => "integer"}),
    )
    inventory = ReconciliationServiceFixture.ledger(<<-JSON)
      {"schema_version":1,"rows":[{"id":"raise","subject":{"kind":"method"},"decision":{"recorded_status":"missing"}}]}
      JSON
    expected = Reconciliation.reconcile(source, target, rules, inventory)
    expected.status.should eq(Reconciliation::ReportStatus::Partial)
    expected.mappings.map(&.target_id).should eq(%w[high low])
    expected.surfaces.map(&.status).should eq(%w[surface_match surface_unmodeled])
    expected.surfaces.first.return_type_match.should be_true
    repeated = Reconciliation.reconcile(source, target, rules, inventory)
    repeated.status.should eq(expected.status)
    repeated.mappings.should eq(expected.mappings)
    repeated.surfaces.should eq(expected.surfaces)
    repeated.divergences.should eq(expected.divergences)
    repeated.diagnostics.should eq(expected.diagnostics)

    context = Fiber::ExecutionContext::Parallel.new("reconciliation-spec", 2)
    results = Channel(Reconciliation::Report | Exception).new(8)
    8.times do
      context.spawn do
        results.send(Reconciliation.reconcile(source, target, rules, inventory))
      rescue error
        results.send(error)
      end
    end
    8.times do
      select
      when actual = results.receive
        raise actual if actual.is_a?(Exception)
        actual.status.should eq(expected.status)
        actual.mappings.should eq(expected.mappings)
        actual.surfaces.should eq(expected.surfaces)
        actual.divergences.should eq(expected.divergences)
        actual.diagnostics.should eq(expected.diagnostics)
      when timeout(5.seconds)
        raise "Timed out waiting for a parallel reconciliation report"
      end
    end
  end
end
