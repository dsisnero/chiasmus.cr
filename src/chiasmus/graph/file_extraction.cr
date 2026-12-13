require "./types"
require "./declaration_identity"
require "../../porting/typed_extraction/declarations"

module Chiasmus
  module Graph
    # Compatibility entry point for hosted callers with a CodeGraph.
    module FileExtraction
      alias Parameter = ::Porting::TypedExtraction::Parameter
      alias Declaration = ::Porting::TypedExtraction::Declaration
      alias Result = ::Porting::TypedExtraction::Result

      TYPED_LANGUAGES = ::Porting::TypedExtraction::TYPED_LANGUAGES
      RUST_NODE_KINDS = ::Porting::TypedExtraction::RUST_NODE_KINDS

      extend self

      def extract(language : String, tree : TreeSitter::Tree, source : String, file_path : String, graph : CodeGraph, logical_path : String? = nil) : Result
        if TYPED_LANGUAGES.includes?(language)
          return ::Porting::TypedExtraction.extract(language, tree, source, file_path, logical_path)
        end

        definitions = graph.defines.map do |fact|
          ::Porting::TypedExtraction::Definition.new(fact.file, fact.name, fact.kind.to_prolog_atom, fact.span, fact.signature, fact.qualified_name)
        end
        tree.root_node
        ::Porting::TypedExtraction.from_definitions(language, definitions)
      end
    end
  end
end
