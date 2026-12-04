require "spec"
require "../../src/porting"

describe Porting::Rules do
  it "normalizes each side and reports precedence between rename and consolidation" do
    rules = Porting::Rules::RuleSet.from_yaml(<<-YAML)
      source:
        strip_namespace: [example.]
        strip_prefix: [PD]
        strip_accessor: true
      renames:
        - source: OperatorLookup
          target: find_operator
      consolidate:
        - source: "Operator*"
          target: process_operator
      YAML
    normalizer = Porting::Rules::Normalizer.new(rules)
    source = Porting::Rules::Normalizer::Side::Source
    target = Porting::Rules::Normalizer::Side::Target

    normalizer.canonical_with_basis(source, "example.PDOperatorLookup").should eq({"find_operator", "renamed"})
    normalizer.canonical_with_basis(source, "example.PDOperatorList").should eq({"process_operator", "consolidated"})
    normalizer.canonical_with_basis(source, "example.getCurrentOperator").should eq({"current_operator", "direct"})
    normalizer.canonical_with_basis(target, "Target::OperatorLookup").should eq({"operator_lookup", "direct"})
  end

  it "preserves unmapped YAML fields when writing rule data" do
    rules = Porting::Rules::RuleSet.from_yaml(<<-YAML)
      version: 1
      source_language: java
      target_language: crystal
      review: pending
      renames:
        - source: DefaultResourceCache
          target: ResourceCache
          ticket: PORT-1
      YAML

    serialized = YAML.parse(rules.to_yaml)
    serialized["source_language"].as_s.should eq("java")
    serialized["target_language"].as_s.should eq("crystal")
    serialized["review"].as_s.should eq("pending")
    serialized["renames"][0]["ticket"].as_s.should eq("PORT-1")
  end
end
