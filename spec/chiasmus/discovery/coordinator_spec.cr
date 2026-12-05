require "../../spec_helper"

private alias NativeDiscovery = Chiasmus::Discovery
private alias TestDiscovery = Porting::Discovery

private class NativeFixtureProvider < TestDiscovery::Augmenter(TreeSitter::Node)
  getter descriptor : TestDiscovery::Descriptor

  def initialize(language : String, id : String, &@discover : TestDiscovery::Context(TreeSitter::Node) -> TestDiscovery::AugmentationResult)
    @descriptor = TestDiscovery::Descriptor.new(id, "1", language)
  end

  def discover(context : TestDiscovery::Context(TreeSitter::Node)) : TestDiscovery::AugmentationResult
    @discover.call(context)
  end
end

private struct BrokenNativeTestQuery < NativeDiscovery::QueryExtractor
  def language : String
    "typescript"
  end

  def grammar_language : String
    "typescript"
  end

  def extensions : Array(String)
    [".ts"]
  end

  def queries : Hash(String, String)
    {
      "class" => "(class_declaration name: (type_identifier) @name) @def",
      "test"  => "(unknown_native_fixture_node) @name",
    }
  end

  def predicate_queries : Hash(String, String)
    {"reference.fixture" => "(unknown_native_fixture_node) @name"}
  end
end

private struct CountingNativeExtractor < NativeDiscovery::LanguageExtractor
  def initialize(&@inspect_root : TreeSitter::Node -> Nil)
  end

  def language : String
    "typescript"
  end

  def grammar_language : String
    "typescript"
  end

  def extensions : Array(String)
    [".ts"]
  end

  def extract(root_node : TreeSitter::Node, source : String, file_path : String) : Array(NativeDiscovery::Item)
    @inspect_root.call(root_node)
    [] of NativeDiscovery::Item
  end
end

