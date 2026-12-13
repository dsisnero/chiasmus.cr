require "./configuration"
require "../native_discovery"
require "../parser"

{% if flag?(:porting_sqlite) %}
  require "../typed_extraction"
{% end %}

module Porting::CLI::Native
  extend self
  private record ScopedFile, absolute : String, logical : String, grammar : String

  def run(command : String, config : Configuration, request : JSON::Any?) : JSON::Any
    CLI.strict_object(request, "native request", {"version"}) if request
    scope = config.native || CLI.invalid("Configure a native parser and scope")
    {% unless flag?(:porting_sqlite) %}
      if command == "typed" || scope.typed_cache
        raise CommandError.new("capability_unavailable", "Typed extraction and its configured cache require -Dporting_native and -Dporting_sqlite", 3)
      end
    {% end %}
    pipeline = NativeDiscovery.default_pipeline
    unless pipeline.languages.includes?(scope.language)
      raise CommandError.new("unsupported_language", "No native extractor for #{scope.language.inspect}", 3)
    end

    registrations = scope.registrations.map do |registration|
      Parser::LanguageRegistration.new(registration.extension, registration.logical_language, registration.grammar_language)
    end
    resolver = Parser::LanguageResolver.new(registrations)
    unless resolver.supported_languages.includes?(scope.language)
      CLI.invalid("No file extensions registered for #{scope.language.inspect}")
    end
    paths = scoped_files(scope, resolver)
    gateway = Parser::PrebuiltGrammarGateway.new(scope.grammar_directories)
    paths.map(&.grammar).uniq!.each do |grammar|
      unless gateway.get_grammar_path(grammar)
        raise CommandError.new("grammar_unavailable", "Supply a prebuilt #{grammar.inspect} grammar in native.grammar_directories", 3)
      end
    end

    if command == "typed"
      {% if flag?(:porting_sqlite) %}
        return typed(scope, registrations, paths)
      {% end %}
    end

    parser = Parser::Service.new(resolver, grammar_gateway: gateway)
    begin
      results = Support::BoundedWork.map_ordered_or_raise(paths) do |file|
        extract(parser, pipeline, scope, file)
      end
      items = results.flat_map(&.items).uniq!(&.id)
      reports = results.flat_map(&.test_reports)
      data = JSON.parse({parser_mode: "tree-sitter", items: items, test_reports: reports}.to_json)
      if reports.any? { |report| report.status.failed? || report.status.partial? }
        raise CommandError.new("discovery_incomplete", "Native discovery did not finish for every file", details: data)
      end
      data
    ensure
      parser.shutdown
    end
  end

  private def scoped_files(scope : NativeConfig, resolver : Parser::LanguageResolver) : Array(ScopedFile)
    root = File.realpath(scope.root)
    CLI.invalid("Native scope root must be a directory: #{scope.root}") unless Dir.exists?(root)
    prefix = root.ends_with?('/') ? root : "#{root}/"
    collected = Set(String).new
    scope.include_paths.each do |relative|
      path = include_path(root, prefix, relative)
      if Dir.exists?(path)
        scan_directory(path).each { |file| collected << file }
      elsif File.file?(path)
        unless resolver.language_for_file(path) == scope.language
          CLI.invalid("Native include file #{relative.inspect} is not registered for #{scope.language.inspect}")
        end
        collected << path
      else
        CLI.invalid("Expected a regular file or directory in native scope: #{relative.inspect}")
      end
    end

    excludes = scope.exclude_patterns
    paths = collected.to_a.sort!.compact_map do |path|
      next unless resolver.language_for_file(path) == scope.language

      logical = path.lchop(prefix)
      next if excludes.any? { |pattern| pattern == "." || File.match?(pattern, logical) || logical.starts_with?("#{pattern}/") }

      grammar = resolver.grammar_language_for_file(path) || CLI.invalid("Grammar is not registered for #{logical.inspect}")
      ScopedFile.new(path, logical, grammar)
    end
    if paths.empty?
      raise CommandError.new("empty_scope", "Native scope includes no files registered for #{scope.language.inspect}")
    end
    paths
  end

  private def include_path(root : String, prefix : String, relative : String) : String
    path = File.expand_path(relative, root)
    unless File.realpath(path) == path && (path == root || path.starts_with?(prefix))
      CLI.invalid("Native include paths must be contained in the root and must not use symlinks: #{relative.inspect}")
    end
    path
  rescue error : File::Error
    CLI.invalid("Native include path #{relative.inspect} is unavailable: #{error.message}")
  end

  private def scan_directory(path : String) : Array(String)
    Support::DirectoryWalk.files(path, strict: true)
  rescue error
    raise CommandError.new("scope_read_failed", "Could not scan #{path}: #{error.message}")
  end

  private def extract(parser, pipeline, scope, file : ScopedFile) : NativeDiscovery::Result
    source = File.read(file.absolute)
    parsed = parser.parse_async(source, file.absolute, scope.timeout_ms).receive
    unless (tree = parsed.value.try(&.tree)) && parsed.success?
      return NativeDiscovery::Coordinator.failed_result(file.logical, scope.language, "parse_failed", parsed.error || "Parser did not supply a tree")
    end
    root = tree.root_node
    if root.has_error?
      return NativeDiscovery::Coordinator.failed_result(file.logical, scope.language, "syntax_error", "Parser recovered from syntax errors")
    end

    result = pipeline.extract_result_from_tree(scope.language, root, source, file.logical, configured_grammar: file.grammar)
    tree.root_node
    result
  end

  {% if flag?(:porting_sqlite) %}
    private def typed(scope : NativeConfig, registrations : Array(Parser::LanguageRegistration), paths : Array(ScopedFile)) : JSON::Any
      unless TypedExtraction::TYPED_LANGUAGES.includes?(scope.language)
        raise CommandError.new("unsupported_language", "No typed extraction adapter for #{scope.language.inspect}", 3)
      end
      if selection = scope.typed_cache
        cache = ExtractionCache.new
        binding = TypedExtraction::CacheBinding.new(cache, selection.directory, selection.repo_key,
          max_bytes: selection.max_bytes || ExtractionCache::DEFAULT_MAX_BYTES)
      end
      service = TypedExtraction::Service.new(registrations, scope.grammar_directories, timeout_ms: scope.timeout_ms, cache: binding)
      inputs = paths.map { |file| TypedExtraction::Input.new(file.absolute, logical_path: file.logical, discovery_path: file.logical) }
      results = service.extract_files_async(inputs).receive
      rows = results.map_with_index do |result, index|
        file = paths[index]
        typed = result.typed.relocate(file.absolute, file.logical)
        discovery = result.discovery.try(&.relocate(file.absolute, file.logical))
        {
          path: file.logical, language: result.language, status: result.status.to_s.underscore, diagnostics: result.diagnostics,
          cache_hit: result.cache_hit, declarations: typed.declarations, declaration_facts: typed.declaration_facts,
          surfaces: typed.method_surfaces.map { |surface| project_surface(surface) },
          discovery_items: discovery.try(&.items), test_reports: discovery.try(&.test_reports),
        }
      end
      data = JSON.parse({parser_mode: "tree-sitter", files: rows}.to_json)
      unless results.all?(&.status.ok?)
        raise CommandError.new("typed_extraction_incomplete", "Typed extraction did not finish for every file", details: data)
      end
      data
    ensure
      cache.try(&.close_async.receive.value!)
    end

    private def project_surface(surface : PortDom::MethodSurface)
      params = surface.params.map do |param|
        {name: param.name, type: project_type(param.type), default: param.default, variadic: param.variadic, kind: param.kind}
      end
      {
        symbol_id: surface.symbol_id, name: surface.name, params: params, return_type: project_type(surface.return_type),
        raises: surface.raises, static: surface.static, abstract: surface.abstract, visibility: surface.visibility,
      }
    end

    private def project_type(type : PortDom::TypeRef?)
      {name: type.name, nullable: type.nullable, generic_args: type.generic_args} if type
    end
  {% end %}
end
