require "spec"
require "file_utils"
require "../../src/chiasmus/complete"
require "../../src/porting"

describe "Porting compatibility" do
  it "preserves the existing mapping and completion contracts for a reachable untested symbol" do
    root = File.join(Dir.tempdir, "chiasmus-porting-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(root)

    source_facts = File.join(root, "source.pl")
    target_facts = File.join(root, "target.pl")
    File.write(source_facts, <<-PL)
      defines('src/cache.ts', 'getCache', function, 1, 2).
      entry_point('getCache').
      PL
    File.write(target_facts, "defines('src/cache.cr', 'cache', function, 1, 2).\n")

    rules : Chiasmus::Parity::Rules::RuleSet = Porting::Rules::RuleSet.from_yaml(<<-YAML)
      source_language: typescript
      target_language: crystal
      source:
        strip_accessor: true
      review: PORT-1
      YAML
    source_config : Porting::Rules::Side = rules.source
    side : Chiasmus::Parity::Rules::Normalizer::Side = Porting::Rules::Normalizer::Side::Source
    normalizer = Chiasmus::Parity::Rules::Normalizer.new(rules)
    normalizer.normalize(source_config, "getCache").should eq("Cache")
    normalizer.canonical(side, "getCache").should eq("cache")

    rules_path = File.join(root, "rules.yml")
    File.write(rules_path, rules.to_yaml)
    YAML.parse(Chiasmus::Parity::Rules::RuleSet.load(rules_path).to_yaml)["review"].as_s.should eq("PORT-1")

    source = Chiasmus::Parity::Structural.load_graph(source_facts)
    target = Chiasmus::Parity::Structural.load_graph(target_facts)
    mapping = Chiasmus::Parity::Reconcile.mappings(source, target, rules).first
    mapping.source_id.should eq("src/cache.ts::function::getCache")
    mapping.target_id.should eq("src/cache.cr::function::cache")

    output = IO::Memory.new
    error = IO::Memory.new
    Chiasmus::Parity::CLI.run(
      ["--source-facts", source_facts, "--crystal-facts", target_facts, "--map-rules", rules_path, "--format", "maps"],
      output,
      error,
    ).should eq(0), error.to_s
    output.to_s.lines.should eq([
      "# rules=#{rules_path}",
      "# total=1 matched=1 ambiguous=0 unmapped=0",
      "source_id\tsource_name\tsource_kind\tsource_owner\tcanonical\ttarget_id\ttarget_name\ttarget_kind\ttarget_owner\tstatus\tbasis",
      "src/cache.ts::function::getCache\tgetCache\tfunction\tsrc\tcache\tsrc/cache.cr::function::cache\tcache\tfunction\tsrc\tmatched\towner",
    ])

    inventory = File.join(root, "inventory.tsv")
    File.write(inventory, <<-TSV)
      # source_id	kind	status	crystal_refs	target_symbol	test_refs	notes
      src/cache.ts::function::getCache	function	ported	src/cache.cr:1	cache	-	Awaiting coverage
      TSV
    report = File.join(root, "parity.tsv")
    File.write(report, <<-TSV)
      # parser_mode=fixture
      # source_id	kind	inventory_status	match_status	confidence	crystal_name	crystal_kind	crystal_path	basis	structural_status	structural_details	notes
      src/cache.ts::function::getCache	function	ported	matched	100	cache	function	src/cache.cr	explicit	structural_match	-	-
      TSV

    output = IO::Memory.new
    error = IO::Memory.new
    Chiasmus::Complete::CLI.run(
      ["--inventory", inventory, "--root", root, "--source-facts", source_facts, "--parity-report", report],
      output,
      error,
    ).should eq(2), error.to_s
    output.to_s.should eq("status\tincomplete\ncomplete_count\t0\nincomplete_count\t1\n")
  ensure
    FileUtils.rm_rf(root) if root
  end
end
