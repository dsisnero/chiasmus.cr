require "tree-sitter-manager"
require "../../porting/parser"
require "./parser_language_resolver"
require "./parser_environment"

module Chiasmus
  module Graph
    module Parser
      class GrammarGateway < ::Porting::Parser::GrammarGateway
        def init(cache_dir : String? = nil) : Nil
          TreeSitterManager::GrammarManager.init(cache_dir)
        end

        def ensure_grammar_async(language : String, timeout_ms : Int32 = 120_000) : Channel(TreeSitterManager::BoolResult)
          TreeSitterManager::GrammarManager.instance.ensure_grammar_async(language, timeout_ms)
        end

        def grammar_available_async(language : String) : Channel(TreeSitterManager::BoolResult)
          TreeSitterManager::GrammarManager.instance.grammar_available_async(language)
        end

        def get_grammar_path_async(language : String) : Channel(TreeSitterManager::StringResult)
          TreeSitterManager::GrammarManager.instance.get_grammar_path_async(language)
        end

        def ensure_grammar(language : String, timeout_ms : Int32 = 120_000) : Bool
          TreeSitterManager::GrammarManager.ensure_grammar(language, timeout_ms)
        end

        def get_grammar_path(language : String) : String?
          TreeSitterManager::GrammarManager.get_grammar_path(language)
        end
      end

      class LanguageGateway < ::Porting::Parser::LanguageGateway
        def repository_language_names : Array(String)
          TreeSitter::Repository.language_names
        end

        def load_language_from_grammar_path(language : String, grammar_path : String?) : TreeSitter::Language?
          TreeSitterManager::LanguageLoader.load_language_from_grammar_path(language, grammar_path)
        end

        def load_language(language : String) : TreeSitter::Language?
          TreeSitterManager::GrammarLoader.load_language(language)
        end
      end

      alias TreeBuilder = ::Porting::Parser::TreeBuilder
      alias ParseRunner = ::Porting::Parser::ParseRunner

      # Hosted service with the existing external manager and graph defaults.
      class Service < ::Porting::Parser::Service
        def initialize(
          resolver : ::Porting::Parser::LanguageResolver = LanguageResolver.new,
          environment : ::Porting::Parser::Environment = Environment.new,
          grammar_gateway : ::Porting::Parser::GrammarGateway = GrammarGateway.new,
          language_gateway : ::Porting::Parser::LanguageGateway = LanguageGateway.new,
          tree_builder : TreeBuilder = TreeBuilder.new,
        )
          super(resolver, environment, grammar_gateway, language_gateway, tree_builder)
        end
      end
    end
  end
end