describe NativeDiscovery do
  it "keeps native test items while augmenting the same tree through sync, async, and parsed-tree entrypoints" do
    options = {"prefix" => "custom"}
    source = "#[test]\nfn native() {}\n"
    provider = NativeFixtureProvider.new("rust", "fixture") do |context|
      GC.collect
      context.root.text(context.source).should eq(source)
      context.grammar.should eq("rust")
      context.file_path.should eq("fixture.rs")
      TestDiscovery::AugmentationResult.new(TestDiscovery::Status::Ok, [
        TestDiscovery::Candidate.new("native"),
        TestDiscovery::Candidate.new("#{context.options["prefix"]}_test"),
      ])
    end
    providers = [provider] of TestDiscovery::Augmenter(TreeSitter::Node)
    pipeline = NativeDiscovery::Pipeline.new([NativeDiscovery::RustExtractor.new], augmenters: providers, options: options)
    options["prefix"] = "changed"
    providers.clear

    language = NativeDiscovery.load_language("rust") || raise "Rust grammar is required"
    parser = TreeSitter::Parser.new(language: language)
    tree = parser.parse(source)
    parser.language
    results = [
      NativeDiscovery.discover_file("rust", source, "fixture.rs", pipeline: pipeline),
      (NativeDiscovery.discover_tests("rust", source, "fixture.rs", pipeline: pipeline).receive.value || raise "test discovery failed"),
      NativeDiscovery.discover_tree("rust", tree, source, "fixture.rs", pipeline: pipeline),
    ]
    results.each do |result|
      result.items.map(&.id).should eq(["fixture.rs::test::native", "fixture.rs::test::custom_test"])
      report = result.test_reports.first
      report.status.should eq(TestDiscovery::Status::Partial)
      report.providers.map(&.status).should eq([TestDiscovery::Status::Ok, TestDiscovery::Status::Partial])
      report.diagnostics.map(&.code).should eq(["test_id_collision"])
    end
  end

  it "runs native extraction once and lends its exact root to every provider" do
    grammar = NativeDiscovery.load_language("typescript") || raise "TypeScript grammar is required"
    source = "export function helper() {}"
    parser = TreeSitter::Parser.new(language: grammar)
    tree = parser.parse(source)
    parser.language
    expected = tree.root_node
    runs = 0
    extractor = CountingNativeExtractor.new do |root|
      root.should eq(expected)
      runs += 1
    end
    provider = NativeFixtureProvider.new("typescript", "fixture") do |context|
      context.root.should eq(expected)
      runs.should eq(1)
      TestDiscovery::AugmentationResult.new(TestDiscovery::Status::Ok)
    end
    pipeline = NativeDiscovery::Pipeline.new([extractor], augmenters: [provider])
    result = NativeDiscovery.discover_tree("typescript", tree, source, "fixture.ts", pipeline: pipeline)

    runs.should eq(1)
    result.test_reports.first.status.should eq(TestDiscovery::Status::Ok)
  end

  it "reports which providers could not run on the regex path" do
    provider = NativeFixtureProvider.new("typescript", "fixture") do
      raise "regex should never invoke the native provider"
    end
    pipeline = NativeDiscovery::Pipeline.new([NativeDiscovery::TypeScriptExtractor.new], augmenters: [provider])
    result = NativeDiscovery.discover_file("typescript", %(test("legacy", () => {});), "fixture.ts", "regex", pipeline: pipeline)

    result.items.map(&.name).should eq(["legacy"])
    report = result.test_reports.first
    report.status.should eq(TestDiscovery::Status::Partial)
    report.providers.map(&.status).should eq([TestDiscovery::Status::Ok, TestDiscovery::Status::Unsupported])
    report.diagnostics.map(&.code).should eq(["native_provider_unavailable"])
  end

  it "preserves provider occurrences whose names cannot be projected as legacy rows" do
    names = ["", "line\nbreak", "tab\tcharacter", "valid"]
    provider = NativeFixtureProvider.new("typescript", "fixture") do
      candidates = names.map { |name| TestDiscovery::Candidate.new(name) }
      TestDiscovery::AugmentationResult.new(TestDiscovery::Status::Ok, candidates)
    end
    pipeline = NativeDiscovery::Pipeline.new([NativeDiscovery::TypeScriptExtractor.new], augmenters: [provider])
    result = NativeDiscovery.discover_file("typescript", "class Kept {}", "fixture.ts", pipeline: pipeline)

    result.items.map(&.name).should eq(["Kept", "valid"])
    report = result.test_reports.first
    report.status.should eq(TestDiscovery::Status::Partial)
    report.candidates.map(&.name).should eq(names)
    report.diagnostics.map(&.code).should eq(Array.new(3, "invalid_test_name"))
  end

  it "reports failed test queries without changing unrelated legacy query handling" do
    pipeline = NativeDiscovery::Pipeline.new([BrokenNativeTestQuery.new])
    result = NativeDiscovery.discover_file("typescript", "class Kept {}", "fixture.ts", pipeline: pipeline)
    result.items.map(&.name).should eq(["Kept"])
    result.test_reports.first.status.should eq(TestDiscovery::Status::Failed)
    result.test_reports.first.diagnostics.size.should eq(1)
  end

  it "distinguishes a supported empty test scan from a pipeline without a test provider" do
    rust = NativeDiscovery.discover_tests("rust", "fn helper() {}", "fixture.rs").receive.value || raise "test discovery failed"
    ruby_pipeline = NativeDiscovery::Pipeline.new([NativeDiscovery::RubyExtractor.new])
    ruby = NativeDiscovery.discover_tests("ruby", "def helper; end", "fixture.rb", pipeline: ruby_pipeline).receive.value || raise "test discovery failed"

    rust.items.should be_empty
    rust.test_reports.first.status.should eq(TestDiscovery::Status::Ok)
    ruby.items.should be_empty
    ruby.test_reports.first.status.should eq(TestDiscovery::Status::Unsupported)
  end

  it "keeps provider failure diagnostics and bounds provider calls across files" do
    entered = Channel(String).new(3)
    release = Channel(Bool).new(3)
    provider = NativeFixtureProvider.new("rust", "fixture") do |context|
      entered.send(context.file_path)
      release.receive
      raise "fixture provider failed"
    end
    pipeline = NativeDiscovery::Pipeline.new([NativeDiscovery::RustExtractor.new], max_concurrent: 2, augmenters: [provider])
    files = ["first.rs", "second.rs", "third.rs"].map { |path| {path, "fn helper() {}"} }
    pending = NativeDiscovery.discover_tests("rust", files, pipeline: pipeline)

    TreeSitterManager::Timeout.with_timeout_async(500, entered).should_not be_nil
    TreeSitterManager::Timeout.with_timeout_async(500, entered).should_not be_nil
    select
    when entered.receive
      fail("provider reached a third file before a slot was released")
    when timeout 50.milliseconds
    end
    3.times { release.send(true) }

    envelope = TreeSitterManager::Timeout.with_timeout_async(500, pending) || raise "test discovery timed out"
    result = envelope.value || raise(envelope.error || "test discovery failed")
    result.test_reports.map(&.file_path).should eq(files.map(&.first))
    result.test_reports.each do |report|
      report.status.should eq(TestDiscovery::Status::Partial)
      report.diagnostics.map(&.message).join.should contain("fixture provider failed")
    end
  end
end
