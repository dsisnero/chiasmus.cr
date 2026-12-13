require "digest/sha256"
require "../parser"
require "../native_discovery"
require "../extraction_cache"
require "../support/bounded_work"
require "./projections"

module Porting::TypedExtraction
  # Source supplied by a consumer. Absent content is read from the captured path.
  record Input,
    path : String,
    content : String? = nil,
    logical_path : String? = nil,
    discovery_path : String? = nil

  # Explicit persistent cache settings. The caller owns the cache lifetime.
  record CacheBinding, cache : ExtractionCache, directory : String, repo_key : String, max_bytes : Int32 = ExtractionCache::DEFAULT_MAX_BYTES do
    def initialize(@cache : ExtractionCache, directory : String, @repo_key : String, @max_bytes : Int32 = ExtractionCache::DEFAULT_MAX_BYTES)
      @directory = File.expand_path(directory)
    end
  end

  # One input's declaration and discovery projections, even when extraction fails.
  record FileResult,
    path : String,
    language : String?,
    status : Discovery::Status,
    typed : Result,
    discovery : NativeDiscovery::Result? = nil,
    diagnostics : Array(Discovery::Diagnostic) = [] of Discovery::Diagnostic,
    cache_hit : Bool = false

  private struct CachePayload
    include JSON::Serializable

    getter status : Discovery::Status
    getter typed : Result
    getter items : Array(NativeDiscovery::Item)
    getter parser_mode : String
    getter test_reports : Array(Discovery::Report)

    def initialize(@status : Discovery::Status, @typed : Result, discovery : NativeDiscovery::Result)
      @items = discovery.items
      @parser_mode = discovery.parser_mode
      @test_reports = discovery.test_reports
    end

    def restore(language : String, from : String, to : String) : FileResult
      unless valid_for?(language, from)
        raise ArgumentError.new("Cached typed extraction does not match its recorded file and language")
      end

      prefix = "#{from}::"
      items = @items.map do |item|
        file = item.file == from ? to : item.file
        id = item.id.starts_with?(prefix) ? "#{to}::#{item.id.byte_slice(prefix.bytesize)}" : item.id
        NativeDiscovery::Item.new(id: id, kind: item.kind, scope: item.scope, name: item.name, file: file, span: item.span)
      end
      reports = @test_reports.map do |report|
        report.file_path == from ? report.with_file_path(to) : report
      end
      discovery = NativeDiscovery::Result.new(items, @parser_mode, reports)
      FileResult.new(to, language, Discovery::Status::Ok, @typed.relocate(from, to), discovery, cache_hit: true)
    end

    private def valid_for?(language : String, origin : String) : Bool
      return false unless status.ok? && parser_mode == "tree-sitter" && test_reports.size == 1
      valid_report?(test_reports.first, language, origin) &&
        typed.declarations.all? { |declaration| declaration.language == language && declaration.file == origin } &&
        items.all? { |item| item.file == origin && item.id.starts_with?("#{origin}::") }
    end

    private def valid_report?(report : Discovery::Report, language : String, origin : String) : Bool
      return false unless report.file_path == origin && report.language == language
      return false unless report.status.ok? || (report.status.unsupported? && report.providers.empty?)

      report.providers.all?(&.status.ok?)
    end
  end

  # Runs the configured parser and both projections in one borrowed-tree lifetime.
  class Service
    # Covers parser integration, typed identities, discovery, and payload semantics.
    private CACHE_VERSION = "typed-extraction-1"
    private CACHE_STRIPES = 32

    private record Binding, language : String, grammar : String, grammar_path : String, logical_path : String?, discovery_path : String

    private class GrammarChanged < Exception
    end

    @@grammar_mutex = Mutex.new
    @@admitted_grammars = {} of String => String

    @cache_locks = Array(Mutex).new(CACHE_STRIPES) { Mutex.new }

    def initialize(
      registrations : Enumerable(Parser::LanguageRegistration), grammar_directories : Hash(String, String),
      *,
      @pipeline : NativeDiscovery::Pipeline = NativeDiscovery.default_pipeline,
      @cache : CacheBinding? = nil,
      @max_concurrent : Int32 = Support::BoundedWork::DEFAULT_MAX_CONCURRENT,
      @timeout_ms : Int32 = 30_000,
    )
      @resolver = Parser::LanguageResolver.new(registrations)
      @grammar_gateway = Parser::PrebuiltGrammarGateway.new(grammar_directories)
      @parser = Parser::Service.new(@resolver, grammar_gateway: @grammar_gateway)
    end

    # Extracts one file. The buffered result channel may be abandoned.
    def extract_async(input : Input) : Channel(FileResult)
      admitted = capture(input, Dir.current)
      dispatch { extract_input(admitted) }
    end

    # Extracts files in parallel fibers and returns results in input order.
    def extract_files_async(inputs : Array(Input)) : Channel(Array(FileResult))
      working_dir = Dir.current
      admitted = inputs.map { |input| capture(input, working_dir) }
      dispatch do
        Support::BoundedWork.map_ordered_or_raise(admitted, @max_concurrent) do |input|
          extract_input(input)
        end
      rescue error
        admitted.map do |input|
          failure(input.path, @resolver.language_for_file(input.path), "batch_failed", error.message || error.class.name)
        end
      end
    end

    private def capture(input : Input, working_dir : String) : Input
      Input.new(File.expand_path(input.path, working_dir), input.content, input.logical_path, input.discovery_path)
    end

    private def dispatch(&work : -> T) : Channel(T) forall T
      channel = Channel(T).new(1)
      spawn do
        channel.send(work.call)
      rescue Channel::ClosedError
        # A caller may close a result channel that it no longer needs.
      ensure
        channel.close
      end
      channel
    end

    private def extract_input(input : Input) : FileResult
      language = @resolver.language_for_file(input.path)
      if language.nil? || !TYPED_LANGUAGES.includes?(language)
        return failure(input.path, language, "unsupported_language", "No typed extraction adapter for #{input.path}", Discovery::Status::Unsupported)
      end

      binding = bind(input, language)
      if binding.nil?
        grammar = @resolver.grammar_language_for_file(input.path)
        return failure(input.path, language, "grammar_unavailable", "Prebuilt grammar unavailable: #{grammar || language}")
      end

      content = input.content || File.read(input.path)
      extract_bound(input.path, content, binding)
    rescue error : GrammarChanged
      failure(input.path, language, "grammar_changed", error.message || error.class.name)
    rescue error : File::Error | IO::Error
      failure(input.path, language, "input_read_failed", error.message || error.class.name)
    rescue error
      failure(input.path, language, "extraction_failed", error.message || error.class.name)
    end

    private def bind(input : Input, language : String) : Binding?
      return unless grammar = @resolver.grammar_language_for_file(input.path)
      return unless grammar_path = @grammar_gateway.get_grammar_path(grammar)

      logical_path = input.logical_path || RepositoryIdentity.context_for(input.path).try do |context|
        RepositoryIdentity.relative_path(context.repo_root, input.path)
      end
      Binding.new(language, grammar, grammar_path, logical_path, input.discovery_path || logical_path || input.path)
    end

    private def extract_bound(path : String, content : String, binding : Binding) : FileResult
      if cache = @cache
        return @cache_locks[path.hash % CACHE_STRIPES].synchronize do
          extract_cached(path, content, binding, cache)
        end
      end

      extract_fresh(path, content, binding, admit_grammar(binding.grammar_path))
    end

    private def extract_cached(path : String, content : String, binding : Binding, cache : CacheBinding) : FileResult
      grammar = admit_grammar(binding.grammar_path)
      fingerprint = cache_fingerprint(path, binding, grammar)
      diagnostics = [] of Discovery::Diagnostic
      cache_language = "typed:#{binding.language}"
      if payload = fetch_payload(path, content, cache_language, fingerprint, cache, diagnostics)
        verify_grammar(binding.grammar_path, grammar)
        return payload
      end

      result = extract_fresh(path, content, binding, grammar)
      if result.status.ok? && (discovery = result.discovery)
        save_payload(path, content, cache_language, fingerprint, CachePayload.new(result.status, result.typed, discovery).to_json, cache, diagnostics)
      end
      result.copy_with(diagnostics: result.diagnostics + diagnostics)
    end

    private def fetch_payload(path : String, content : String, cache_language : String, fingerprint : String, cache : CacheBinding, diagnostics : Array(Discovery::Diagnostic)) : FileResult?
      payload = cache.cache.fetch_async(path, content, cache_language, fingerprint, cache.directory, cache.repo_key).receive.value!
      if payload
        language = cache_language.lchop("typed:")
        return CachePayload.from_json(payload[:payload]).restore(language, payload[:origin_path], path)
      end
      nil
    rescue error
      diagnostics << Discovery::Diagnostic.new("cache_read_failed", error.message || error.class.name)
      nil
    end

    private def save_payload(path : String, content : String, cache_language : String, fingerprint : String, payload : String, cache : CacheBinding, diagnostics : Array(Discovery::Diagnostic)) : Nil
      cache.cache.save_async(path, content, cache_language, fingerprint, payload, cache.directory, cache.repo_key, cache.max_bytes).receive.value!
    rescue error
      diagnostics << Discovery::Diagnostic.new("cache_write_failed", error.message || error.class.name)
    end

    private def cache_fingerprint(path : String, binding : Binding, grammar : NamedTuple(path: String, digest: String)) : String
      {
        version:        CACHE_VERSION,
        extension:      File.extname(path).downcase,
        language:       binding.language,
        grammar:        binding.grammar,
        grammar_sha256: grammar[:digest],
        logical_path:   binding.logical_path,
        discovery_path: binding.discovery_path,
        discovery:      @pipeline.provider_signature(binding.language, configured: true),
      }.to_json
    end

    private def extract_fresh(path : String, content : String, binding : Binding, grammar : NamedTuple(path: String, digest: String)) : FileResult
      parsed = @parser.parse_async(content, path, @timeout_ms).receive
      unless (tree = parsed.value.try(&.tree)) && parsed.success?
        diagnostic = Discovery::Diagnostic.new("parse_failed", parsed.error || "Parser did not supply a tree", metadata: parsed.details)
        return FileResult.new(path, binding.language, Discovery::Status::Failed, empty_declarations, diagnostics: [diagnostic])
      end

      result = project_tree(path, content, binding, tree)
      verify_grammar(binding.grammar_path, grammar)
      result
    end

    private def project_tree(path : String, content : String, binding : Binding, tree : TreeSitter::Tree) : FileResult
      root = tree.root_node
      diagnostics = [] of Discovery::Diagnostic
      if root.has_error?
        diagnostics << Discovery::Diagnostic.new("syntax_error", "Parser recovered from one or more syntax errors", Span.from_node(root))
      end
      typed = TypedExtraction.extract(binding.language, tree, content, path, binding.logical_path)
      discovery = @pipeline.extract_result_from_tree(binding.language, root, content, path, discovery_path: binding.discovery_path, configured_grammar: binding.grammar)
      incomplete = !diagnostics.empty? || discovery.test_reports.any? do |report|
        !(report.status.ok? || (report.status.unsupported? && report.providers.empty?))
      end
      tree.root_node
      FileResult.new(path, binding.language, incomplete ? Discovery::Status::Partial : Discovery::Status::Ok, typed, discovery, diagnostics)
    end

    private def grammar_identity(path : String) : NamedTuple(path: String, digest: String)
      real_path = File.realpath(path)
      digest = File.open(real_path) { |io| Digest::SHA256.new.update(io).hexfinal }
      {path: real_path, digest: digest}
    end

    private def admit_grammar(path : String) : NamedTuple(path: String, digest: String)
      identity = grammar_identity(path)
      @@grammar_mutex.synchronize do
        [path, identity[:path]].each do |name|
          if (previous = @@admitted_grammars[name]?) && previous != identity[:digest]
            raise GrammarChanged.new("Previously admitted grammar changed at #{name}. Use a distinct library path.")
          end
        end
        @@admitted_grammars[path] = @@admitted_grammars[identity[:path]] = identity[:digest]
      end
      identity
    end

    private def verify_grammar(path : String, expected : NamedTuple(path: String, digest: String)) : Nil
      unless grammar_identity(path) == expected
        raise GrammarChanged.new("Grammar changed during extraction at #{path}. Use a distinct library path.")
      end
    rescue error : File::Error
      raise GrammarChanged.new("Grammar became unavailable during extraction at #{path}: #{error.message}")
    end

    private def failure(path : String, language : String?, code : String, message : String, status : Discovery::Status = Discovery::Status::Failed) : FileResult
      FileResult.new(path, language, status, empty_declarations, diagnostics: [Discovery::Diagnostic.new(code, message)])
    end

    private def empty_declarations : Result
      Result.new([] of Declaration)
    end
  end
end
