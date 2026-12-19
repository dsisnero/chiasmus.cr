require "spec"
require "../../src/porting/cli/native"

private def discovery_report(file : String, status : Porting::Discovery::Status,
                             diagnostics : Array(Porting::Discovery::Diagnostic) = [] of Porting::Discovery::Diagnostic) : Porting::Discovery::Report
  descriptor = Porting::Discovery::Descriptor.new("chiasmus.discovery", "1", "rust")
  provider = Porting::Discovery::ProviderResult.new(descriptor, status,
    [] of Porting::Discovery::Candidate, diagnostics)
  Porting::Discovery::Report.new(file, "rust", status, [provider])
end

describe Porting::CLI::Native do
  it "keeps only the failed files in incomplete discovery details" do
    span = Porting::Span.new(120, 124, 7, 2, 7, 6)
    diagnostic = Porting::Discovery::Diagnostic.new("syntax_error", "Parser recovered from syntax errors", span)
    reports = [
      discovery_report("src/good.rs", Porting::Discovery::Status::Ok),
      discovery_report("tests/data/bad.rs", Porting::Discovery::Status::Failed, [diagnostic]),
    ]

    details = Porting::CLI::Native.incomplete_details(reports)

    details["parser_mode"].as_s.should eq("tree-sitter")
    details["files"].as_i.should eq(2)
    details["items"]?.should be_nil
    failed = details["failed"].as_a
    failed.size.should eq(1)
    failed[0]["file"].as_s.should eq("tests/data/bad.rs")
    failed[0]["status"].as_s.should eq("failed")
    failed[0]["diagnostics"].as_a[0]["span"]["start_line"].as_i.should eq(7)
  end
end

require "file_utils"

