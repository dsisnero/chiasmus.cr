require "spec"
require "../../src/porting/reconciliation/reconcile"

private alias Reconciliation = Porting::Reconciliation

describe Porting::Reconciliation do
  it "reconciles ordered declarations using explicit names and kinds while preserving opaque IDs" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("fake/path::class::Other", name: "Base.read", kind: "method", file: "fallback/base.java"),
      Reconciliation::Entity.new("source/opaque", name: "OperatorDraw", kind: "class", file: "operator.java"),
      Reconciliation::Entity.new("missing", name: "Absent", kind: "class", file: "absent.java"),
    ], [Reconciliation::Containment.new("Package::OriginalCore", "Base.read")])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("wrong-owner", name: "read", kind: "method", file: "read.cr", qualified_name: "Fallback.read"),
      Reconciliation::Entity.new("target::variable::Misleading", name: "read", kind: "method", file: "core.cr", qualified_name: "Core.read"),
      Reconciliation::Entity.new("dispatch", name: "dispatch", kind: "method", file: "dispatch.cr", qualified_name: "Control.dispatch"),
    ])
    rules = Porting::Rules::RuleSet.from_yaml(<<-YAML)
      match_owner: true
      owner_aliases: [{source: OriginalCore, target: Core}]
      consolidate: [{source: 'Operator*', target: dispatch}]
      YAML

    Reconciliation.mappings(source, target, rules).should eq([
      Reconciliation::Mapping.new("fake/path::class::Other", "Base.read", "method", "read", "target::variable::Misleading", "Core.read", "method", "matched", "owner", "core", "core"),
      Reconciliation::Mapping.new("source/opaque", "OperatorDraw", "class", "dispatch", "dispatch", "Control.dispatch", "method", "matched", "consolidated", target_owner: "control"),
      Reconciliation::Mapping.new("missing", "Absent", "class", "absent"),
    ])
  end

  it "requires arity evidence across distinct inherited owners and keeps their matches ambiguous" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("parse", "parse", "method", "base.java", "Base.parse", "(Dict<String, List<Int32>> values)"),
      Reconciliation::Entity.new("load", "load", "method", "base.java", "Base.load", "(Int32 limit)"),
      Reconciliation::Entity.new("reset", "reset", "method", "base.java", "Base.reset"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("parse1", "parse", "method", "first.cr", "First.parse", "(values: Hash(String, Array(Int32)))"),
      Reconciliation::Entity.new("parse2", "parse", "function", "second.cr", "Second.parse", "(values)"),
      Reconciliation::Entity.new("load1", "load", "method", "first.cr", "First.load", "(limit)"),
      Reconciliation::Entity.new("load2", "load", "function", "second.cr", "Second.load", "(limit, count)"),
      Reconciliation::Entity.new("reset1", "reset", "method", "first.cr", "First.reset", "()"),
      Reconciliation::Entity.new("reset2", "reset", "method", "second.cr", "Second.reset", "()"),
    ])
    rules = Porting::Rules::RuleSet.new(match_owner: true, match_inherited: true)

    Reconciliation.mappings(source, target, rules).map { |mapping| {mapping.source_id, mapping.status, mapping.basis, mapping.target_id} }.should eq([
      {"parse", "ambiguous", "member", nil},
      {"load", "unmapped_source", "direct", nil},
      {"reset", "unmapped_source", "direct", nil},
    ])
  end

  it "treats canonical type and namespace kinds as compatible with source types and interfaces" do
    source = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("source-interface", "Theme", "interface", "theme.go"),
      Reconciliation::Entity.new("source-type", "Eval", "type", "eval.go"),
      Reconciliation::Entity.new("source-class", "Select", "type", "select.go"),
    ])
    target = Reconciliation::Snapshot.new([
      Reconciliation::Entity.new("target-module", "Huh.Theme", "namespace", "theme.cr"),
      Reconciliation::Entity.new("target-type", "Huh.Eval(T)", "type", "eval.cr"),
      Reconciliation::Entity.new("target-class", "Huh.Select(T)", "type", "select.cr"),
    ])

    Reconciliation.mappings(source, target, Porting::Rules::RuleSet.new).map { |mapping| {mapping.source_id, mapping.status, mapping.target_id} }.should eq([
      {"source-interface", "matched", "target-module"},
      {"source-type", "matched", "target-type"},
      {"source-class", "matched", "target-class"},
    ])
  end

  it "keeps snapshot input read-only and resolves a conflicting containment through the file owner" do
    entities = [
      Reconciliation::Entity.new("qualified", "read", "method", "fallback/base.java", "Core.read"),
      Reconciliation::Entity.new("raw", "read", "method", "fallback/base.java"),
    ]
    contains = [
      Reconciliation::Containment.new("Core", "Core.read"),
      Reconciliation::Containment.new("Other", "Other.read"),
    ]
    snapshot = Reconciliation::Snapshot.new(entities, contains)
    entities.clear
    contains.clear
    snapshot.entities.clear
    snapshot.contains.clear

    rules = Porting::Rules::RuleSet.new
    side = Porting::Rules::Normalizer::Side::Source
    Reconciliation.owners(snapshot, rules, side).should eq({"qualified" => "core", "raw" => "fallback"})
  end
end
