require "spec"
require "../../src/porting/discovery"

module PortingDiscoveryFixtures
  include Porting::Discovery

  class StaticProvider < Augmenter(String)
    property descriptor : Descriptor

    def initialize(@descriptor : Descriptor, @result : AugmentationResult)
    end

    def discover(context : Context(String)) : AugmentationResult
      @result
    end
  end

  class RaisingProvider < Augmenter(String)
    def descriptor : Descriptor
      Descriptor.new("broken", "1", "ruby")
    end

    def discover(context : Context(String)) : AugmentationResult
      raise "query failed for #{context.file_path}"
    end
  end

  def self.provider(id : String, status : Status, language : String = "ruby", version : String = "1") : StaticProvider
    StaticProvider.new(Descriptor.new(id, version, language), AugmentationResult.new(status))
  end

  def self.context : Context(String)
    Context(String).new("root", "source", "example_spec.rb", "ruby", "ruby")
  end

  def self.discover(*providers : Augmenter(String)) : Report
    Coordinator(String).new(Registry(String).new(providers.to_a)).discover_tests(context)
  end

  describe Porting::Discovery do
    it "distinguishes supported zero, unsupported capabilities, and providers in other languages" do
      empty = PortingDiscoveryFixtures.provider("ruby", Status::Ok)
      unsupported = PortingDiscoveryFixtures.provider("optional", Status::Unsupported)
      foreign = PortingDiscoveryFixtures.provider("python", Status::Ok, language: "python")

      PortingDiscoveryFixtures.discover(empty, foreign).status.should eq(Status::Ok)
      PortingDiscoveryFixtures.discover(empty, foreign).candidates.should be_empty
      PortingDiscoveryFixtures.discover(unsupported).status.should eq(Status::Unsupported)
      PortingDiscoveryFixtures.discover(foreign).status.should eq(Status::Unsupported)
      PortingDiscoveryFixtures.discover(foreign).providers.should be_empty
    end

    it "captures provider exceptions and distinguishes failed and incomplete results" do
      broken = PortingDiscoveryFixtures::RaisingProvider.new
      supported = PortingDiscoveryFixtures.provider("working", Status::Ok)
      incomplete = PortingDiscoveryFixtures.provider("limited", Status::Partial)
      unsupported = PortingDiscoveryFixtures.provider("optional", Status::Unsupported)

      failed = PortingDiscoveryFixtures.discover(broken, unsupported)
      failed.status.should eq(Status::Failed)
      failed.providers.first.descriptor.id.should eq("broken")
      failed.diagnostics.first.message.should contain("query failed for example_spec.rb")
      partial = PortingDiscoveryFixtures.discover(broken, supported)
      partial.status.should eq(Status::Partial)
      partial.providers.map(&.status).should eq([Status::Failed, Status::Ok])
      PortingDiscoveryFixtures.discover(supported, unsupported).status.should eq(Status::Partial)
      PortingDiscoveryFixtures.discover(incomplete).status.should eq(Status::Partial)
    end

    it "keeps distinct occurrences and provider provenance across JSON round trips" do
      first = Candidate.new("describes twice", Span.new(0, 15, 1, 0, 1, 15), owner: "Group", metadata: {"framework" => "native"})
      second = Candidate.new("describes twice", Span.new(16, 31, 2, 0, 2, 15))
      result = AugmentationResult.new(Status::Partial, [first, second], [Diagnostic.new("dynamic", "dynamic example")])
      provider = PortingDiscoveryFixtures::StaticProvider.new(Descriptor.new("example", "2", "ruby"), result)
      report = Report.from_json(PortingDiscoveryFixtures.discover(provider).to_json)

      report.status.should eq(Status::Partial)
      report.file_path.should eq("example_spec.rb")
      report.language.should eq("ruby")
      report.with_file_path("relative/example_spec.rb").file_path.should eq("relative/example_spec.rb")
      report.providers.first.descriptor.version.should eq("2")
      report.candidates.map(&.span).should eq([first.span, second.span])
      report.candidates.map(&.name).should eq(["describes twice", "describes twice"])
      report.candidates.first.owner.should eq("Group")
      report.candidates.first.metadata.should eq({"framework" => "native"})
      report.diagnostics.first.code.should eq("dynamic")
    end

    it "snapshots context options, registry membership, and descriptors" do
      options = {"enabled" => "yes"}
      context = Context(String).new("borrowed", "source", "example_spec.rb", "ruby", "ruby", options)
      options["enabled"] = "no"
      context.options.clear
      context.options.should eq({"enabled" => "yes"})
      context.root.should eq("borrowed")

      provider = PortingDiscoveryFixtures.provider("ruby", Status::Ok)
      providers = [provider] of Augmenter(String)
      registry = Registry(String).new(providers)
      signature = registry.signature("ruby")
      providers.clear
      provider.descriptor = Descriptor.new("ruby", "2", "ruby")
      registry.signature("ruby").should eq(signature)
      extended = registry.with_provider(PortingDiscoveryFixtures.provider("native", Status::Ok))
      extended.capabilities("ruby").map(&.id).should eq(["native", "ruby"])
      extended.capabilities("ruby").last.version.should eq("1")
      registry.capabilities("ruby").map(&.id).should eq(["ruby"])
      expect_raises(ArgumentError, "ruby") { registry.with_provider(provider) }
      report = Coordinator(String).new(registry).discover_tests(context)
      report.providers.first.descriptor.version.should eq("1")
    end

    it "rejects blank descriptor fields at every registration entry point" do
      registry = Registry(String).new([] of Augmenter(String))
      [
        {"id", Descriptor.new("", "1", "ruby")},
        {"version", Descriptor.new("test", " ", "ruby")},
        {"language", Descriptor.new("test", "1", "\t")},
      ].each do |field, descriptor|
        provider = StaticProvider.new(descriptor, AugmentationResult.new(Status::Ok))
        expect_raises(ArgumentError, field) { Registry(String).new([provider]) }
        expect_raises(ArgumentError, field) { registry.with_provider(provider) }
      end
    end

    it "rejects duplicate provider IDs and produces stable language-specific signatures" do
      native = PortingDiscoveryFixtures.provider("native", Status::Ok)
      optional = PortingDiscoveryFixtures.provider("optional", Status::Unsupported)
      foreign = PortingDiscoveryFixtures.provider("foreign", Status::Ok, language: "python")
      changed = PortingDiscoveryFixtures.provider("native", Status::Ok, version: "2")

      expect_raises(ArgumentError, "native") { Registry(String).new([native, changed]) }

      signature = Registry(String).new([native, optional]).signature("ruby", {"first" => "1", "second" => "2"})
      Registry(String).new([foreign, optional, native]).signature("ruby", {"second" => "2", "first" => "1"}).should eq(signature)
      Registry(String).new([changed, optional]).signature("ruby", {"first" => "1", "second" => "2"}).should_not eq(signature)
      Registry(String).new([native, optional]).signature("ruby", {"first" => "0", "second" => "2"}).should_not eq(signature)
    end
  end
end
