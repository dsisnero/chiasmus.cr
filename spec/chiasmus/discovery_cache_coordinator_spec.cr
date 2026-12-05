require "spec"
require "../../src/chiasmus/graph/extractor"

module DiscoveryCacheFixtures
  include Porting::Discovery

  SOURCE = "class Greeter { void greet() {} }"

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

  class JavaProvider < Augmenter(TreeSitter::Node)
    getter descriptor : Descriptor
    @status : Status

    def initialize(version : String, @status : Status)
      @descriptor = Descriptor.new("java-spec", version, "java")
    end

    def discover(context : Context(TreeSitter::Node)) : AugmentationResult
      if @status == Status::Failed
        raise "fixture query failed"
      end

      root = context.root
      span = Span.new(0, context.source.bytesize, 1, 0, 1, context.source.bytesize)
      candidate = Candidate.new(context.options.fetch("name", "greet"), span, owner: root.type, metadata: {"framework" => "fixture"})
      AugmentationResult.new(@status, [candidate], [Diagnostic.new("fixture", "fixture diagnostic")])
    end
  end

  struct ConfiguredJavaExtractor < Chiasmus::Discovery::QueryExtractor
    def initialize(@kind : String, @query : String)
    end

    def language : String
      "java"
    end

    def grammar_language : String
      "java"
    end

    def extensions : Array(String)
      [".java"]
    end

    def queries : Hash(String, String)
      {@kind => @query}
    end
  end

  def self.pipeline(version : String = "1", options = {} of String => String, status : Status = Status::Ok) : Chiasmus::Discovery::Pipeline
    Chiasmus::Discovery::Pipeline.new(
      [Chiasmus::Discovery::JavaExtractor.new] of Chiasmus::Discovery::LanguageExtractor,
      augmenters: [JavaProvider.new(version, status)],
      options: options,
    )
  end

  def self.with_cache(&)
    dir = File.join(Dir.tempdir, "discovery-augmentation-cache-#{Random::Secure.hex(8)}")
    Dir.mkdir_p(dir)
    yield dir
  ensure
    Chiasmus::Graph::GraphCache.close_file_cache_stores_for_test
    FileUtils.rm_rf(dir) if dir
  end

  def self.checkout(dir : String, name : String) : String
    root = File.join(dir, name)
    Dir.mkdir_p(File.join(root, ".git"))
    Dir.mkdir_p(File.join(root, "src"))
    File.write(File.join(root, ".git", "HEAD"), "ref: refs/heads/main\n")
    path = File.join(root, "src", "Greeter.java")
    File.write(path, SOURCE)
    path
  end

  def self.extract(path : String, parser : CountingParser, pipeline : Chiasmus::Discovery::Pipeline, cache_dir : String? = nil) : Chiasmus::Graph::Extractor::UnifiedFileResult
    file = Chiasmus::Graph::SourceFile.new(path, SOURCE)
    Chiasmus::Graph::Extractor.extract_with_discovery(
      file, "java", parser, cache_dir: cache_dir, repo_key: "discovery-spec", discovery_pipeline: pipeline
    ) || raise "expected unified extraction"
  end

  describe Chiasmus::Graph::Extractor do
    it "runs the same provider for native discovery and shared extraction and relocates warm results" do
      DiscoveryCacheFixtures.with_cache do |dir|
        first_path = DiscoveryCacheFixtures.checkout(dir, "first")
        second_path = DiscoveryCacheFixtures.checkout(dir, "second")
        cache_dir = File.join(dir, "cache")
        parser = CountingParser.new
        pipeline = DiscoveryCacheFixtures.pipeline
        cold = DiscoveryCacheFixtures.extract(first_path, parser, pipeline, cache_dir)
        parser.parse_count.get.should eq(1)
        Chiasmus::Graph::GraphCache.close_file_cache_stores_for_test
        warm = DiscoveryCacheFixtures.extract(second_path, parser, pipeline, cache_dir)
        parser.parse_count.get.should eq(1)

        native = Chiasmus::Discovery.discover_file("java", SOURCE, second_path, pipeline: pipeline)
        uncached = DiscoveryCacheFixtures.extract(second_path, parser, pipeline)

        warm.discovery.should eq(native)
        warm.discovery.parser_mode.should eq("tree-sitter")
        warm.discovery.items.map(&.file).uniq.should eq([second_path])
        warm.discovery.test_reports.should eq(cold.discovery.test_reports.map(&.with_file_path(second_path)))
        warm.discovery.test_reports.first.candidates.first.owner.should eq("program")
        warm.discovery.test_reports.first.diagnostics.map(&.code).should eq(["fixture"])
        warm.should eq(uncached)
      end
    end

    it "reparses when the provider version or resolved options change" do
      DiscoveryCacheFixtures.with_cache do |cache_dir|
        path = File.join(cache_dir, "Greeter.java")
        parser = CountingParser.new
        original = DiscoveryCacheFixtures.pipeline
        DiscoveryCacheFixtures.extract(path, parser, original, cache_dir)
        DiscoveryCacheFixtures.extract(path, parser, original, cache_dir)
        parser.parse_count.get.should eq(1)

        versioned = DiscoveryCacheFixtures.pipeline(version: "2")
        result = DiscoveryCacheFixtures.extract(path, parser, versioned, cache_dir)
        parser.parse_count.get.should eq(2)
        result.discovery.test_reports.first.providers.first.descriptor.version.should eq("2")

        configured = DiscoveryCacheFixtures.pipeline(version: "2", options: {"name" => "configured"})
        result = DiscoveryCacheFixtures.extract(path, parser, configured, cache_dir)
        parser.parse_count.get.should eq(3)
        result.discovery.test_reports.first.candidates.map(&.name).should eq(["configured"])
        DiscoveryCacheFixtures.extract(path, parser, configured, cache_dir).should eq(result)
        parser.parse_count.get.should eq(3)
      end
    end

    it "reparses when another instance of the same extractor changes the declarations it queries" do
      DiscoveryCacheFixtures.with_cache do |cache_dir|
        path = File.join(cache_dir, "Greeter.java")
        parser = CountingParser.new
        classes = ConfiguredJavaExtractor.new("class", "(class_declaration name: (identifier) @name)")
        methods = ConfiguredJavaExtractor.new("method", "(method_declaration name: (identifier) @name)")
        class_pipeline = Chiasmus::Discovery::Pipeline.new([classes] of Chiasmus::Discovery::LanguageExtractor)
        method_pipeline = Chiasmus::Discovery::Pipeline.new([methods] of Chiasmus::Discovery::LanguageExtractor)

        class_results = DiscoveryCacheFixtures.extract(path, parser, class_pipeline, cache_dir)
        class_results.discovery.items.map(&.kind).should eq(["class"])
        DiscoveryCacheFixtures.extract(path, parser, class_pipeline, cache_dir).should eq(class_results)
        parser.parse_count.get.should eq(1)

        method_results = DiscoveryCacheFixtures.extract(path, parser, method_pipeline, cache_dir)
        method_results.discovery.items.map(&.kind).should eq(["method"])
        DiscoveryCacheFixtures.extract(path, parser, method_pipeline, cache_dir).should eq(method_results)
        parser.parse_count.get.should eq(2)
      end
    end

    it "retains unsupported provenance on a warm declaration extraction" do
      DiscoveryCacheFixtures.with_cache do |cache_dir|
        path = File.join(cache_dir, "Greeter.java")
        parser = CountingParser.new
        pipeline = Chiasmus::Discovery.default_pipeline
        cold = DiscoveryCacheFixtures.extract(path, parser, pipeline, cache_dir)
        Chiasmus::Graph::GraphCache.close_file_cache_stores_for_test
        warm = DiscoveryCacheFixtures.extract(path, parser, pipeline, cache_dir)

        parser.parse_count.get.should eq(1)
        warm.should eq(cold)
        warm.discovery.items.map(&.name).should contain("Greeter")
        warm.discovery.test_reports.first.status.should eq(Status::Unsupported)
      end
    end

    it "returns failed and partial reports with declarations and retries them under the same signature" do
      DiscoveryCacheFixtures.with_cache do |cache_dir|
        path = File.join(cache_dir, "Greeter.java")
        parser = CountingParser.new
        failed = DiscoveryCacheFixtures.extract(path, parser, DiscoveryCacheFixtures.pipeline(status: Status::Failed), cache_dir)
        failed.discovery.items.map(&.name).should contain("Greeter")
        failed.discovery.test_reports.first.status.should eq(Status::Failed)
        failed.discovery.test_reports.first.diagnostics.first.message.should contain("fixture query failed")

        partial = DiscoveryCacheFixtures.extract(path, parser, DiscoveryCacheFixtures.pipeline(status: Status::Partial), cache_dir)
        partial.discovery.test_reports.first.status.should eq(Status::Partial)
        partial.discovery.test_reports.first.candidates.map(&.name).should eq(["greet"])

        recovered = DiscoveryCacheFixtures.extract(path, parser, DiscoveryCacheFixtures.pipeline, cache_dir)
        parser.parse_count.get.should eq(3)
        recovered.discovery.test_reports.first.status.should eq(Status::Ok)
      end
    end
  end
end
