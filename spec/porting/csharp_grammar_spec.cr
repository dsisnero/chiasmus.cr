require "spec"
require "tree_sitter"
require "../../src/porting/parser"
require "../../src/chiasmus/graph/parser_service"

private def csharp_grammar_directory : String?
  candidates = [
    ENV["PORTING_GRAMMAR_DIR"]?,
    ENV["CHIASMUS_GRAMMAR_DIR"]?,
    File.expand_path("../../grammars/tree-sitter-c-sharp", __DIR__),
  ].compact
  candidates.find do |directory|
    File.file?(File.join(directory, TreeSitterManager::Platform.lib_name("csharp")))
  end
end

describe Porting::Parser do
  it "loads a prebuilt C# grammar through its c_sharp symbol" do
    directory = csharp_grammar_directory || pending!("C# grammar not available")
    service = Porting::Parser::Service.new(
      [Porting::Parser::LanguageRegistration.new("cs", "csharp", "csharp")],
      {"csharp" => directory},
    )

    source = "namespace Demo { public class Widget { public void Run() {} } }"
    result = service.parse_async(source, "Widget.cs").receive
    result.success?.should be_true
    tree = result.value.try(&.tree) || fail("Expected a parsed C# tree")
    tree.root_node.has_error?.should be_false
    tree.root_node.type.should eq("compilation_unit")

    grammar_path = File.join(directory, TreeSitterManager::Platform.lib_name("csharp"))
    hosted = Chiasmus::Graph::Parser::LanguageGateway.new
    hosted.load_language_from_grammar_path("csharp", grammar_path).should_not be_nil
  end
end
