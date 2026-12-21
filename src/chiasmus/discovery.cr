require "../porting/native_discovery"
require "./graph/span"

module Chiasmus
  # Compatibility entry point for native discovery.
  module Discovery
    VERSION = Chiasmus::VERSION

    alias Item = ::Porting::NativeDiscovery::Item
    alias Result = ::Porting::NativeDiscovery::Result
    alias AsyncDiscoveryResult = ::Porting::NativeDiscovery::AsyncDiscoveryResult
    alias Pipeline = ::Porting::NativeDiscovery::Pipeline
    alias Coordinator = ::Porting::NativeDiscovery::Coordinator
    alias ExtractorRegistry = ::Porting::NativeDiscovery::ExtractorRegistry
    alias LanguageExtractor = ::Porting::NativeDiscovery::LanguageExtractor
    alias QueryExtractor = ::Porting::NativeDiscovery::QueryExtractor
    alias PredicateEvaluator = ::Porting::NativeDiscovery::PredicateEvaluator
    alias Providers = ::Porting::NativeDiscovery::Providers
    alias BashExtractor = ::Porting::NativeDiscovery::BashExtractor
    alias CExtractor = ::Porting::NativeDiscovery::CExtractor
    alias CppExtractor = ::Porting::NativeDiscovery::CppExtractor
    alias CrystalExtractor = ::Porting::NativeDiscovery::CrystalExtractor
    alias CSharpExtractor = ::Porting::NativeDiscovery::CSharpExtractor
    alias DartExtractor = ::Porting::NativeDiscovery::DartExtractor
    alias GoExtractor = ::Porting::NativeDiscovery::GoExtractor
    alias JavaExtractor = ::Porting::NativeDiscovery::JavaExtractor
    alias JavaScriptExtractor = ::Porting::NativeDiscovery::JavaScriptExtractor
    alias TSXExtractor = ::Porting::NativeDiscovery::TSXExtractor
    alias KotlinExtractor = ::Porting::NativeDiscovery::KotlinExtractor
    alias PerlExtractor = ::Porting::NativeDiscovery::PerlExtractor
    alias PhpExtractor = ::Porting::NativeDiscovery::PhpExtractor
    alias ProtobufExtractor = ::Porting::NativeDiscovery::ProtobufExtractor
    alias PythonExtractor = ::Porting::NativeDiscovery::PythonExtractor
    alias RubyExtractor = ::Porting::NativeDiscovery::RubyExtractor
    alias RustExtractor = ::Porting::NativeDiscovery::RustExtractor
    alias ScalaExtractor = ::Porting::NativeDiscovery::ScalaExtractor
    alias SmlExtractor = ::Porting::NativeDiscovery::SmlExtractor
    alias TypeScriptExtractor = ::Porting::NativeDiscovery::TypeScriptExtractor
    alias TestExtractor = ::Porting::NativeDiscovery::TestExtractor

    extend self

    def default_pipeline : Pipeline
      ::Porting::NativeDiscovery.default_pipeline
    end

    def register_grammar_directory(path : String) : Nil
      ::Porting::NativeDiscovery.register_grammar_directory(path)
    end

    def tree_sitter_available?(language : String) : Bool
      ::Porting::NativeDiscovery.tree_sitter_available?(language)
    end

    def find_grammar_library(language : String) : String?
      ::Porting::NativeDiscovery.find_grammar_library(language)
    end

    def load_language(language : String) : TreeSitter::Language?
      ::Porting::NativeDiscovery.load_language(language)
    end

    def discover_file(
      language : String,
      source : String,
      file_path : String,
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Result
      ::Porting::NativeDiscovery.discover_file(language, source, file_path, force_parser, pipeline: pipeline)
    end

    def discover_tree(
      language : String, tree : TreeSitter::Tree, source : String, file_path : String,
      *,
      pipeline : Pipeline = default_pipeline,
      discovery_path : String = file_path,
    ) : Result
      ::Porting::NativeDiscovery.discover_tree(language, tree, source, file_path, pipeline: pipeline, discovery_path: discovery_path)
    end

    def discover_file_async(
      language : String,
      source : String,
      file_path : String,
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      ::Porting::NativeDiscovery.discover_file_async(language, source, file_path, force_parser, pipeline: pipeline)
    end

    def discover_files(
      language : String,
      files : Array(Tuple(String, String)), # [(path, content), ...]
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Result
      ::Porting::NativeDiscovery.discover_files(language, files, force_parser, pipeline: pipeline)
    end

    def discover_files_async(
      language : String,
      files : Array(Tuple(String, String)),
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      ::Porting::NativeDiscovery.discover_files_async(language, files, force_parser, pipeline: pipeline)
    end

    def discover_tests(
      language : String,
      source : String,
      file_path : String,
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      ::Porting::NativeDiscovery.discover_tests(language, source, file_path, force_parser, pipeline: pipeline)
    end

    def discover_tests(
      language : String,
      files : Array(Tuple(String, String)),
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      ::Porting::NativeDiscovery.discover_tests(language, files, force_parser, pipeline: pipeline)
    end
  end
end
