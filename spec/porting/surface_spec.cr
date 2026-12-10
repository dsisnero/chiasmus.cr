require "spec"
require "../../src/porting/reconciliation/surface"

private alias Surface = Porting::Surface
private alias PortDom = Porting::PortDom
private alias SurfaceMapping = Porting::Reconciliation::Mapping

describe Porting::PortDom do
  it "preserves Unicode and nested bracketed types with defaults and variadic parameters" do
    params, return_type = PortDom.parse_signature(
      "(café: Map<Clé, List<Valeur>>, rest: 名?..., pairs: Hash<名, Å> = {名: [1, 2]}) -> Résultat<Nom, Erreur>?",
    )

    params.should eq([
      PortDom::Param.new("café", PortDom::TypeRef.new("Map<Clé, List<Valeur>>")),
      PortDom::Param.new("rest", PortDom::TypeRef.new("名", nullable: true), variadic: true),
      PortDom::Param.new("pairs", PortDom::TypeRef.new("Hash<名, Å>"), default: "{名: [1, 2]}"),
    ])
    return_type.should eq(PortDom::TypeRef.new("Résultat<Nom, Erreur>", nullable: true))
  end

  it "preserves the distinction between absent and opaque signature strings" do
    [nil, " ", "()"].each do |signature|
      PortDom.parse_signature(signature).should eq({[] of PortDom::Param, nil})
    end
    PortDom.parse_signature("???").should eq({[PortDom::Param.new("???")], nil})
  end

  it "keeps the existing delimiter behavior for nested arrows" do
    params, return_type = PortDom.parse_signature("(f: (Int32) -> Bool, name: String) -> Int")
    params.should eq([
      PortDom::Param.new("Bool", PortDom::TypeRef.new("(f: (Int32) ->")),
      PortDom::Param.new("name", PortDom::TypeRef.new("String) -> Int")),
    ])
    return_type.should be_nil
  end
end

describe Porting::Surface do
  it "compares explicit method surfaces in mapping order and preserves return details" do
    source = [
      PortDom::MethodSurface.new("drift", "drift", [PortDom::Param.new("arg")], PortDom::TypeRef.new(" SInt ")),
      PortDom::MethodSurface.new("match", "match", return_type: PortDom::TypeRef.new("void")),
      PortDom::MethodSurface.new("unmodeled", "unmodeled"),
    ]
    target = [
      PortDom::MethodSurface.new("different_arity", "drift", return_type: PortDom::TypeRef.new("TInt")),
      PortDom::MethodSurface.new("different_return", "match", return_type: PortDom::TypeRef.new("Bool")),
    ]
    mappings = [
      SurfaceMapping.new("unmodeled", "unmodeled", "method", "unmodeled"),
      SurfaceMapping.new("nonmethod", "nonmethod", "class", "nonmethod"),
      SurfaceMapping.new("drift", "drift", "method", "drift", target_id: "different_arity"),
      SurfaceMapping.new("match", "match", "method", "match", target_id: "different_return"),
    ]
    rules = Porting::Rules::RuleSet.new(
      source: Porting::Rules::Side.new(type_map: {"sINT" => "INTEGER"}),
      target: Porting::Rules::Side.new(type_map: {"tint" => "integer"}),
    )

    Surface.compare(source, target, mappings, rules).should eq([
      Surface::SurfaceReport.new("unmodeled", nil, "surface_unmodeled", false, 0, 0, false, nil, nil, "no target method surface"),
      Surface::SurfaceReport.new("drift", "different_arity", "surface_mismatch", false, 1, 0, true, " SInt ", "TInt", "arity 1->0"),
      Surface::SurfaceReport.new("match", "different_return", "surface_match", true, 0, 0, false, "void", "Bool", "arity 0->0 return void->Bool"),
    ])
  end

  it "identifies duplicate IDs once in deterministic order and preserves last-occurrence comparison" do
    source = [
      PortDom::MethodSurface.new("z", "z"),
      PortDom::MethodSurface.new("z", "z", [PortDom::Param.new("first")]),
      PortDom::MethodSurface.new("a", "a"),
      PortDom::MethodSurface.new("z", "z", [PortDom::Param.new("first"), PortDom::Param.new("second")]),
      PortDom::MethodSurface.new("a", "a"),
    ]
    target = [PortDom::MethodSurface.new("t", "target", [PortDom::Param.new("first"), PortDom::Param.new("second")])]
    mappings = [SurfaceMapping.new("z", "z", "method", "z", target_id: "t")]

    Surface.duplicate_ids(source).should eq(["a", "z"])
    Surface.duplicate_ids(target).should be_empty
    Surface.compare(source, target, mappings).should eq([
      Surface::SurfaceReport.new("z", "t", "surface_match", true, 2, 2, true, nil, nil, "arity 2->2"),
    ])
  end
end
