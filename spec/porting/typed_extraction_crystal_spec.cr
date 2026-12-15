require "spec"
require "tree_sitter"
require "../../src/porting/native_discovery"
require "../../src/porting/typed_extraction"

private def crystal_language : TreeSitter::Language?
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  Porting::NativeDiscovery.load_language("crystal")
end

describe Porting::TypedExtraction do
  it "records a zero-argument signature for Crystal methods without a parameter list" do
    language = crystal_language
    pending! "crystal grammar not available" unless language

    source = <<-CR
      module Demo
        def bare : String
          "value"
        end

        def blank()
        end

        def with_args(value : Int32) : Int32
          value
        end
      end
      CR
    tree = TreeSitter::Parser.new(language: language).parse(source)
    declarations = Porting::TypedExtraction.extract("crystal", tree, source, "demo.cr").declarations

    bare = declarations.find { |declaration| declaration.name == "bare" } || raise "Expected bare declaration"
    bare.signature.should eq("() -> String")
    bare.parameters.should eq([] of Porting::TypedExtraction::Parameter)
    bare.return_type.should eq("String")

    blank = declarations.find { |declaration| declaration.name == "blank" } || raise "Expected blank declaration"
    blank.signature.should eq("()")

    with_args = declarations.find { |declaration| declaration.name == "with_args" } || raise "Expected with_args declaration"
    with_args.signature.should eq("(Int32 value) -> Int32")
  end
end
