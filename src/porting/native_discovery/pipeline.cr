require "tree-sitter-manager/tree_sitter_manager/grammar_loader"
require "./registry"
require "./coordinator"
require "../support/bounded_work"
require "../support/directory_walk"

module Porting
  module NativeDiscovery
    # Discovery pipeline.
    #
    # File reads and per-file extraction are bounded with the shared worker
    # helper so directory scans can overlap without unbounded fan-out.
    # Tree-sitter parsing is CPU-intensive, but current native grammar loading
    # and traversal regress severely across Parallel contexts. Keep this on
    # bounded fibers until that dependency path is safe and efficient there.
    class Pipeline
      @@before_async_result_send_hook = nil.as((-> Nil)?)
      @@before_async_result_send_hook_mutex = Mutex.new
      @@before_scan_file_read_hook = nil.as((String -> Nil)?)
      @@before_scan_file_read_hook_mutex = Mutex.new

      @registry : ExtractorRegistry
      @max_concurrent : Int32

      def initialize(
        extractors : Array(LanguageExtractor),
        @max_concurrent : Int32 = System.cpu_count.to_i32,
        *,
        augmenters : Enumerable(NativeAugmenter) = [] of NativeAugmenter,
        options : Hash(String, String) = {} of String => String,
      )
        @registry = ExtractorRegistry.new(extractors)
        @coordinator = Coordinator.new(augmenters, options)
      end

      # Discover declarations across a directory.
      # Returns Result with all items and parser_mode.
      def discover(source_dir : String) : Result
        files = scan_files(source_dir)
        return Result.new(items: [] of Item, parser_mode: "tree-sitter") if files.empty?

        discover_files(files)
      end

      def discover_async(source_dir : String) : Channel(AsyncDiscoveryResult)
        channel = Channel(AsyncDiscoveryResult).new(1)

        spawn do
          result = discover(source_dir)
          self.class.run_before_async_result_send_hook
          channel.send(AsyncDiscoveryResult.new(value: result))
        rescue ex
          self.class.run_before_async_result_send_hook
          channel.send(AsyncDiscoveryResult.new(error: ex))
        end

        channel
      end

      # Discover declarations from a list of (path, content) tuples.
      def discover_files(files : Array(Tuple(String, String)), *, fallback_language : String = "") : Result
        all_items = [] of Item
        reports = [] of Augmentation::Report
        Support::BoundedWork.map_ordered_or_raise(files, @max_concurrent) do |file|
          process_file(file[0], file[1], fallback_language)
        end.each do |result|
          all_items.concat(result.items)
          reports.concat(result.test_reports)
        end

        Result.new(items: deduplicate(all_items), parser_mode: "tree-sitter", test_reports: reports)
      end

      # Run the registered language extractor and providers against a borrowed root.
      # The caller keeps the owning tree alive until this method returns.
      def extract_result_from_tree(
        language : String, root_node : TreeSitter::Node, source : String, file_path : String,
        *, discovery_path : String = file_path, configured_grammar : String? = nil,
      ) : Result
        @coordinator.extract(root_node, source, file_path, language, @registry.for_language(language), discovery_path: discovery_path, configured_grammar: configured_grammar)
      end

      def extract_from_tree(language : String, root_node : TreeSitter::Node, source : String, file_path : String) : Array(Item)
        extract_result_from_tree(language, root_node, source, file_path).items
      end

      # Cache identity for language extraction and the configured augmentation inputs.
      def provider_signature(language : String, *, configured : Bool = false) : String
        @coordinator.signature(language, @registry.for_language(language), configured: configured)
      end

      def unparsed_test_report(language : String, file_path : String, items : Array(Item), force_parser : String?) : Augmentation::Report
        @coordinator.unparsed_test_report(language, file_path, items, force_parser, @registry.for_language(language))
      end

      def discover_files_async(files : Array(Tuple(String, String)), *, fallback_language : String = "") : Channel(AsyncDiscoveryResult)
        files = files.dup
        channel = Channel(AsyncDiscoveryResult).new(1)

        spawn do
          result = discover_files(files, fallback_language: fallback_language)
          self.class.run_before_async_result_send_hook
          channel.send(AsyncDiscoveryResult.new(value: result))
        rescue ex
          self.class.run_before_async_result_send_hook
          channel.send(AsyncDiscoveryResult.new(error: ex))
        end

        channel
      end

      # Get all supported extensions
      def supported_extensions : Array(String)
        @registry.supported_extensions
      end

      # Get all supported languages
      def languages : Array(String)
        @registry.languages
      end

      private def process_file(file_path : String, content : String, fallback_language : String) : Result
        extractor = @registry.for_file(file_path)
        unless extractor
          report = Augmentation::Report.new(file_path, fallback_language, Augmentation::Status::Unsupported, [] of Augmentation::ProviderResult)
          return Result.new(items: [] of Item, parser_mode: "tree-sitter", test_reports: [report])
        end

        grammar = extractor.grammar_language
        lang = TreeSitterManager::GrammarLoader.load_language(grammar)
        return Coordinator.failed_result(file_path, extractor.language, "grammar_unavailable", "Grammar unavailable: #{grammar}") unless lang

        parser = TreeSitter::Parser.new(language: lang)
        tree = parser.parse(content)
        # Keep the native parser and tree alive across parsing and provider traversal.
        parser.language
        result = @coordinator.extract(tree.root_node, content, file_path, extractor.language, extractor)
        tree.root_node
        parser.language
        result
      rescue error
        Coordinator.failed_result(file_path, extractor.try(&.language) || fallback_language, "native_discovery_failed", error.message || error.class.name)
      end

      private def scan_files(source_dir : String) : Array(Tuple(String, String))
        extensions = @registry.supported_extensions.to_set
        paths = [] of String

        Support::DirectoryWalk.files(source_dir, max_depth: 50).each do |path|
          paths << path if extensions.any? { |ext| path.ends_with?(ext) }
        end

        return [] of Tuple(String, String) if paths.empty?

        Support::BoundedWork.map_ordered_or_raise(paths, @max_concurrent) do |path|
          rel = path.lchop?(source_dir).try(&.lchop?('/')) || path
          self.class.run_before_scan_file_read_hook(path)
          content = File.read(path)
          {rel, content}
        end
      end

      private def deduplicate(items : Array(Item)) : Array(Item)
        seen = Set(String).new
        items.select { |item| seen.add?(item.id) }
      end

      protected def self.run_before_async_result_send_hook : Nil
        @@before_async_result_send_hook_mutex.synchronize do
          @@before_async_result_send_hook.try(&.call)
        end
      end

      protected def self.run_before_scan_file_read_hook(path : String) : Nil
        hook = @@before_scan_file_read_hook_mutex.synchronize { @@before_scan_file_read_hook }
        hook.try(&.call(path))
      end

      def self.set_before_async_result_send_hook_for_test(&block : ->) : Nil
        @@before_async_result_send_hook_mutex.synchronize do
          @@before_async_result_send_hook = block
        end
      end

      def self.clear_before_async_result_send_hook_for_test : Nil
        @@before_async_result_send_hook_mutex.synchronize do
          @@before_async_result_send_hook = nil
        end
      end

      def self.set_before_scan_file_read_hook_for_test(&block : String ->) : Nil
        @@before_scan_file_read_hook_mutex.synchronize do
          @@before_scan_file_read_hook = block
        end
      end

      def self.clear_before_scan_file_read_hook_for_test : Nil
        @@before_scan_file_read_hook_mutex.synchronize do
          @@before_scan_file_read_hook = nil
        end
      end
    end
  end
end