describe "configured RSpec source inventory" do
  it "returns every lexical example while retaining runtime limitations and rejecting syntax errors" do
    # Exported-package checks compile fixtures outside the checkout and supply
    # their separately built grammars through this explicit fixture directory.
    if directory = ENV["PORTING_DISCOVERY_GRAMMAR_DIR"]?
      TreeSitterManager::GrammarLoader.register_grammar_directory(directory)
    end
    library = TreeSitterManager::GrammarLoader.find_grammar_library("ruby") || raise "Ruby grammar is required"
    directory = File.tempname("porting-rspec-source")
    begin
      Dir.mkdir_p(File.join(directory, "spec"))
      source = File.join(directory, "spec", "source_spec.rb")
      File.write(source, <<-'RUBY_SOURCE')
        ROOT = 0
        module Outer
          module Inner
            class Nested
              VALUE ||= 1
              Scope::QUALIFIED, (FIRST, *REST) = 2, [3, 4]
              ::ROOT = 5
              local = READ_ONLY
              def unchanged; end
            end
          end
          module Scope::Qualified; end
        end
        module Other
          module Inner
            VALUE = 6
          end
        end
        module :: Outer::Inner; end
        class ::Outer::QualifiedClass; end
        describe 'source' do
          it 'same' do end; it 'same' do end
          cases.each { |value| it("uses #{value}") {} }
          it generated_name do end
          it { matcher }
        end
        RUBY_SOURCE
      config_path = File.join(directory, "porting.json")
      File.write(config_path, {
        version: 1, source_root: directory, target_root: directory,
        native: {
          parser:              "tree-sitter",
          registrations:       [{extension: "rb", logical_language: "ruby", grammar_language: "ruby"}],
          grammar_directories: {ruby: File.dirname(library)},
          scope:               {root: "source", language: "ruby", include_paths: ["spec"], exclude_patterns: [] of String},
        },
      }.to_json)
      config = Porting::CLI::Configuration.load(config_path)
      result = Porting::CLI::Native.run("discover", config, nil)
      result["test_inventory"].as_s.should eq("source_occurrences")
      result["runtime_test_coverage_complete"].as_bool.should be_false
      items = result["items"].as_a
      physical_source = File.read(source)
      first_root = physical_source.byte_index("ROOT = 0")
      second_root = physical_source.byte_index("::ROOT = 5")
      first_inner = physical_source.byte_index("module Inner")
      second_inner = physical_source.byte_index("module :: Outer::Inner")
      items.select { |item| item["kind"].as_s == "module" }.map { |item| item["name"].as_s }.sort.should eq(
        ["Other", "Other::Inner", "Outer", "Outer::Inner [ruby:#{first_inner}]",
         "Outer::Inner [ruby:#{second_inner}]", "Outer::Scope::Qualified"].sort,
      )
      items.select { |item| item["kind"].as_s == "const" }.map { |item| item["name"].as_s }.sort.should eq(
        ["Other::Inner::VALUE", "Outer::Inner::Nested::FIRST", "Outer::Inner::Nested::REST",
         "Outer::Inner::Nested::Scope::QUALIFIED", "Outer::Inner::Nested::VALUE",
         "ROOT [ruby:#{first_root}]", "ROOT [ruby:#{second_root}]"].sort,
      )
      items.select { |item| item["kind"].as_s == "class" }.map { |item| item["name"].as_s }.sort.should eq(
        ["Outer::Inner::Nested", "Outer::QualifiedClass"],
      )
      items.any? { |item| item["id"].as_s == "spec/source_spec.rb::method::Outer::Inner::Nested#unchanged" }.should be_true
      items.none? { |item| item["kind"].as_s.in?("interface", "definition.module") }.should be_true
      tests = result["items"].as_a.select { |item| item["kind"].as_s == "test" }
      tests.size.should eq(5)
      tests.map { |item| item["id"].as_s }.uniq.size.should eq(5)
      result["test_reports"].as_a.first["status"].as_s.downcase.should eq("partial")
      File.write(source, "describe 'static' do\n it('one') {}\nend\n")
      static = Porting::CLI::Native.run("discover", config, nil)
      static["runtime_test_coverage_complete"].as_bool.should be_false
      File.write(source, "describe 'broken' do\n it('example') {}\n")
      error = expect_raises(Porting::CLI::CommandError) { Porting::CLI::Native.run("discover", config, nil) }
      error.code.should eq("discovery_incomplete")
      File.write(source, "RSpec.configure { |c| c.alias_example_to :scenario }\n")
      error = expect_raises(Porting::CLI::CommandError) { Porting::CLI::Native.run("discover", config, nil) }
      error.code.should eq("discovery_incomplete")
    ensure
      FileUtils.rm_rf(directory)
    end
  end

  it "does not exempt collisions, failed providers, or unknown diagnostics" do
    ["test_id_collision", "rspec_syntax_error", "rspec_dynamic_dsl", "future_diagnostic"].each do |code|
      descriptor = Porting::Discovery::Descriptor.new("chiasmus.rspec", "2", "ruby")
      provider = Porting::Discovery::ProviderResult.new(descriptor, Porting::Discovery::Status::Partial,
        [] of Porting::Discovery::Candidate, [Porting::Discovery::Diagnostic.new(code, code)])
      report = Porting::Discovery::Report.new("spec/source_spec.rb", "ruby", Porting::Discovery::Status::Partial, [provider])
      Porting::CLI::Native.source_inventory_complete?(report).should be_false
    end
    Porting::CLI::Native.source_inventory_complete?(discovery_report("bad.rb", Porting::Discovery::Status::Failed)).should be_false
    Porting::CLI::Native.source_inventory_complete?(discovery_report("partial.rb", Porting::Discovery::Status::Partial)).should be_false
    empty = Porting::Discovery::Report.new("empty.rb", "ruby", Porting::Discovery::Status::Partial, [] of Porting::Discovery::ProviderResult)
    Porting::CLI::Native.source_inventory_complete?(empty).should be_false
  end
end
