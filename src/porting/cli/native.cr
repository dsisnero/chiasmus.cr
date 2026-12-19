require "./configuration"
require "./scope_paths"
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
    # Configured Ruby inventories track source occurrences. Legacy discovery APIs
    # retain their historical name projection and runtime completeness status.
    pipeline = if scope.language == "ruby"
                 NativeDiscovery::Pipeline.new(
                   [NativeDiscovery::RubyExtractor.new(source_inventory: true)] of NativeDiscovery::LanguageExtractor,
                   augmenters: [NativeDiscovery::Providers::RSpec.new(source_occurrences: true)],
                 )
               else
                 NativeDiscovery.default_pipeline
               end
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
      if scope.language == "ruby"
        data.as_h["test_inventory"] = JSON::Any.new("source_occurrences")
        data.as_h["runtime_test_coverage_complete"] = JSON::Any.new(false)
      end
      if reports.any? { |report| !source_inventory_complete?(report) }
        raise CommandError.new("discovery_incomplete", "Native discovery did not finish for every file",
          details: incomplete_details(reports))
      end
      data
    ensure
      parser.shutdown
    end
  end

  # Dynamic example registration limits runtime coverage, while every recognized
  # lexical example still has a source row. Unknown diagnostics remain failures.
  def source_inventory_complete?(report : Discovery::Report) : Bool
    return true if report.status.ok? || report.status.unsupported?
    return false unless report.status.partial?
    return false if report.providers.empty?
    report.providers.all? do |provider|
      next true if provider.status.ok? || provider.status.unsupported?
      next false if !provider.status.partial? || provider.diagnostics.empty?
      case {provider.descriptor.id, provider.descriptor.version}
      when {"chiasmus.rspec", "2"}
        provider.diagnostics.all? do |diagnostic|
          diagnostic.code.in?("rspec_dynamic_context", "rspec_dynamic_description", "rspec_dynamic_group",
            "rspec_anonymous_example", "rspec_shared_definition", "rspec_shared_reference", "rspec_dynamic_block")
        end
      when {"chiasmus.native.ruby.source", "1"}
        provider.diagnostics.all?(&.code.==("ruby_eval_symbol_interpolation"))
      else
        false
      end
    end
  end

  # Details for a failed discovery run: only the files that did not finish,
  # with their diagnostics and locations, plus the scan counts. The full
  # declaration payload used to be attached here, which buried the failing
  # files under hundreds of discovered items.
  def incomplete_details(reports : Array(Discovery::Report)) : JSON::Any
    failed = reports.reject { |report| source_inventory_complete?(report) }
    JSON.parse({
      parser_mode: "tree-sitter",
      files:       reports.size,
      failed:      failed.map do |report|
        {
          file:        report.file_path,
          language:    report.language,
          status:      report.status.to_s.downcase,
          diagnostics: report.providers.flat_map(&.diagnostics),
        }
      end,
    }.to_json)
  end

  private def scoped_files(scope : NativeConfig, resolver : Parser::LanguageResolver) : Array(ScopedFile)
    root = Path[File.realpath(scope.root)].normalize
    CLI.invalid("Native scope root must be a directory: #{scope.root}") unless Dir.exists?(root)
    collected = Set(Path).new
    scope.include_paths.each do |relative|
      path = include_path(root, relative)
      if Dir.exists?(path)
        scan_directory(path.to_s).each { |file| collected << Path[file].normalize }
      elsif File.file?(path)
        unless resolver.language_for_file(path.to_s) == scope.language
          CLI.invalid("Native include file #{relative.inspect} is not registered for #{scope.language.inspect}")
        end
        collected << path
      else
        CLI.invalid("Expected a regular file or directory in native scope: #{relative.inspect}")
      end
    end

    excludes = scope.exclude_patterns
    paths = collected.to_a.sort_by!(&.to_s).compact_map do |path|
      next unless resolver.language_for_file(path.to_s) == scope.language

      logical = ScopePaths.logical_relative(root, path) ||
                CLI.invalid("Native discovered file escaped the scope: #{path.inspect}")
      next if excludes.any? { |pattern| pattern == "." || File.match?(pattern, logical) || logical.starts_with?("#{pattern}/") }

      grammar = resolver.grammar_language_for_file(path.to_s) || CLI.invalid("Grammar is not registered for #{logical.inspect}")
      ScopedFile.new(path.to_s, logical, grammar)
    end
    if paths.empty?
      raise CommandError.new("empty_scope", "Native scope includes no files registered for #{scope.language.inspect}")
    end
    paths
  end

  private def include_path(root : Path, relative : String) : Path
    path = Path[File.expand_path(relative, root)].normalize
    resolved = Path[File.realpath(path)].normalize
    unless path == resolved && ScopePaths.logical_relative(root, path)
      CLI.invalid("Native include paths must be contained in the root and must not use symlinks: #{relative.inspect}")
    end
    {% if flag?(:win32) %}
      # Windows realpath follows the final component, so inspect each
      # descendant for a symlink or other reparse point such as a junction.
      entry = path
      until entry == root
        if ScopePaths.reparse_point?(entry.to_s)
          CLI.invalid("Native include paths must not use symlinks or reparse points: #{relative.inspect}")
        end
        entry = entry.parent
      end
    {% end %}
    path
  rescue error : File::Error
    CLI.invalid("Native include path #{relative.inspect} is unavailable: #{error.message}")
  end

  private def scan_directory(path : String) : Array(String)
    {% if flag?(:win32) %}
      skip_reparse_point = ->(entry : String) { entry != path && ScopePaths.reparse_point?(Path[entry].normalize.to_s) }
      Support::DirectoryWalk.files(path, strict: true, prune: skip_reparse_point)
    {% else %}
      Support::DirectoryWalk.files(path, strict: true)
    {% end %}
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
      return NativeDiscovery::Coordinator.failed_result(file.logical, scope.language, "syntax_error",
        "Parser recovered from syntax errors", span: Span.from_error(root))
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
        failed = rows.select { |row| row[:status] != "ok" }.map do |row|
          {
            file:        row[:path],
            language:    row[:language],
            status:      row[:status],
            diagnostics: row[:diagnostics],
          }
        end
        details = JSON.parse({parser_mode: "tree-sitter", files: rows.size, failed: failed}.to_json)
        raise CommandError.new("typed_extraction_incomplete", "Typed extraction did not finish for every file",
          details: details)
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
