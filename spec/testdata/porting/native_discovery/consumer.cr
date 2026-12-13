require "digest/sha256"
require "porting/native_discovery"

{% for namespace in %w[Chiasmus Crig MCP DB SQLite3 LibSQLite3 LibPortingSpawn] %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden native Porting dependency: #{namespace.id}" %}
  {% end %}
{% end %}

alias Native = Porting::NativeDiscovery

def snapshot(result : Native::Result)
  {
    mode:    result.parser_mode,
    items:   result.items.map { |item| {id: item.id, kind: item.kind, scope: item.scope, name: item.name, file: item.file, span: item.span} },
    reports: result.test_reports,
  }
end

def await_result(result : Channel(Native::AsyncDiscoveryResult)) : Native::Result
  select
  when envelope = result.receive
    error = envelope.error
    raise error if error
    envelope.value || raise "Native discovery returned no result"
  when timeout(20.seconds)
    raise "Native discovery did not finish"
  end
end

if grammar_dir = ENV["PORTING_DISCOVERY_GRAMMAR_DIR"]?
  Native.register_grammar_directory(grammar_dir)
end

first_root, second_root = ARGV
path = "spec/account_spec.rb"
prune_specs = ->(entry : String) { File.basename(entry) == "spec" }
pruned = Porting::Support::DirectoryWalk.files(first_root, strict: true, prune: prune_specs)
raise "Directory walk entered a pruned scope" if pruned.any? { |entry| File.basename(entry) == "account_spec.rb" }

source = File.read(File.join(first_root, path))
pending_native = Native.discover_file_async("ruby", source, path, "tree-sitter")
pipeline = Native.default_pipeline
pending_first_walk = pipeline.discover_async(first_root)
pending_second_walk = pipeline.discover_async(second_root)
pending_regex = Native.discover_file_async("typescript", "export class Account {}\nit(\"opens\", () => {})\n", "src/account.ts", "regex")
pending_unsupported = Native.discover_file_async("unknown", "fixture", "fixture.unknown", "tree-sitter")
native = await_result(pending_native)

raise "Missing Ruby grammar fixture" unless native.parser_mode == "tree-sitter"
raise "Directory scan changed native results" unless await_result(pending_first_walk) == native
raise "Discovery changed in another checkout root" unless await_result(pending_second_walk) == native

results = {
  native:       snapshot(native),
  forced_regex: snapshot(await_result(pending_regex)),
  unsupported:  snapshot(await_result(pending_unsupported)),
}
puts({
  results:    results,
  signatures: pipeline.languages.to_h { |language| {language, Digest::SHA256.hexdigest(pipeline.provider_signature(language))} },
}.to_pretty_json)
