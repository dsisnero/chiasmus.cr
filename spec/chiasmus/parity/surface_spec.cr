require "../../spec_helper"
require "../../../src/chiasmus/parity/surface"

module SurfaceSpecSupport
  def self.method(file : String, qualified : String, signature : String?) : Chiasmus::Graph::DefinesFact
    Chiasmus::Graph::DefinesFact.new(
      file: file,
      name: qualified.split('.').last,
      kind: Chiasmus::Graph::SymbolKind::Method,
      span: Chiasmus::Graph::Span.line_range(1, 1),
      signature: signature,
      qualified_name: qualified,
    )
  end
end

describe Chiasmus::Parity::Surface do
  rules = Chiasmus::Parity::Rules::RuleSet.new
  typed_rules = Chiasmus::Parity::Rules::RuleSet.from_yaml(<<-YAML)
  version: 1
  source:
    type_map:
      int: int
      void: nil
  target:
    type_map:
      Int32: int
      Nil: nil
  YAML

  it "flags arity drift between mapped methods" do
    source = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("a.java", "Calc.add", "(int a, int b) -> int"),
    ])
    target = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("b.cr", "Calc.add", "(a) -> Int32"),
    ])

    mappings = Chiasmus::Parity::Reconcile.mappings(source, target, rules)
    report = Chiasmus::Parity::Surface.compare(source, target, mappings).first
    report.status.should eq("surface_mismatch")
    report.source_arity.should eq(2)
    report.target_arity.should eq(1)
  end

  it "matches when arity agrees and types normalize equal across languages" do
    source = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("a.java", "Calc.add", "(int a) -> int"),
    ])
    target = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("b.cr", "Calc.add", "(a : Int32) -> Int32"),
    ])

    mappings = Chiasmus::Parity::Reconcile.mappings(source, target, typed_rules)
    report = Chiasmus::Parity::Surface.compare(source, target, mappings, typed_rules).first
    report.status.should eq("surface_match")
    report.return_type_match.should be_true
  end

  it "flags a return-type drift when types normalize differently" do
    source = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("a.java", "Calc.get", "() -> void"),
    ])
    target = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("b.cr", "Calc.get", "() -> Int32"),
    ])

    mappings = Chiasmus::Parity::Reconcile.mappings(source, target, typed_rules)
    report = Chiasmus::Parity::Surface.compare(source, target, mappings, typed_rules).first
    report.status.should eq("surface_match")
    report.return_type_match.should be_false
    report.details.should contain("return void->Int32")
  end

  it "marks a source method with no target surface as unmodeled" do
    source = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("a.java", "Calc.add", "(int a) -> int"),
    ])

    mappings = Chiasmus::Parity::Reconcile.mappings(source, Chiasmus::Graph::CodeGraph.new, rules)
    Chiasmus::Parity::Surface.compare(source, Chiasmus::Graph::CodeGraph.new, mappings).first.status.should eq("surface_unmodeled")
  end

  it "keeps the public status array and type normalizer" do
    Chiasmus::Parity::Surface::STATUSES.should eq(["surface_match", "surface_mismatch", "surface_unmodeled"])
    normalizer = Chiasmus::Parity::Surface::TypeNormalizer.new({"Bool" => "boolean"})
    normalizer.canonical(" BOOL ").should eq("boolean")
  end

  it "preserves complete reports for duplicate IDs, missing signatures, and unmapped targets" do
    source = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("a.java", "Calc.fit", "(Int first) -> Alpha"),
      SurfaceSpecSupport.method("a.java", "Calc.fit", "(測: Map<Str,List<Í>>, locale: 名?) -> Ínt?"),
      SurfaceSpecSupport.method("a.java", "Calc.fallback", "() -> void"),
      SurfaceSpecSupport.method("a.java", "Calc.missing", "(a) -> Int"),
      Chiasmus::Graph::DefinesFact.new("a.java", "Calc", :class, Chiasmus::Graph::Span.line_range(1)),
    ])
    target = Chiasmus::Graph::CodeGraph.new(defines: [
      SurfaceSpecSupport.method("b.cr", "Calc.fit", "(a, b, c) -> Mixed"),
      SurfaceSpecSupport.method("b.cr", "Calc.fit", "(a) -> Int32"),
      SurfaceSpecSupport.method("b.cr", "Calc.fallback", nil),
    ])
    mappings = [
      Chiasmus::Parity::Reconcile::Mapping.new("a.java::method::Calc.missing", "missing", "method", "missing", "b.cr::method::Calc.unknown"),
      Chiasmus::Parity::Reconcile::Mapping.new("a.java::method::Calc.fit", "fit", "method", "fit", "b.cr::method::Calc.fit"),
      Chiasmus::Parity::Reconcile::Mapping.new("a.java::class::Calc", "Calc", "class", "calc", "b.cr::method::Calc.fit"),
      Chiasmus::Parity::Reconcile::Mapping.new("a.java::method::Calc.fallback", "fallback", "method", "fallback", "b.cr::method::Calc.fallback"),
      Chiasmus::Parity::Reconcile::Mapping.new("a.java::method::Calc.missing", "missing", "method", "missing"),
    ]
    unicode_rules = Chiasmus::Parity::Rules::RuleSet.new(
      source: Chiasmus::Parity::Rules::Side.new(type_map: {"Ínt" => "Integer"}),
      target: Chiasmus::Parity::Rules::Side.new(type_map: {"Int32" => "integer"}),
    )

    Chiasmus::Parity::Surface.compare(source, target, mappings, unicode_rules).should eq([
      Chiasmus::Parity::Surface::SurfaceReport.new("a.java::method::Calc.missing", "b.cr::method::Calc.unknown", "surface_unmodeled", false, 1, 0, false, "Int", nil, "no target method surface"),
      Chiasmus::Parity::Surface::SurfaceReport.new("a.java::method::Calc.fit", "b.cr::method::Calc.fit", "surface_mismatch", false, 2, 1, true, "Ínt", "Int32", "arity 2->1"),
      Chiasmus::Parity::Surface::SurfaceReport.new("a.java::method::Calc.fallback", "b.cr::method::Calc.fallback", "surface_match", true, 0, 0, true, "void", nil, "arity 0->0"),
      Chiasmus::Parity::Surface::SurfaceReport.new("a.java::method::Calc.missing", nil, "surface_unmodeled", false, 1, 0, false, "Int", nil, "no target method surface"),
    ])
  end
end
