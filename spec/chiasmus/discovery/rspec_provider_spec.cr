require "spec"
require "tree-sitter-manager"
require "../../../src/chiasmus/discovery/providers/rspec"
require "../../../src/chiasmus/discovery"

private alias RSpecProvider = Chiasmus::Discovery::Providers::RSpec
private alias RSpecDiscovery = Porting::Discovery

private def inspect_rspec(source : String, path : String = "spec/parser_spec.rb", options : Hash(String, String) = {} of String => String) : RSpecDiscovery::AugmentationResult
  language = TreeSitterManager::GrammarLoader.load_language("ruby") || raise "Ruby grammar is required"
  parser = TreeSitter::Parser.new(language: language)
  tree = parser.parse(source)
  context = RSpecDiscovery::Context(TreeSitter::Node).new(tree.root_node, source, path, "ruby", "ruby", options)
  result = RSpecProvider.new.discover(context)
  tree.root_node
  parser.language
  result
end

describe RSpecProvider do
  it "recognizes RSpec declarations and keeps legacy names, lexical ownership, and spans" do
    source = <<-'RUBY'
      raise "discovery must not execute Ruby"
      ::RSpec.describe Parser do
        context "records" do
          it "keeps the parser's label" do end
          specify("décode") { true }
          example 'without a block'
          fit(%q[focused]) { true }
          xspecify 'skipped' do end
          pending 'pending' do end
          skip 'disabled'
        end
        context 'errors' do
          it 'keeps the parser' do end
        end
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Ok)
    result.candidates.map(&.name).should eq([
      "keeps the parser", "décode", "without a block", "focused", "skipped", "pending", "disabled", "keeps the parser",
    ])
    result.candidates.map(&.owner).should eq(Array.new(7, "Parser / records") + ["Parser / errors"])
    result.candidates.map { |candidate| candidate.metadata["example_status"] }.should eq(%w[declared declared pending focused skipped pending skipped declared])
    first, second = result.candidates
    first.metadata["description"].should eq("keeps the parser's label")
    first.metadata["dsl"].should eq("it")
    first.metadata["name_projection"].should eq("legacy_regex")
    location = second.span || raise "example should carry a source span"
    location.start_line.should eq(5)
    location.start_column.should eq(4)
    location.end_column.should eq(31)
    source.byte_slice(location.start_byte, location.end_byte - location.start_byte).should eq(%(specify("décode") { true }))
    first.span.should_not eq(result.candidates.last.span)
  end

  it "uses explicit test file scope consistently across path formats and project overrides" do
    source = %(RSpec.describe Parser do\n  it 'runs' do end\nend)
    ["parser_spec.rb", "lib/parser_spec.rb", "spec/parser_spec.rb", "./spec/nested/parser_spec.rb", "/checkout/spec/parser_spec.rb", "C:\\checkout\\spec\\parser_spec.rb"].each do |path|
      inspect_rspec(source, path).candidates.map(&.name).should eq(["runs"])
    end

    ["lib/parser.rb", "parser.rb", "spec/support/parser.rb", "spec/../lib/parser.rb", "parser_spec.cr"].each do |path|
      result = inspect_rspec(source, path)
      result.status.should eq(RSpecDiscovery::Status::Ok)
      result.candidates.should be_empty
      result.diagnostics.map(&.code).should eq(["rspec_scope_excluded"])
    end

    custom_scope = {"rspec.test_glob" => "**/checks/**/*.rb"}
    inspect_rspec(source, "/checkout/checks/parser.rb", custom_scope).candidates.map(&.name).should eq(["runs"])
    inspect_rspec(source, "spec/parser_spec.rb", custom_scope).candidates.should be_empty
  end

  it "fails explicitly when the configured test glob is blank" do
    result = inspect_rspec("RSpec.describe Parser do; end", options: {"rspec.test_glob" => " \t "})
    result.status.should eq(RSpecDiscovery::Status::Failed)
    result.candidates.should be_empty
    result.diagnostics.map(&.code).should eq(["rspec_invalid_scope"])
  end

  it "ignores look-alike DSL calls outside the lexical declaration context" do
    source = <<-'RUBY'
      it 'top-level call'
      other.describe Parser do
        it 'foreign group'
      end
      RSpec.describe 'real group' do
        # it 'comment'
        text = <<~DOC
          it 'heredoc'
        DOC
        other.it 'foreign receiver'
        before { it 'hook' }
        let(:value) { it 'helper block' }
        def helper; it 'method'; end
        class Helper; it 'class'; end
        callback = -> { it 'lambda' }
        it 'runtime body' do
          it 'nested inside an example'
          pending 'runtime pending status'
        end
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Ok)
    result.candidates.map(&.name).should eq(["runtime body"])
    result.diagnostics.should be_empty
  end

  it "keeps static evidence for templates, interpolated names, and generated declarations" do
    source = <<-'RUBY'
      RSpec.shared_examples :round_trip do
        it 'template' do end
      end
      RSpec.describe group_name do
        shared_context 'context' do
          it 'context template' do end
        end
        include_examples :round_trip
        include_context context_name
        cases.each do |value|
          it "uses #{value ? 'first' : 'second'}" do end
        end
        it 'only sometimes' do end if enabled?
        it generated_name do end
        it { matcher }
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Partial)
    result.candidates.map(&.name).should eq(["template", "context template", "uses \#{value ? ", "only sometimes"])
    result.candidates.first.metadata["template"].should eq("true")
    result.candidates[1].metadata["template"].should eq("true")
    interpolated = result.candidates[2]
    interpolated.metadata["description"].should eq("uses \#{value ? 'first' : 'second'}")
    interpolated.metadata["description_kind"].should eq("interpolated")
    interpolated.metadata["dynamic_context"].should eq("true")
    result.candidates[3].metadata["dynamic_context"].should eq("true")

    diagnostics = result.diagnostics.group_by(&.code)
    diagnostics["rspec_shared_definition"].map { |item| item.metadata["description"] }.should eq(["round_trip", "context"])
    diagnostics["rspec_shared_reference"].map { |item| item.metadata["description"] }.should eq(["round_trip", "context_name"])
    diagnostics["rspec_dynamic_description"].size.should eq(2)
    diagnostics["rspec_dynamic_group"].size.should eq(1)
    diagnostics["rspec_dynamic_context"].size.should eq(2)
    diagnostics["rspec_anonymous_example"].size.should eq(1)
    result.diagnostics.each { |item| item.span.should_not be_nil }
  end

  it "reports syntax recovery instead of claiming complete coverage" do
    source = <<-'RUBY'
      ]
      RSpec.describe Parser do
        it 'recovered' do end
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Partial)
    result.candidates.map(&.name).should eq(["recovered"])
    diagnostic = result.diagnostics.find { |item| item.code == "rspec_syntax_error" } || raise "syntax failure diagnostic is required"
    diagnostic.span.should_not be_nil
  end

  it "recognizes self in a group and keeps forwarded blocks visible as dynamic" do
    source = <<-'RUBY'
      RSpec.fdescribe Parser do
        self.context 'nested' do
          self.it('runs') { true }
          self.specify('forwards a block', &implementation)
          other.it('not a declaration') { true }
        end
        self.context('forwarded group', &group_definition)
        xcontext 'skipped group' do
          example('skipped by owner') { true }
        end
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Partial)
    result.candidates.map(&.name).should eq(["runs", "forwards a block", "skipped by owner"])
    result.candidates.map(&.owner).should eq(["Parser / nested", "Parser / nested", "Parser / skipped group"])
    result.candidates.map { |candidate| candidate.metadata["example_status"] }.should eq(%w[focused dynamic skipped])
    result.diagnostics.map(&.code).should eq(["rspec_dynamic_block", "rspec_dynamic_block"])
    result.diagnostics.compact_map(&.span).map(&.start_line).should eq([4, 7])
  end

  it "preserves verbatim escaped and multiline descriptions without running Ruby" do
    source = <<-'RUBY'
      describe 'group' do
        it 'escapes \' quote' do end
        specify(%Q[verbatim \t sequence]) { true }
        example("first
      second") { true }
        it "" do end
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Partial)
    result.candidates.map(&.name).should eq(["escapes \\", "verbatim \\t sequence", "first\nsecond"])
    result.candidates.first.metadata["description"].should eq("escapes \\' quote")
    result.diagnostics.map(&.code).should eq(["rspec_anonymous_example"])
  end

  it "reports explicit RSpec DSL aliases as dynamic configuration" do
    source = <<-'RUBY'
      RSpec.configure do |config|
        config.alias_example_to :scenario
        config.alias_example_group_to :feature
        formatter.alias_example_to :format_title
      end
      Other.configure { |config| config.alias_example_to :ordinary }
      RSpec.describe 'group' do
        scenario('dynamic DSL') { true }
      end
      RUBY
    result = inspect_rspec(source)
    result.status.should eq(RSpecDiscovery::Status::Partial)
    result.candidates.should be_empty
    result.diagnostics.map(&.code).should eq(Array.new(2, "rspec_dynamic_dsl"))
    result.diagnostics.map { |diagnostic| diagnostic.metadata["description"] }.should eq(["scenario", "feature"])
    result.diagnostics.compact_map(&.span).map(&.start_line).should eq([2, 3])
  end
