require "./discovery"
require "./language_registry"
require "./graph/extractor"
require "./utils/bounded_work"
require "./index/directory_walk"

module Chiasmus
  module DiscoverCLI
    extend self

    DEFAULT_MAX_CONCURRENT = Utils::BoundedWork::DEFAULT_MAX_CONCURRENT

    @@before_scan_file_read_hook = nil.as((String -> Nil)?)
    @@before_scan_file_read_hook_mutex = Mutex.new
    @@scan_max_concurrent_for_test = nil.as(Int32?)
    @@scan_max_concurrent_for_test_mutex = Mutex.new

    private record Options, language : String, dir : String, force_parser : String?, cache_dir : String?, surface : String, format : String

    def run(
      args : Array(String), output : IO = STDOUT, error : IO = STDERR,
      *,
      pipeline : Discovery::Pipeline = Discovery.default_pipeline,
    ) : Int32
      begin
        options = parse_args(args)
      rescue ex : ArgumentError
        error.puts ex.message
        return 2
      end
      return print_help(output) unless options

      register_grammar_directories(options.dir)

      files = scan_files(options.language, options.dir)
      if files.empty? && options.surface == "all"
        return abort_no_files(options.language, options.dir, error)
      end

      result = discover(options, files, pipeline)
      output_result(result, options, output)
      options.surface == "tests" ? test_exit_status(result.test_reports, error) : 0
    end

    def scan_files_for_test(language : String, dir : String) : Array(Tuple(String, String))
      scan_files(language, dir)
    end

    private def parse_args(args : Array(String)) : Options?
      language = "typescript"
      dir = "."
      force_parser = nil
      cache_dir = ENV["CHIASMUS_CACHE_DIR"]?
      surface = "all"
      format = "tsv"

      i = 0
      while i < args.size
        case args[i]
        when "--language"
          language = args[i + 1]?
          i += 1
        when "--dir"
          dir = args[i + 1]? || "."
          i += 1
        when "--parser"
          force_parser = args[i + 1]?
          i += 1
        when "--cache-dir"
          cache_dir = args[i + 1]?
          i += 1
        when "--surface"
          surface = read_choice(args, i, {"all", "tests"})
          i += 1
        when "--format"
          format = read_choice(args, i, {"tsv", "json"})
          i += 1
        when "--help", "-h"
          return
        end
        i += 1
      end
      return unless language

      Options.new(language, dir, force_parser == "auto" ? nil : force_parser, cache_dir, surface, format)
    end

    private def read_choice(args : Array(String), index : Int32, choices : Tuple(String, String)) : String
      value = args[index + 1]?
      return value if value && choices.includes?(value)

      raise ArgumentError.new("#{args[index]} expects #{choices.join(" or ")}")
    end

    private def discover(options : Options, files : Array(Tuple(String, String)), pipeline : Discovery::Pipeline) : Discovery::Result
      language = options.language
      force_parser = options.force_parser
      if (cache_dir = options.cache_dir) && Graph::GraphCache::SHARED_EXTRACTION_LANGUAGES.includes?(language) &&
         (force_parser.nil? || force_parser == "tree-sitter") && Discovery.tree_sitter_available?(language)
        return discover_with_shared_cache(language, options.dir, files, cache_dir, pipeline)
      end

      Discovery.discover_files(language, files, force_parser: force_parser, pipeline: pipeline)
    end

    private def discover_with_shared_cache(
      language : String, dir : String, files : Array(Tuple(String, String)),
      cache_dir : String, pipeline : Discovery::Pipeline,
    ) : Discovery::Result
      items = [] of Discovery::Item
      reports = [] of Porting::Discovery::Report
      files.each do |relative_path, content|
        absolute_path = File.expand_path(File.join(dir, relative_path))
        source = Graph::SourceFile.new(path: absolute_path, content: content)
        # Ruby provider scope is matched against the same scan-relative path
        # that the uncached CLI uses.
        discovery_path = language == "ruby" ? relative_path : nil
        result = Graph::Extractor.extract_with_discovery(source, language, cache_dir: cache_dir, discovery_pipeline: pipeline, discovery_path: discovery_path)
        if result
          result.discovery.items.each do |item|
            id_suffix = item.id.lchop("#{item.file}::")
            id = "#{relative_path}::#{id_suffix}"
            items << Discovery::Item.new(id: id, kind: item.kind, scope: item.scope, name: item.name, file: relative_path, span: item.span)
          end
        end

        if result && !result.discovery.test_reports.empty?
          reports.concat(result.discovery.test_reports.map(&.with_file_path(relative_path)))
        else
          failure = Discovery::Coordinator.failed_result(relative_path, language, "shared_extraction_failed", "Shared extraction could not produce a test discovery report")
          reports.concat(failure.test_reports)
        end
      end
      Discovery::Result.new(items: items, parser_mode: "tree-sitter", test_reports: reports)
    end

    private def register_grammar_directories(scan_dir : String) : Nil
      grammar_directories(scan_dir).each do |path|
        Chiasmus::Discovery.register_grammar_directory(path)
      end
    end

    private def grammar_directories(scan_dir : String) : Array(String)
      LanguageRegistry.grammar_directories(scan_dir)
    end

    private def scan_files(language : String, dir : String) : Array(Tuple(String, String))
      extensions = LanguageRegistry.extensions(language)
      root = Path[dir].expand
      paths = [] of String

      Index::DirectoryWalk.files(dir, max_depth: 50).each do |path|
        paths << path if extensions.any? { |ext| path.ends_with?(ext) }
      end

      Utils::BoundedWork.map_ordered_or_raise(paths, scan_max_concurrent) do |path|
        relative_path = Path[path].expand.relative_to(root).to_posix(mappings: false).to_s
        run_before_scan_file_read_hook(path)
        {relative_path, File.read(path)}
      end
    end

    private def abort_no_files(language : String, dir : String, error : IO) : Int32
      error.puts "No #{language} files found in #{dir}"
      1
    end

    private def output_result(result : Discovery::Result, options : Options, output : IO) : Nil
      items = options.surface == "tests" ? result.items.select { |item| item.kind == "test" } : result.items
      if options.format == "json"
        rows = items.map do |item|
          {id: item.id, kind: item.kind, scope: item.scope, name: item.name, file: item.file, span: item.span}
        end
        {schema_version: 1, surface: options.surface, parser_mode: result.parser_mode, items: rows, test_reports: result.test_reports}.to_json(output)
        output.puts
      else
        output.puts "# source_id\tkind\tstatus\tcrystal_refs\tnotes"
        items.each do |item|
          output.puts "#{item.id}\t#{item.kind}\tported\t-\tparser=#{result.parser_mode}"
        end
      end
    end

    private def test_exit_status(reports : Array(Porting::Discovery::Report), error : IO) : Int32
      if reports.empty?
        error.puts "No file reports for test discovery"
        return 2
      end

      incomplete = reports.reject(&.status.ok?)
      incomplete.each do |report|
        error.puts "Test discovery #{report.status.to_s.downcase} for #{report.file_path} (#{report.language})"
        report.diagnostics.each { |diagnostic| error.puts "  #{diagnostic.message}" }
      end
      incomplete.empty? ? 0 : 2
    end

    private def print_help(output : IO) : Int32
      output.puts <<-HELP
      Tree-sitter Source Discovery CLI

      Usage: chiasmus_discover [options]

      Options:
        --language LANG    Language to discover (default: typescript)
        --dir DIR          Source directory to scan (default: .)
        --parser MODE      Parser mode: auto|tree-sitter|regex (default: auto)
        --cache-dir DIR    Share versioned extraction cache with chiasmus-facts
        --surface SURFACE  Discovery surface: all|tests (default: all)
        --format FORMAT    Output format: tsv|json (default: tsv)
        --help, -h         Show this help

      Output:
        TSV includes the parser mode and is compatible with parity inventory manifests.
        JSON includes per-file test capability, provider findings, and diagnostics.
        The tests surface exits 2 when discovery is incomplete or unsupported.
        Grammar lookup order: CHIASMUS_GRAMMAR_DIR, bundled ./grammars, scan-dir grammars.
      HELP
      0
    end

    protected def run_before_scan_file_read_hook(path : String) : Nil
      hook = @@before_scan_file_read_hook_mutex.synchronize { @@before_scan_file_read_hook }
      hook.try(&.call(path))
    end

    private def scan_max_concurrent : Int32
      override = @@scan_max_concurrent_for_test_mutex.synchronize { @@scan_max_concurrent_for_test }
      Math.max(1, override || DEFAULT_MAX_CONCURRENT)
    end

    def set_before_scan_file_read_hook_for_test(&block : String ->) : Nil
      @@before_scan_file_read_hook_mutex.synchronize do
        @@before_scan_file_read_hook = block
      end
    end

    def clear_before_scan_file_read_hook_for_test : Nil
      @@before_scan_file_read_hook_mutex.synchronize do
        @@before_scan_file_read_hook = nil
      end
    end

    def scan_max_concurrent_for_test=(value : Int32) : Nil
      @@scan_max_concurrent_for_test_mutex.synchronize do
        @@scan_max_concurrent_for_test = value
      end
    end

    def clear_scan_max_concurrent_for_test : Nil
      @@scan_max_concurrent_for_test_mutex.synchronize do
        @@scan_max_concurrent_for_test = nil
      end
    end
  end
end
