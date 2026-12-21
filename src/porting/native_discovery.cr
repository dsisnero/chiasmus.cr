require "tree_sitter"
require "tree-sitter-manager/tree_sitter_manager/language_registry"
require "tree-sitter-manager/tree_sitter_manager/grammar_loader"
require "./native_discovery/span"
require "./native_discovery/predicate_evaluator"
require "./native_discovery/extractor"
require "./native_discovery/registry"
require "./native_discovery/pipeline"
require "./native_discovery/extractors/*"
require "./native_discovery/providers/rspec"

# Optional native discovery backend for source declarations and static tests.
#
# Uses tree-sitter queries to extract declarations (classes, interfaces,
# types, functions, methods, constants, tests) with stable IDs matching
# the parity inventory format: `{relative_path}::{kind}::{name}`.
#
# Supports a regex fallback mode when tree-sitter grammars are unavailable,
# and clearly reports which parser mode was used.
module Porting
  module NativeDiscovery
    # Represents a discovered symbol.
    record Item,
      id : String,          # e.g. "src/app.ts::class::MyService"
      kind : String,        # class, interface, type, function, method, const, test
      scope : String,       # source or test
      name : String,        # Simple name (may be qualified for methods)
      file : String,        # Relative file path
      span : Span? = nil do # Source location (byte offsets + line/col)
      include JSON::Serializable
    end

    # Result of a discovery operation.
    record Result,
      items : Array(Item),
      parser_mode : String, # "tree-sitter" or "regex"
      test_reports : Array(Augmentation::Report) = [] of Augmentation::Report do
      def relocate(from : String, to : String) : self
        return self if from == to

        prefix = "#{from}::"
        items = @items.map do |item|
          file = item.file == from ? to : item.file
          id = item.id.starts_with?(prefix) ? "#{to}::#{item.id.byte_slice(prefix.bytesize)}" : item.id
          Item.new(id: id, kind: item.kind, scope: item.scope, name: item.name, file: file, span: item.span)
        end
        reports = @test_reports.map do |report|
          report.file_path == from ? report.with_file_path(to) : report
        end
        Result.new(items, @parser_mode, reports)
      end
    end

    record AsyncDiscoveryResult,
      value : Result? = nil,
      error : Exception? = nil

    extend self

    # Lazy-initialized Pipeline backed by ExtractorRegistry.
    # All `discover_file`/`discover_files` calls use this shared pipeline
    # to delegate to language-specific extractors.
    @@pipeline : Pipeline?
    @@pipeline_mutex = Mutex.new

    def default_pipeline : Pipeline
      @@pipeline_mutex.synchronize do
        @@pipeline ||= begin
          extractors = [
            BashExtractor.new, CExtractor.new, CppExtractor.new,
            CSharpExtractor.new, CrystalExtractor.new, DartExtractor.new,
            GoExtractor.new, JavaExtractor.new, JavaScriptExtractor.new,
            KotlinExtractor.new, PerlExtractor.new, PhpExtractor.new,
            ProtobufExtractor.new, PythonExtractor.new, RubyExtractor.new,
            RustExtractor.new, ScalaExtractor.new, SmlExtractor.new,
            TypeScriptExtractor.new, TSXExtractor.new,
          ] of LanguageExtractor
          Pipeline.new(extractors, augmenters: [Providers::RSpec.new])
        end
      end
    end

    # Delegated to GrammarLoader
    def register_grammar_directory(path : String) : Nil
      TreeSitterManager::GrammarLoader.register_grammar_directory(path)
    end

    def tree_sitter_available?(language : String) : Bool
      TreeSitterManager::GrammarLoader.tree_sitter_available?(language)
    end

    def find_grammar_library(language : String) : String?
      TreeSitterManager::GrammarLoader.find_grammar_library(language)
    end

    def load_language(language : String) : TreeSitter::Language?
      TreeSitterManager::GrammarLoader.load_language(language)
    end

    # Discover declarations and test findings in a single file.
    def discover_file(
      language : String,
      source : String,
      file_path : String,
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Result
      discover_files(language, [{file_path, source}], force_parser, pipeline: pipeline)
    end

    # Discover declarations from a tree already parsed by a coordinating caller.
    def discover_tree(
      language : String, tree : TreeSitter::Tree, source : String, file_path : String,
      *,
      pipeline : Pipeline = default_pipeline,
      discovery_path : String = file_path,
    ) : Result
      result = pipeline.extract_result_from_tree(language, tree.root_node, source, file_path, discovery_path: discovery_path)
      tree.root_node
      result
    end

    def discover_file_async(
      language : String,
      source : String,
      file_path : String,
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      discover_files_async(language, [{file_path, source}], force_parser, pipeline: pipeline)
    end

    # Discover declarations across multiple files.
    def discover_files(
      language : String,
      files : Array(Tuple(String, String)), # [(path, content), ...]
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Result
      parser_mode = effective_parser_mode(language, force_parser)
      return discover_with_regex_files(language, files, force_parser, pipeline) if parser_mode == "regex"

      pipeline.discover_files(files, fallback_language: language)
    end

    def discover_files_async(
      language : String,
      files : Array(Tuple(String, String)),
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      parser_mode = effective_parser_mode(language, force_parser)
      if parser_mode == "regex"
        return discover_with_regex_files_async(language, files, force_parser, pipeline)
      end

      pipeline.discover_files_async(files, fallback_language: language)
    end

    # Discover only tests and report each file's test capability and findings.
    def discover_tests(
      language : String,
      source : String,
      file_path : String,
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      discover_tests(language, [{file_path, source}], force_parser, pipeline: pipeline)
    end

    # Discover tests for a batch of (path, content) pairs through bounded file work.
    def discover_tests(
      language : String,
      files : Array(Tuple(String, String)),
      force_parser : String? = nil,
      *,
      pipeline : Pipeline = default_pipeline,
    ) : Channel(AsyncDiscoveryResult)
      pending = discover_files_async(language, files, force_parser, pipeline: pipeline)
      channel = Channel(AsyncDiscoveryResult).new(1)

      spawn do
        envelope = pending.receive
        if result = envelope.value
          tests = result.items.select { |item| item.kind == "test" }
          envelope = AsyncDiscoveryResult.new(value: Result.new(items: tests, parser_mode: result.parser_mode, test_reports: result.test_reports))
        end
        channel.send(envelope)
      end

      channel
    end

    # -- Private implementation --

    private def effective_parser_mode(language : String, force_parser : String?) : String
      if force_parser
        case force_parser
        when "tree-sitter"
          return tree_sitter_available?(language) ? "tree-sitter" : "regex"
        when "regex"
          return "regex"
        else
          raise ArgumentError.new("Invalid parser mode: #{force_parser}")
        end
      end

      # Auto-detect
      tree_sitter_available?(language) ? "tree-sitter" : "regex"
    end

    private def deduplicate(items : Array(Item)) : Array(Item)
      seen = Set(String).new
      items.select { |item| seen.add?(item.id) }
    end

    private def discover_with_regex_files(language : String, files : Array(Tuple(String, String)), force_parser : String?, pipeline : Pipeline) : Result
      items = [] of Item
      reports = [] of Augmentation::Report
      files.each do |path, content|
        file_items = discover_with_regex(language, content, path)
        items.concat(file_items)
        reports << pipeline.unparsed_test_report(language, path, file_items, force_parser)
      end
      Result.new(items: deduplicate(items), parser_mode: "regex", test_reports: reports)
    end

    private def discover_with_regex_files_async(
      language : String, files : Array(Tuple(String, String)), force_parser : String?, pipeline : Pipeline,
    ) : Channel(AsyncDiscoveryResult)
      files = files.dup
      channel = Channel(AsyncDiscoveryResult).new(1)

      spawn do
        result = discover_with_regex_files(language, files, force_parser, pipeline)
        channel.send(AsyncDiscoveryResult.new(value: result))
      rescue ex
        channel.send(AsyncDiscoveryResult.new(error: ex))
      end

      channel
    end

    private def discover_with_regex(language : String, source : String, file_path : String) : Array(Item)
      case language
      when "typescript", "javascript", "tsx"
        extract_typescript_regex(source, file_path)
      else
        [] of Item
      end
    end

    private def extract_typescript_regex(content : String, file : String) : Array(Item)
      items = [] of Item

      content.each_line do |line|
        stripped = line.strip

        # Strip export keyword
        stripped = stripped.gsub(/^export\s+/, "")

        # Class declarations
        if stripped =~ /^(abstract\s+)?class\s+([A-Z][A-Za-z0-9_$]*)/
          m = $2
          items << Item.new(id: "#{file}::class::#{m}", kind: "class", scope: "source", name: m, file: file)
        end

        # Interface declarations
        if stripped =~ /^interface\s+([A-Z][A-Za-z0-9_$]*)/
          m = $1
          items << Item.new(id: "#{file}::interface::#{m}", kind: "interface", scope: "source", name: m, file: file)
        end

        # Type alias declarations
        if stripped =~ /^type\s+([A-Z][A-Za-z0-9_$]*)\s*=/
          m = $1
          items << Item.new(id: "#{file}::type::#{m}", kind: "type", scope: "source", name: m, file: file)
        end

        # Function declarations
        if stripped =~ /^(async\s+)?function\s+([a-z_][A-Za-z0-9_$]*)/
          m = $2
          items << Item.new(id: "#{file}::function::#{m}", kind: "function", scope: "source", name: m, file: file)
        end

        # Arrow functions (const/let/var name = (...) => ...)
        if stripped =~ /^(const|let|var)\s+([a-z_][A-Za-z0-9_$]*)\s*=\s*(async\s+)?\(/
          m = $2
          items << Item.new(id: "#{file}::function::#{m}", kind: "function", scope: "source", name: m, file: file)
        end

        # Uppercase constants
        if stripped =~ /^(const|let|var)\s+([A-Z][A-Z0-9_$]*)\s*=/
          m = $2
          items << Item.new(id: "#{file}::const::#{m}", kind: "const", scope: "source", name: m, file: file)
        end

        # Test declarations
        if stripped =~ /^(describe|it|test)\s*\(\s*["'](.+?)["']/
          m = $2
          items << Item.new(id: "#{file}::test::#{m}", kind: "test", scope: "test", name: m, file: file)
        end
      end

      items
    end
  end
end
