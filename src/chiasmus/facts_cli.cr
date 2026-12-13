require "option_parser"
require "./discovery"
require "./language_registry"
require "./graph/analyses"
require "./graph/cache"
require "./graph/facts_snapshot"
require "../porting/typed_extraction/projections"
require "./index/directory_walk"

module Chiasmus
  module FactsCLI
    extend self

    def run(args : Array(String), output : IO = STDOUT, error : IO = STDERR) : Int32
      language = "crystal"
      dir = "."
      entry_points = [] of String
      exclude_patterns = [] of String
      insights = false
      profile = ENV["CHIASMUS_FACTS_PROFILE"]? == "1"
      help_requested = false
      cache_dir = ENV["CHIASMUS_FACTS_CACHE_DIR"]? || ENV["CHIASMUS_CACHE_DIR"]?
      repo_key = ENV["CHIASMUS_FACTS_REPO_KEY"]?
      cache_max_bytes = ENV["CHIASMUS_CACHE_MAX_PER_REPO"]?.try(&.to_i32?)
      declarations_out : String? = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: chiasmus-facts --language LANG --dir DIR [options]"
        opts.on("--language LANG", "Language to analyze (default: crystal)") { |v| language = v }
        opts.on("--dir DIR", "Source directory to scan (default: .)") { |v| dir = v }
        opts.on("--entry-point NAME", "Entry point for reachability/dead-code (repeatable)") { |v| entry_points << v }
        opts.on("--exclude GLOB", "Exclude paths/segments matching GLOB (repeatable; e.g. debugger or '**/examples/**')") { |v| exclude_patterns << v }
        opts.on("--insights", "Also emit community/2, cohesion/2, hub/2, bridge/2 facts") { insights = true }
        opts.on("--profile", "Emit timing profile to stderr") { profile = true }
        opts.on("--cache-dir DIR", "Enable persistent per-file extraction cache in DIR") { |v| cache_dir = v }
        opts.on("--repo-key KEY", "Override cache repo key (defaults to current working directory hash)") { |v| repo_key = v }
        opts.on("--cache-max-bytes BYTES", "Maximum bytes to retain in the cache repo") { |v| cache_max_bytes = v.to_i32 }
        opts.on("--declarations-out FILE", "Write typed per-file declarations as JSONL") { |v| declarations_out = v }
        opts.on("--help", "Show this help") { help_requested = true }
        opts.on("-h", "Show this help") { help_requested = true }
      end

      begin
        parser.parse(args)
      rescue ex
        error.puts ex.message
        error.puts parser
        return 1
      end

      if help_requested
        output.puts parser
        return 0
      end

      if declarations_out && !Graph::FileExtraction::TYPED_LANGUAGES.includes?(language)
        error.puts "typed declaration export currently supports java, crystal, go, and rust"
        return 1
      end

      register_grammar_directories(dir)

      started_at = Time.instant
      files = scan_files(language, dir, exclude_patterns)
      if files.empty?
        error.puts "No #{language} files found in #{dir}"
        return 1
      end

      request = Graph::AnalysisRequest.new(
        analysis: Graph::AnalysisType::Facts,
        entry_points: entry_points.empty? ? nil : entry_points,
        include_insights: insights,
      )

      read_started_at = Time.instant
      source_files = Graph::FileIO.read_source_files_or_raise(files)
      read_files_ms = elapsed_ms(read_started_at)

      if destination = declarations_out
        expanded_destination = File.expand_path(destination)
        if source_files.any? { |file| File.expand_path(file.path) == expanded_destination }
          error.puts "--declarations-out must not overwrite a source file"
          return 1
        end
      end

      extract_started_at = Time.instant
      typed_results = declarations_out ? [] of Graph::FileExtraction::Result : nil
      graph = Graph::Extractor.extract_graph(
        source_files,
        cache_dir: cache_dir,
        repo_key: repo_key,
        max_bytes: cache_max_bytes,
        typed_results: typed_results
      )
      extract_graph_ms = elapsed_ms(extract_started_at)

      if destination = declarations_out
        File.open(destination, "w") do |sidecar|
          typed_results.try &.each(&.write_jsonl(sidecar))
        end
      end

      snapshot_metadata = nil.as(Graph::FactsSnapshot::Metadata?)
      if effective_cache_dir = cache_dir
        effective_repo_key = (repo_key || Graph::GraphCache.default_repo_key).to_s
        snapshot_name = Graph::FactsSnapshot.snapshot_name(language, dir, entry_points, insights, exclude_patterns, source_files)
        Graph::GraphCache.save_snapshot_async(snapshot_name, graph, effective_cache_dir, repo_key: effective_repo_key)
        snapshot_metadata = Graph::FactsSnapshot::Metadata.new(
          cache_dir: effective_cache_dir,
          repo_key: effective_repo_key,
          snapshot: snapshot_name,
        )
      end

      facts_started_at = Time.instant
      analysis_result = Graph::Analyses.run_analysis_from_graph(graph, request)
      facts_render_ms = elapsed_ms(facts_started_at)

      flush_started_at = Time.instant
      Graph::GraphCache.flush_async_writes if cache_dir
      flush_cache_ms = elapsed_ms(flush_started_at)
      total_ms = elapsed_ms(started_at)

      output.puts "% chiasmus-facts language=#{language} dir=#{dir} files=#{files.size}"
      output.puts Graph::FactsSnapshot.metadata_line(snapshot_metadata) if snapshot_metadata
      output.puts analysis_result.result.as(String)
      if profile
        error.puts profile_line(
          language: language,
          dir: dir,
          files: files.size,
          read_files_ms: read_files_ms,
          extract_graph_ms: extract_graph_ms,
          facts_render_ms: facts_render_ms,
          flush_cache_ms: flush_cache_ms,
          total_ms: total_ms
        )
      end
      0
    rescue ex
      error.puts ex.message || ex.class.name
      1
    end

    private def register_grammar_directories(scan_dir : String) : Nil
      grammar_directories(scan_dir).each do |path|
        Discovery.register_grammar_directory(path)
      end
    end

    private def grammar_directories(scan_dir : String) : Array(String)
      LanguageRegistry.grammar_directories(scan_dir, include_current_directory_vendor: true)
    end

    private def scan_files(language : String, dir : String, exclude_patterns : Array(String) = [] of String) : Array(String)
      extensions = LanguageRegistry.extensions(language)
      files = [] of String
      base = dir.sub(/^\.\//, "").sub(/\/$/, "")

      Index::DirectoryWalk.files(dir, max_depth: 50).each do |path|
        next if path.split('/').any?(&.starts_with?("._"))
        next unless extensions.any? { |ext| path.ends_with?(ext) }

        relative = path.sub(/^\.\//, "")
        relative = relative[base.size..].lstrip('/') if !base.empty? && relative.starts_with?(base)
        next if excluded_path?(relative, exclude_patterns)

        files << path
      end
      files
    end

    private def excluded_path?(relative : String, patterns : Array(String)) : Bool
      return false if patterns.empty?

      segments = relative.split('/')
      patterns.any? do |pattern|
        next false if pattern.empty?
        if pattern.includes?('*') || pattern.includes?('?')
          File.match?(pattern, relative)
        else
          segments.includes?(pattern) || relative == pattern || relative.starts_with?("#{pattern}/")
        end
      end
    end

    private def elapsed_ms(started_at : Time::Instant) : Float64
      (Time.instant - started_at).total_milliseconds
    end

    private def profile_line(
      *,
      language : String,
      dir : String,
      files : Int32,
      read_files_ms : Float64,
      extract_graph_ms : Float64,
      facts_render_ms : Float64,
      flush_cache_ms : Float64,
      total_ms : Float64,
    ) : String
      "[chiasmus-facts profile] language=#{language} dir=#{dir} files=#{files} read_files_ms=%.2f extract_graph_ms=%.2f facts_render_ms=%.2f flush_cache_ms=%.2f total_ms=%.2f" % {
        read_files_ms,
        extract_graph_ms,
        facts_render_ms,
        flush_cache_ms,
        total_ms,
      }
    end
  end
end
