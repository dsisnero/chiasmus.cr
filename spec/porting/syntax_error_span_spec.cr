require "spec"
require "../../src/porting/native_discovery"

private def load_crystal_language : TreeSitter::Language?
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  Porting::NativeDiscovery.load_language("crystal")
end

describe "recovered syntax error location" do
  it "points at the offending construct instead of the whole file" do
    language = load_crystal_language
    pending! "crystal grammar not available" unless language

    parser = TreeSitter::Parser.new
    parser.language = language
    # A block-shorthand setter with a value is valid in the released grammar.
    # Omit the RHS so this remains a genuine recovered syntax error.
    tree = parser.parse("def ok\nend\n\nx = 1.try(&.itself = )\n")
    root = tree.root_node
    root.has_error?.should be_true

    span = Porting::Span.from_error(root)
    whole_file = Porting::Span.from_node(root)

    span.start_line.should eq(4)
    whole_file.start_line.should eq(1)
  end

  it "falls back to the root span when the tree is clean" do
    language = load_crystal_language
    pending! "crystal grammar not available" unless language

    parser = TreeSitter::Parser.new
    parser.language = language
    root = parser.parse("def ok\nend\n").root_node

    root.has_error?.should be_false
    Porting::Span.from_error(root).should eq(Porting::Span.from_node(root))
  end
end
