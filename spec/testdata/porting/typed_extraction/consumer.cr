require "file_utils"
require "porting/typed_extraction"

{% for namespace in %w[Chiasmus Crig MCP Clip Crolog] %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden Porting typed dependency: #{namespace.id}" %}
  {% end %}
{% end %}

alias Typed = Porting::TypedExtraction
alias Native = Porting::NativeDiscovery
alias Parser = Porting::Parser
alias Discovery = Porting::Discovery

def await_result(channel : Channel(T)) : T forall T
  select
  when result = channel.receive
    result
  when timeout(15.seconds)
    raise "Typed extraction did not deliver"
  end
end

def check(value : Bool, message : String) : Nil
  raise message unless value
end

def grammar_roots(root : String) : Hash(String, String)
  {"crystal" => File.join(root, "crystal"), "go" => File.join(root, "go"),
   "java" => File.join(root, "java"), "rust" => File.join(root, "rust")}
end

# Its configured grammar intentionally differs from the extractor's default.
struct GoTreeQuery < Native::QueryExtractor
  def initialize(@enriched : Bool = false)
  end

  def language : String
    "java"
  end

  def grammar_language : String
    "java"
  end

  def extensions : Array(String)
    [".java"]
  end

  def queries : Hash(String, String)
    {"function" => "(function_declaration name: (identifier) @name) @def"}
  end

  def configured_predicate_queries : Hash(String, String)
    return super unless @enriched

    {"package" => "(package_clause (package_identifier) @name)"}
  end
end

class ScopedProvider < Discovery::Augmenter(TreeSitter::Node)
  getter descriptor : Discovery::Descriptor

  def initialize(version : String, @status : Discovery::Status = Discovery::Status::Ok)
    @descriptor = Discovery::Descriptor.new("fixture.scoped", version, "java")
  end

  def discover(context : Discovery::Context(TreeSitter::Node)) : Discovery::AugmentationResult
    candidate = Discovery::Candidate.new("#{context.grammar}:#{context.file_path}:#{context.options["tag"]?}")
    Discovery::AugmentationResult.new(@status, [candidate])
  end
end

first_root, target_root, grammar_root, golden_path, cache_dir = ARGV
registrations = [
  Parser::LanguageRegistration.new("java", "java", "java"),
  Parser::LanguageRegistration.new("go", "go", "go"),
  Parser::LanguageRegistration.new("cr", "crystal", "crystal"),
  Parser::LanguageRegistration.new("rs", "rust", "rust"),
  Parser::LanguageRegistration.new("rb", "ruby", "ruby"),
]
grammars = grammar_roots(grammar_root)
golden = JSON.parse(File.read(golden_path)).as_h
cache = Porting::ExtractionCache.new
binding = Typed::CacheBinding.new(cache, cache_dir, "typed-fixture")
service = Typed::Service.new(registrations, grammars, cache: binding, max_concurrent: 2)
inputs = golden.values.map { |row| Typed::Input.new(File.join(first_root, row["path"].as_s)) }

begin
  cold = await_result(service.extract_files_async(inputs))
  warm = await_result(service.extract_files_async(inputs))
  check(cold.map(&.path) == inputs.map(&.path), "input order changed")
  cold.zip(warm).each do |before, after|
    language = before.language || raise "missing language"
    row = golden[language]
    check(before.status.ok? && !before.cache_hit && after.status.ok? && after.cache_hit, "cold/warm status #{language}: #{before.status} #{before.discovery.try(&.test_reports)} #{after.status}")
    check(before.typed.to_json == after.typed.to_json && before.discovery == after.discovery, "warm projections changed for #{language}")
    sidecar = IO::Memory.new
    before.typed.write_jsonl(sidecar)
    expected = row["declaration_json"].as_s.gsub("@CHECKOUT@", first_root)
    check(sidecar.to_s == "#{expected}\n", "legacy declaration bytes changed for #{language}")
    check(before.typed.declaration_facts == row["declaration_facts"].as_s.gsub("@CHECKOUT@", first_root), "declaration facts changed for #{language}")
    check(before.typed.method_surfaces.any?(&.name.downcase.==("run")), "missing run surface for #{language}")
  end
  java = cold.find!(&.language.==("java"))
  java_items = java.discovery.try(&.items) || raise "missing Java discovery"
  check(java_items.any? { |item| item.kind == "package" && item.name == "demo" }, "configured simple Java package query failed")
  scoped_java = await_result(service.extract_async(Typed::Input.new(File.join(first_root, "Package.java"), "package demo.deep; class Package {}")))
  scoped_java_items = scoped_java.discovery.try(&.items) || raise "missing scoped Java discovery"
  check(scoped_java.status.ok? && scoped_java_items.any? { |item| item.kind == "package" && item.name == "demo.deep" }, "configured scoped Java package query failed")
  selectors = await_result(service.extract_async(Typed::Input.new(File.join(first_root, "selectors.go"), "package demo\nfunc run() { Thing.Call() }\n")))
  selector_items = selectors.discovery.try(&.items) || raise "missing Go selector discovery"
  check(selectors.status.ok? && selector_items.any? { |item| item.kind == "reference.call_sel" && item.name.includes?("Call") }, "configured Go selector query failed")

  first_declaration = java.typed.declarations.first
  legacy = Typed.from_definitions("ruby", [
    Typed::Definition.new(java.path, "legacy", "function", first_declaration.span, "()", "Demo.legacy"),
  ]).declarations.first
  check(legacy.extraction_method == "legacy_graph" && legacy.parameters.nil? && legacy.declaration_id.nil? &&
        legacy.legacy_aliases == ["#{java.path}::function::Demo.legacy"], "neutral legacy projection filled unknown values")

  runs = java.typed.declarations.select(&.name.==("run"))
  check(runs.map(&.declaration_id).uniq.size == 2 && runs.map(&.occurrence_id).uniq.size == 2, "overloads lost typed identities")
  index = Typed::TypedIndex.new
  runs.each { |declaration| index.add(declaration) }
  check(index.declaration_id(runs.first.legacy_aliases.first).nil?, "ambiguous legacy alias selected an overload")
  sidecar_path = File.join(cache_dir, "java-sidecar.jsonl")
  File.open(sidecar_path, "w") { |output| java.typed.write_jsonl(output) }
  read = Typed::TypedIndex.load(sidecar_path, "java")
  check(read.declaration_id(java.typed.declarations.first.legacy_aliases.first) == java.typed.declarations.first.declaration_id, "exact sidecar alias missing")
  relocated = await_result(service.extract_async(Typed::Input.new(File.join(target_root, golden["java"]["path"].as_s))))
  check(relocated.cache_hit && relocated.status.ok?, "checkout-relative cache replay missed")
  check(relocated.typed.to_json == java.typed.to_json.gsub(first_root, target_root), "relocated declaration changed identities or paths")
  relocated_discovery = relocated.discovery || raise "missing relocated discovery"
  check(relocated_discovery.items.all? { |item| item.file == relocated.path && item.id.starts_with?("#{relocated.path}::") }, "wrong discovery relocation")

  channel = Dir.cd(first_root) { service.extract_async(Typed::Input.new(golden["java"]["path"].as_s)) }
  relative = await_result(channel)
  check(File.realpath(relative.path) == File.realpath(java.path) && relative.cache_hit, "relative input was not captured before dispatch")

  database_path = Porting::ExtractionCache.resolve_cache_paths(cache_dir, "typed-fixture")["database_path"]
  cache_path = "extraction:typed:java:#{golden["java"]["path"].as_s}"
  DB.open("sqlite3:#{database_path}") do |database|
    cached = database.query_one("SELECT payload FROM cache_entries WHERE path = ?", cache_path, as: String)
    payload = JSON.parse(cached)
    payload["test_reports"].as_a.first.as_h["status"] = JSON::Any.new("failed")
    replacement = payload.to_json
    database.exec("UPDATE cache_entries SET payload = ?, size = ? WHERE path = ?", replacement, replacement.bytesize, cache_path)
  end
  repaired = await_result(service.extract_async(Typed::Input.new(java.path)))
  check(repaired.status.ok? && !repaired.cache_hit && repaired.diagnostics.any?(&.code.==("cache_read_failed")), "inconsistent cached report was treated as successful")
  check(await_result(service.extract_async(Typed::Input.new(java.path))).cache_hit, "invalid cached report was not repaired")

  invalid_dir = File.join(grammar_root, "invalid-java")
  Dir.mkdir_p(invalid_dir)
  java_grammar = Dir.children(grammars["java"]).find!(&.starts_with?("libtree-sitter-java."))
  File.write(File.join(invalid_dir, java_grammar), "different grammar bytes")
  invalid = Typed::Service.new(registrations, grammars.merge({"java" => invalid_dir}), cache: binding)
  invalid_library = await_result(invalid.extract_async(Typed::Input.new(java.path)))
  check(invalid_library.status.failed? && !invalid_library.cache_hit && invalid_library.diagnostics.first.code == "parse_failed", "different grammar bytes reused prior results")
  check(await_result(service.extract_async(Typed::Input.new(java.path))).cache_hit, "invalid grammar displaced a complete cached entry")

  fresh_content = golden["java"]["source"].as_s + "\nclass More {}\n"
  shifted = await_result(service.extract_async(Typed::Input.new(java.path, fresh_content)))
  check(!shifted.cache_hit && shifted.typed.declarations.any?(&.name.==("More")), "changed source reused cache")

  missing_dir = File.join(grammar_root, "missing")
  absent = Typed::Service.new(registrations, grammars.merge({"java" => missing_dir}), cache: binding)
  unavailable = await_result(absent.extract_async(Typed::Input.new(java.path)))
  check(unavailable.status.failed? && !unavailable.cache_hit && unavailable.diagnostics.first.code == "grammar_unavailable", "configured parser fell back to global grammar or cache")
  misses = [
    Typed::Input.new(File.join(first_root, "unsupported.rb"), "def unrelated; end"),
    Typed::Input.new(File.join(first_root, "missing.java")),
    Typed::Input.new(File.join(first_root, "broken.java"), "class Broken { public & }"),
    inputs.last,
  ]
  mixed = await_result(service.extract_files_async(misses))
  check(mixed.map(&.status) == [Discovery::Status::Unsupported, Discovery::Status::Failed, Discovery::Status::Partial, Discovery::Status::Ok], "mixed batch dropped failures: #{mixed.map(&.diagnostics)}")
  check(mixed[1].diagnostics.first.code == "input_read_failed" && mixed[2].diagnostics.first.code == "syntax_error", "mixed diagnostics missing")
  check(!await_result(service.extract_async(misses[2])).cache_hit, "syntax failure was cached")

  alternative = [Parser::LanguageRegistration.new("java", "java", "go")]
  go_path = File.join(first_root, "Scope.java")
  go_input = Typed::Input.new(go_path, "package demo\nfunc ActualGoRoot() {}\n", "source/Scope.java", "spec/source_scope")
  extractors = [GoTreeQuery.new] of Native::LanguageExtractor
  custom_pipeline = Native::Pipeline.new(extractors, augmenters: [ScopedProvider.new("1")], options: {"tag" => "one"})
  custom = Typed::Service.new(alternative, grammars, pipeline: custom_pipeline, cache: binding)
  configured = await_result(custom.extract_async(go_input))
  check(configured.status.ok? && !configured.cache_hit, "configured grammar query failed")
  scoped = configured.discovery || raise "missing configured discovery"
  check(scoped.items.map(&.name) == ["ActualGoRoot", "go:spec/source_scope:one"], "query/provider did not use configured tree and grammar")
  check(scoped.items.map(&.scope) == ["source", "test"], "discovery scopes changed")
  check(await_result(custom.extract_async(go_input)).cache_hit, "configured result did not persist")
  target = go_input.copy_with(logical_path: "target/Scope.java", discovery_path: "spec/target_scope")
  separate_scope = await_result(custom.extract_async(target))
  check(!separate_scope.cache_hit && separate_scope.discovery.try(&.items.last.name) == "go:spec/target_scope:one", "source/target provider paths shared stale results")
  for_options = Native::Pipeline.new(extractors, augmenters: [ScopedProvider.new("1")], options: {"tag" => "two"})
  config_change = Typed::Service.new(alternative, grammars, pipeline: for_options, cache: binding)
  updated = await_result(config_change.extract_async(target))
  check(!updated.cache_hit && updated.discovery.try(&.items.last.name) == "go:spec/target_scope:two", "provider options omitted from fingerprint")
  for_version = Native::Pipeline.new(extractors, augmenters: [ScopedProvider.new("2", Discovery::Status::Partial)], options: {"tag" => "two"})
  partial = Typed::Service.new(alternative, grammars, pipeline: for_version, cache: binding)
  2.times do
    incomplete = await_result(partial.extract_async(target))
    check(incomplete.status.partial? && !incomplete.cache_hit, "provider version/status reused complete result")
  end

  enriched = [GoTreeQuery.new(enriched: true)] of Native::LanguageExtractor
  refined_pipeline = Native::Pipeline.new(enriched, augmenters: [ScopedProvider.new("1")], options: {"tag" => "two"})
  query_change = Typed::Service.new(alternative, grammars, pipeline: refined_pipeline, cache: binding)
  refined = await_result(query_change.extract_async(target))
  refined_items = refined.discovery.try(&.items) || raise "missing updated query discovery"
  check(!refined.cache_hit && refined.status.ok? && refined_items.any? { |item| item.kind == "package" && item.name == "demo" }, "configured query bytes omitted from fingerprint")

  wrong_queries = Typed::Service.new(alternative, grammars, cache: binding)
  mismatch = await_result(wrong_queries.extract_async(go_input))
  report = mismatch.discovery.try(&.test_reports.first) || raise "missing incompatible query report"
  check(mismatch.status.partial? && report.diagnostics.any?(&.code.==("native_query_failed")), "configured declaration query errors disappeared")

  race_input = Typed::Input.new(File.join(first_root, "Race.java"), "class Race {}")
  ready = Array.new(6) { service.extract_async(race_input) }
  results = ready.map { |channel| await_result(channel) }
  check(results.count(&.cache_hit) == 5 && results.all?(&.status.ok?), "parallel requests did not share one complete cache result")
  abandoned = service.extract_async(race_input)
  abandoned.close
  check(await_result(service.extract_async(race_input)).cache_hit, "abandoned result blocked progress")

  admitted_path = File.join(grammars["java"], java_grammar)
  replacement_path = "#{admitted_path}.replacement"
  File.write(replacement_path, "different grammar bytes")
  File.rename(replacement_path, admitted_path)
  after_replacement = Typed::Service.new(registrations, grammars, cache: binding)
  changed_grammar = await_result(after_replacement.extract_async(Typed::Input.new(java.path)))
  check(changed_grammar.status.failed? && changed_grammar.diagnostics.first.code == "grammar_changed", "same-path changed grammar reused the admitted library/cache")
ensure
  cache.close_async.receive.value!
end