end

describe "RSpec source occurrence inventory" do
  it "keeps repeated, generated, anonymous and multiline source declarations distinct" do
    source = <<-'RUBY_SOURCE'
      describe 'group' do
        it 'same' do end; it 'same' do end
        context 'other' do
          it 'same' do end
        end
        [1, 2].each do |value|
          it "uses #{value}" do end
        end
        it generated_name do end
        it { matcher }
        example("first
      second") { true }
        it 'unique' do end
      end
      RUBY_SOURCE
    pipeline = Chiasmus::Discovery::Pipeline.new(
      [Chiasmus::Discovery::RubyExtractor.new] of Chiasmus::Discovery::LanguageExtractor,
      augmenters: [RSpecProvider.new(source_occurrences: true)],
    )
    language = TreeSitterManager::GrammarLoader.load_language("ruby") || raise "Ruby grammar is required"
    parser = TreeSitter::Parser.new(language: language)
    tree = parser.parse(source)
    result = pipeline.extract_result_from_tree("ruby", tree.root_node, source, "spec/parser_spec.rb")
    tests = result.items.select(&.kind.==("test"))
    tests.size.should eq(8)
    tests.map(&.id).uniq.size.should eq(8)
    tests.map(&.id).should contain("spec/parser_spec.rb::test::unique")
    tests.map(&.id).should eq(pipeline.extract_result_from_tree("ruby", tree.root_node, source, "spec/parser_spec.rb").items.select(&.kind.==("test")).map(&.id))
    tests.all? { |item| !item.name.each_char.any?(&.control?) }.should be_true
    candidates = result.test_reports.first.candidates
    candidates.size.should eq(8)
    candidates.count { |candidate| candidate.metadata["description"] == "same" }.should eq(3)
    result.test_reports.first.diagnostics.map(&.code).should_not contain("test_id_collision")
    result.test_reports.first.status.should eq(RSpecDiscovery::Status::Partial)
    candidates.all? { |candidate| candidate.span && candidate.metadata["inventory"] == "source_occurrences" }.should be_true
  end
end

describe "RSpec occurrence label reservation" do
  it "does not collide with a literal that resembles a generated label" do
    source = "describe 'g' do\n it 'same' do end; it 'same' do end\nend\n"
    offset = source.index("it 'same'").not_nil!
    source = source.sub("end\n", "end\n it 'same [rspec:#{offset}]' do end\n")
    language = TreeSitterManager::GrammarLoader.load_language("ruby") || raise "Ruby grammar is required"
    parser = TreeSitter::Parser.new(language: language)
    tree = parser.parse(source)
    context = RSpecDiscovery::Context(TreeSitter::Node).new(tree.root_node, source, "spec/g_spec.rb", "ruby", "ruby")
    result = RSpecProvider.new(source_occurrences: true).discover(context)
    result.candidates.size.should eq(3)
    result.candidates.map(&.name).uniq.size.should eq(3)
    result.candidates.last.name.should eq("same [rspec:#{offset}]")
    result.candidates.first.name.should eq("same [rspec:#{offset}]#")
  end
end
