require "spec"
require "file_utils"
require "../../src/chiasmus/discover_cli"

private class DiscoverCLIFailingProvider < Porting::Discovery::Augmenter(TreeSitter::Node)
  def descriptor : Porting::Discovery::Descriptor
    Porting::Discovery::Descriptor.new("fixture.failure", "1", "java")
  end

  def discover(context : Porting::Discovery::Context(TreeSitter::Node)) : Porting::Discovery::AugmentationResult
    raise "fixture test query failed"
  end
end

private def with_surface_fixture(path : String, source : String, &)
  dir = File.join(Dir.tempdir, "discover-cli-surface-#{Random::Secure.hex(8)}")
  absolute_path = File.join(dir, path)
  Dir.mkdir_p(File.dirname(absolute_path))
  File.write(absolute_path, source)
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Chiasmus::DiscoverCLI do
  it "distinguishes missing Ruby test support from a successful empty scan" do
    with_surface_fixture("spec/sample_spec.rb", "RSpec.describe('sample') { it('works') {} }") do |dir|
      pipeline = Chiasmus::Discovery::Pipeline.new([Chiasmus::Discovery::RubyExtractor.new])
      output = IO::Memory.new
      error = IO::Memory.new
      args = ["--language", "ruby", "--dir", dir, "--surface", "tests", "--format", "json"]
      Chiasmus::DiscoverCLI.run(args, output: output, error: error, pipeline: pipeline).should eq(2)

      report = JSON.parse(output.to_s)
      report["schema_version"].as_i.should eq(1)
      report["surface"].as_s.should eq("tests")
      report["parser_mode"].as_s.should eq("tree-sitter")
      report["items"].as_a.should be_empty
      file_report = report["test_reports"].as_a.first
      file_report["file_path"].as_s.should eq("spec/sample_spec.rb")
      file_report["status"].as_s.should eq("unsupported")
      error.to_s.should contain("unsupported")
    end
  end

  it "reports equivalent RSpec results directly and through a cold and warm cache" do
    with_surface_fixture("spec/sample_spec.rb", "RSpec.describe('sample') { it('works') {} }") do |dir|
      args = ["--language", "ruby", "--dir", dir, "--surface", "tests", "--format", "json"]
      direct = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args, output: direct).should eq(0)

      expected = JSON.parse(direct.to_s)
      expected["items"].as_a.map { |item| item["id"].as_s }.should eq(["spec/sample_spec.rb::test::works"])
      report = expected["test_reports"].as_a.first
      report["file_path"].as_s.should eq("spec/sample_spec.rb")
      provider = report["providers"].as_a.first
      provider["descriptor"]["id"].as_s.should eq("chiasmus.rspec")
      provider["candidates"].as_a.first["span"]["start_line"].as_i.should eq(1)

      2.times do
        cached = IO::Memory.new
        Chiasmus::DiscoverCLI.run(args + ["--cache-dir", File.join(dir, "cache")], output: cached).should eq(0)
        JSON.parse(cached.to_s).should eq(expected)
      end
    end
  end

  it "resolves custom RSpec scope relative to the scan root in both CLI paths" do
    with_surface_fixture("checks/sample.rb", "RSpec.describe('sample') { it('works') {} }") do |dir|
      pipeline = Chiasmus::Discovery::Pipeline.new(
        [Chiasmus::Discovery::RubyExtractor.new],
        augmenters: [Chiasmus::Discovery::Providers::RSpec.new],
        options: {Chiasmus::Discovery::Providers::RSpec::GLOB_OPTION => "checks/*.rb"},
      )
      args = ["--language", "ruby", "--surface", "tests", "--format", "json"]
      cache_args = ["--cache-dir", File.join(dir, "cache")]
      included = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args + ["--dir", dir], output: included, pipeline: pipeline).should eq(0)
      JSON.parse(included.to_s)["items"].as_a.map { |item| item["id"].as_s }.should eq(["checks/sample.rb::test::works"])
      cached = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args + ["--dir", dir] + cache_args, output: cached, pipeline: pipeline).should eq(0)
      JSON.parse(cached.to_s).should eq(JSON.parse(included.to_s))

      excluded = IO::Memory.new
      excluded_args = args + ["--dir", File.join(dir, "checks")]
      Chiasmus::DiscoverCLI.run(excluded_args, output: excluded, pipeline: pipeline).should eq(0)
      report = JSON.parse(excluded.to_s)
      report["items"].as_a.should be_empty
      diagnostics = report["test_reports"][0]["providers"][0]["diagnostics"]
      diagnostics[0]["code"].as_s.should eq("rspec_scope_excluded")
      cached = IO::Memory.new
      Chiasmus::DiscoverCLI.run(excluded_args + cache_args, output: cached, pipeline: pipeline).should eq(0)
      JSON.parse(cached.to_s).should eq(report)
    end
  end

  it "reports successful empty RSpec scans and unsupported regex-only scans" do
    with_surface_fixture("sample_spec.rb", "class Helper; end") do |dir|
      args = ["--language", "ruby", "--dir", dir, "--surface", "tests", "--format", "json"]
      output = IO::Memory.new
      error = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args, output: output, error: error).should eq(0)
      report = JSON.parse(output.to_s)
      report["items"].as_a.should be_empty
      provider = report["test_reports"][0]["providers"][0]
      provider["status"].as_s.should eq("ok")
      provider["diagnostics"].as_a.should be_empty
      error.to_s.should be_empty

      output = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args + ["--parser", "regex"], output: output, error: error).should eq(2)
      provider = JSON.parse(output.to_s)["test_reports"][0]["providers"][0]
      provider["status"].as_s.should eq("unsupported")
      provider["diagnostics"][0]["code"].as_s.should eq("native_provider_unavailable")
    end
  end

  it "succeeds for supported Rust tests when a file contains only a helper" do
    with_surface_fixture("lib.rs", "fn helper() {}\n") do |dir|
      output = IO::Memory.new
      error = IO::Memory.new
      args = ["--language", "rust", "--dir", dir, "--surface", "tests", "--format", "json"]
      Chiasmus::DiscoverCLI.run(args, output: output, error: error).should eq(0)

      report = JSON.parse(output.to_s)
      report["items"].as_a.should be_empty
      report["test_reports"].as_a.first["status"].as_s.should eq("ok")
      error.to_s.should be_empty
    end
  end

  it "keeps existing test IDs and five-column TSV for the tests surface" do
    with_surface_fixture("src/lib.rs", "fn helper() {}\nmod tests { #[test] fn smoke() {} }\n") do |dir|
      output = IO::Memory.new
      error = IO::Memory.new
      args = ["--language", "rust", "--dir", dir, "--surface", "tests"]
      Chiasmus::DiscoverCLI.run(args, output: output, error: error).should eq(0)

      output.to_s.lines.map(&.split('\t')).should eq([
        ["# source_id", "kind", "status", "crystal_refs", "notes"],
        ["src/lib.rs::test::tests::smoke", "test", "ported", "-", "parser=tree-sitter"],
      ])
      error.to_s.should be_empty
    end
  end

  it "reports identical paths, candidate spans, and provenance from direct and cached Go discovery" do
    with_surface_fixture("src/service_test.go", "package sample\nfunc TestService(t *testing.T) {}\n") do |dir|
      args = ["--language", "go", "--dir", dir, "--surface", "tests", "--format", "json"]
      direct = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args, output: direct).should eq(0)

      expected = JSON.parse(direct.to_s)
      expected["test_reports"].as_a.first["file_path"].as_s.should eq("src/service_test.go")
      expected["items"].as_a.first["span"]["start_line"].as_i.should eq(2)

      2.times do
        cached = IO::Memory.new
        Chiasmus::DiscoverCLI.run(args + ["--cache-dir", File.join(dir, "cache")], output: cached).should eq(0)
        JSON.parse(cached.to_s).should eq(expected)
      end
    end
  end

  it "prints an injected native provider failure in JSON and returns an unsuccessful status through the shared cache" do
    with_surface_fixture("Sample.java", "public class Sample {}\n") do |dir|
      pipeline = Chiasmus::Discovery::Pipeline.new([Chiasmus::Discovery::JavaExtractor.new], augmenters: [DiscoverCLIFailingProvider.new])
      args = ["--language", "java", "--dir", dir, "--surface", "tests", "--format", "json", "--cache-dir", File.join(dir, "cache")]
      output = IO::Memory.new
      error = IO::Memory.new
      Chiasmus::DiscoverCLI.run(args, output: output, error: error, pipeline: pipeline).should eq(2)

      report = JSON.parse(output.to_s)["test_reports"].as_a.first
      report["status"].as_s.should eq("failed")
      provider = report["providers"].as_a.first
      provider["descriptor"]["id"].as_s.should eq("fixture.failure")
      provider["diagnostics"].as_a.first["message"].as_s.should eq("fixture test query failed")
      error.to_s.should contain("fixture test query failed")
    end
  end

  it "exits unsuccessfully with an empty report list when no files match" do
    with_surface_fixture("readme.txt", "fixture") do |dir|
      output = IO::Memory.new
      error = IO::Memory.new
      args = ["--language", "rust", "--dir", dir, "--surface", "tests", "--format", "json"]
      Chiasmus::DiscoverCLI.run(args, output: output, error: error).should eq(2)

      result = JSON.parse(output.to_s)
      result["items"].as_a.should be_empty
      result["test_reports"].as_a.should be_empty
      error.to_s.should contain("No file reports")
    end
  end

  it "rejects invalid output controls before scanning" do
    [["--surface", "unknown"], ["--format", "unknown"], ["--format"]].each do |options|
      output = IO::Memory.new
      error = IO::Memory.new
      Chiasmus::DiscoverCLI.run(options, output: output, error: error).should eq(2)
      output.to_s.should be_empty
      error.to_s.should contain(options.first)
    end
  end
end
