require "spec"
require "file_utils"
require "../../src/chiasmus/graph/extractor"

private module RSpecIntegrationFixtures
  SOURCE = <<-RUBY
    class Account
    end
    RSpec.describe("Account") do
      it("opens") {}
    end
    RUBY

  class CountingParser
    getter parse_count = Atomic(Int32).new(0)

    def language_for_file(file_path : String) : String?
      Chiasmus::Graph::Parser.language_for_file(file_path)
    end

    def parse_source(content : String, file_path : String) : TreeSitter::Tree?
      @parse_count.add(1)
      Chiasmus::Graph::Parser.parse_source(content, file_path)
    end
  end

  class NextRSpec < Chiasmus::Discovery::Providers::RSpec
    def descriptor : Porting::Discovery::Descriptor
      super.copy_with(version: "2")
    end
  end

  def self.with_checkouts(&)
    dir = File.join(Dir.tempdir, "rspec-integration-#{Random::Secure.hex(8)}")
    first, second = {"first", "second"}.map { |name| checkout(dir, name) }
    yield first, second, File.join(dir, "cache")
  ensure
    Chiasmus::Graph::GraphCache.close_file_cache_stores_for_test
    FileUtils.rm_rf(dir) if dir
  end

  def self.checkout(dir : String, name : String) : String
    root = File.join(dir, name)
    Dir.mkdir_p(File.join(root, ".git"))
    Dir.mkdir_p(File.join(root, "spec"))
    File.write(File.join(root, ".git", "HEAD"), "ref: refs/heads/main\n")
    path = File.join(root, "spec", "account_spec.rb")
    File.write(path, SOURCE)
    path
  end

  def self.extract(
    path : String, parser : CountingParser, cache_dir : String,
    pipeline : Chiasmus::Discovery::Pipeline = Chiasmus::Discovery.default_pipeline,
  ) : Chiasmus::Graph::Extractor::UnifiedFileResult
    file = Chiasmus::Graph::SourceFile.new(path, SOURCE)
    Chiasmus::Graph::Extractor.extract_with_discovery(
      file, "ruby", parser, cache_dir: cache_dir, repo_key: "rspec-integration",
      discovery_pipeline: pipeline,
    ) || raise "expected unified Ruby extraction"
  end
end

describe "RSpec discovery integration" do
  it "runs the default provider for both full and asynchronous test discovery" do
    path = "spec/account_spec.rb"
    source = RSpecIntegrationFixtures::SOURCE
    direct = Chiasmus::Discovery.discover_file("ruby", source, path)
    async = Chiasmus::Discovery.discover_tests("ruby", source, path).receive
    tests = async.value || raise "expected asynchronous test discovery"

    direct.parser_mode.should eq("tree-sitter")
    direct.items.map(&.name).should contain("Account")
    tests.items.map(&.id).should eq(["spec/account_spec.rb::test::opens"])
    tests.test_reports.should eq(direct.test_reports)
    report = tests.test_reports.first
    report.status.should eq(Porting::Discovery::Status::Ok)
    report.providers.first.descriptor.should eq(Porting::Discovery::Descriptor.new("chiasmus.rspec", "1", "ruby"))
  end

  it "parses once across a cold and relocated warm cache and honors invalidation" do
    RSpecIntegrationFixtures.with_checkouts do |first, second, cache_dir|
      parser = RSpecIntegrationFixtures::CountingParser.new
      cold = RSpecIntegrationFixtures.extract(first, parser, cache_dir)
      parser.parse_count.get.should eq(1)
      Chiasmus::Graph::GraphCache.close_file_cache_stores_for_test
      warm = RSpecIntegrationFixtures.extract(second, parser, cache_dir)
      parser.parse_count.get.should eq(1)

      direct = Chiasmus::Discovery.discover_file("ruby", RSpecIntegrationFixtures::SOURCE, second)
      warm.discovery.should eq(direct)
      warm.discovery.items.map(&.file).uniq.should eq([second])
      warm.discovery.test_reports.should eq(cold.discovery.test_reports.map(&.with_file_path(second)))
      warm.graph.defines.map(&.name).should contain("Account")
      warm.typed.declarations.should be_empty

      Chiasmus::Graph::GraphCache.invalidate_file_cache([second], cache_dir, repo_key: "rspec-integration")
      RSpecIntegrationFixtures.extract(second, parser, cache_dir).should eq(warm)
      parser.parse_count.get.should eq(2)
    end
  end

  it "reparses on RSpec version and scope changes and warms the new signature" do
    RSpecIntegrationFixtures.with_checkouts do |first, _, cache_dir|
      parser = RSpecIntegrationFixtures::CountingParser.new
      RSpecIntegrationFixtures.extract(first, parser, cache_dir)
      extractors = [Chiasmus::Discovery::RubyExtractor.new]
      providers = [RSpecIntegrationFixtures::NextRSpec.new]
      versioned = Chiasmus::Discovery::Pipeline.new(extractors, augmenters: providers)
      result = RSpecIntegrationFixtures.extract(first, parser, cache_dir, versioned)
      parser.parse_count.get.should eq(2)
      result.discovery.test_reports.first.providers.first.descriptor.version.should eq("2")

      configured = Chiasmus::Discovery::Pipeline.new(
        extractors, augmenters: providers,
        options: {Chiasmus::Discovery::Providers::RSpec::GLOB_OPTION => "other/*.rb"},
      )
      result = RSpecIntegrationFixtures.extract(first, parser, cache_dir, configured)
      parser.parse_count.get.should eq(3)
      result.discovery.test_reports.first.candidates.should be_empty
      result.discovery.test_reports.first.diagnostics.map(&.code).should eq(["rspec_scope_excluded"])
      RSpecIntegrationFixtures.extract(first, parser, cache_dir, configured).should eq(result)
      parser.parse_count.get.should eq(3)
    end
  end
end
