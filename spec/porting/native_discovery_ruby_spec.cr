require "spec"
require "../../src/porting/native_discovery"

private def discover_configured_ruby(source : String) : Porting::NativeDiscovery::Result
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  language = Porting::NativeDiscovery.load_language("ruby")
  pending! "ruby grammar not available" unless language

  parser = TreeSitter::Parser.new(language: language)
  tree = parser.parse(source)
  tree.root_node.has_error?.should be_false
  pipeline = Porting::NativeDiscovery::Pipeline.new([Porting::NativeDiscovery::RubyExtractor.new(source_inventory: true)] of Porting::NativeDiscovery::LanguageExtractor)
  result = pipeline.extract_result_from_tree("ruby", tree.root_node, source, "parser.rb", configured_grammar: "ruby")
  tree.root_node
  parser.language
  result
end

describe "configured Ruby source discovery" do
  it "distinguishes setters, operators, receiver kinds, and repeated API definitions" do
    source = <<-'RUBY'
      module Outer
        class Parser
          def token=(value); end
          def self.token=(value); end
          def read; end
          def self.read; end
          def []=(key, value); end
          class << self
            def build; end
          end
          def self.build; end
          if condition
            def parse; end
          else
            def parse; end
          end
        end
      end
      RUBY
    result = discover_configured_ruby(source)
    methods = result.items.select(&.kind.==("method"))
    methods.size.should eq(9)
    methods.map(&.name).should contain("Outer::Parser#token=")
    methods.map(&.name).should contain("Outer::Parser.token=")
    methods.map(&.name).should contain("Outer::Parser#[]=")
    methods.map(&.name).should contain("Outer::Parser#read")
    methods.map(&.name).should contain("Outer::Parser.read")
    methods.map(&.name).count(&.starts_with?("Outer::Parser.build [ruby:")).should eq(2)
    methods.map(&.name).count(&.starts_with?("Outer::Parser#parse [ruby:")).should eq(2)
    methods.map(&.id).uniq.size.should eq(methods.size)
    methods.each do |item|
      item.id.should eq("parser.rb::method::#{item.name}")
      source.byte_slice(item.span.not_nil!.bytes).should start_with("def ")
    end

    legacy = Porting::NativeDiscovery.discover_file("ruby", source, "parser.rb")
    legacy.items.select(&.kind.==("method")).map(&.name).sort.should eq(%w[Parser.build Parser.parse Parser.read])
  end

  it "discovers nested Racc-style literal bodies and maps to physical source" do
    source = <<-'RUBY'
      unused = <<'IGNORE'
      def ignored; end
      IGNORE
      self.class.module_eval(<<'...end racc/parser.rb/module_eval...', 'virtual.rb', 700)
      module Racc
        class Parser
          if native
            Parse_Routine = :_racc_do_parse_c
          else
            Parse_Routine = :_racc_do_parse_rb
          end
          class_eval <<~RUBY_TEMPLATE, __FILE__, __LINE__ + 1
            def do_parse
              #{Parse_Routine}(false)
            end
          RUBY_TEMPLATE
        end
      end
      ...end racc/parser.rb/module_eval...
      module Lrama
        class Parser < Racc::Parser
          module_eval(<<-'.,.,', 'parser.y', 19)
          def _reduce_1; "β"; end
          .,.,
          self.class_eval("def escaped\n  'ok'\nend", "ignored.rb", 900)
        end
      end
      ::Lrama::Parser.module_eval('def extended; end')
      RUBY
    result = discover_configured_ruby(source)
    methods = result.items.select(&.kind.==("method")).to_h { |item| {item.name, item.span.not_nil!} }
    methods.keys.sort.should eq(%w[Lrama::Parser#_reduce_1 Lrama::Parser#escaped Lrama::Parser#extended Racc::Parser#do_parse])
    methods.each_value do |span|
      source.byte_slice(span.bytes).should start_with("def ")
      span.start_line.should eq(source.byte_slice(0, span.start_byte).count('\n') + 1)
      span.start_column.should eq(source.byte_slice(0, span.start_byte).split(10.to_u8.chr).last.bytesize)
    end
    methods["Lrama::Parser#_reduce_1"].start_line.should eq(23)
    methods["Lrama::Parser#escaped"].start_line.should eq(methods["Lrama::Parser#escaped"].end_line)
    source.byte_slice(methods["Lrama::Parser#escaped"].bytes).should eq(%q(def escaped\n  'ok'\nend))
    report = result.test_reports.first
    report.status.partial?.should be_true
    report.diagnostics.map(&.code).should eq(["ruby_eval_symbol_interpolation"])
    diagnostic = report.diagnostics.first.span.not_nil!
    diagnostic.start_line.should eq(14)
    source.byte_slice(diagnostic.bytes).should eq(%q(#{Parse_Routine}))
  end

  it "reports unsupported eval without promoting dynamic text to declarations" do
    source = <<-'RUBY'
      class Parser
        class_eval("def #{name}; end")
        class_eval("def apparent; #{unknown}(); end")
        class_eval(source)
        dynamic_receiver.module_eval('def unknown_owner; end')
        class_eval('def malformed;')
        class_eval do
          def literal_block; end
        end
      end
      RUBY
    result = discover_configured_ruby(source)
    result.items.select(&.kind.==("method")).map(&.name).should eq(["Parser#literal_block"])
    diagnostics = result.test_reports.flat_map(&.diagnostics)
    diagnostics.map(&.code).should eq(%w[ruby_eval_interpolation ruby_eval_interpolation ruby_eval_dynamic_source ruby_eval_dynamic_receiver ruby_eval_syntax_error])
    diagnostics.map { |diagnostic| diagnostic.span.not_nil!.start_line }.should eq([2, 3, 4, 5, 6])
  end
end

describe "configured Ruby eval blocks" do
  it "uses known receivers and reports dynamic receivers" do
    source = <<-'RUBY'
      module Outer
        ::Target.class_eval do
          CONST = true
          def from_block; end
          self.module_eval('def from_literal; end')
        end
        receiver.module_eval do
          def unknown_owner; end
        end
      end
      RUBY
    result = discover_configured_ruby(source)
    result.items.select(&.kind.==("method")).map(&.name).should eq(%w[Target#from_block Target#from_literal])
    result.items.select(&.kind.==("const")).map(&.name).should eq(["Outer::CONST"])
    diagnostic = result.test_reports.flat_map(&.diagnostics).first
    diagnostic.code.should eq("ruby_eval_dynamic_receiver")
    diagnostic.span.try(&.start_line).should eq(7)
  end
end

describe "static Ruby eval interpolation" do
  it "uses symbols established in begin/rescue branches and maps multiline interpolation" do
    source = <<-'RUBY'
      class Target
        begin
          ROUTINE = :compiled
        rescue LoadError
          ROUTINE = :interpreted
        end
        class_eval <<~CODE
          def projected
            #{
              ROUTINE
            }()
          end
        CODE
      end
      module Outer
        Target.module_eval('def separately_opened; end')
      end
      RUBY
    result = discover_configured_ruby(source)
    result.items.select(&.kind.==("method")).map(&.name).should eq(%w[Target#projected Target#separately_opened])
    diagnostic = result.test_reports.flat_map(&.diagnostics).first
    diagnostic.code.should eq("ruby_eval_symbol_interpolation")
    span = diagnostic.span || raise "Expected a physical diagnostic span"
    span.start_line.should eq(9)
    span.end_line.should eq(11)
    source.byte_slice(span.bytes).should eq(%q(#{) + "\n        ROUTINE\n      }")
  end

  it "rejects optional and singleton-class bindings and ambiguous command calls" do
    source = <<-'RUBY'
      class Target
        OPTIONAL = :parse if condition
        if condition
          OPTIONAL_BRANCH = :parse
        end
        class << self
          EIGEN = :parse
        end
        KNOWN = :parse
        class_eval("def optional; #{OPTIONAL}(); end")
        class_eval("def optional_branch; #{OPTIONAL_BRANCH}(); end")
        class_eval("def eigen; #{EIGEN}(); end")
        class_eval("def command; parse = []; #{KNOWN} [1]; end")
      end
      RUBY
    result = discover_configured_ruby(source)
    result.items.none?(&.kind.==("method")).should be_true
    diagnostics = result.test_reports.flat_map(&.diagnostics)
    diagnostics.map(&.code).should eq(Array.new(4, "ruby_eval_interpolation"))
    diagnostics.map { |diagnostic| diagnostic.span.try(&.start_line) }.should eq([10, 11, 12, 13])
  end

  it "bounds nested literal parsing and does not execute the source" do
    source = "raise 'Ruby source must never run'\ndef buried; end\n"
    9.times do |index|
      source = "::Receiver.class_eval(<<'BLOCK_#{index}')\n#{source}BLOCK_#{index}\n"
    end
    result = discover_configured_ruby(source)
    result.items.none?(&.kind.==("method")).should be_true
    diagnostic = result.test_reports.flat_map(&.diagnostics).first
    diagnostic.code.should eq("ruby_eval_depth_limit")
    diagnostic.span.try(&.start_line).should eq(9)
  end
end
