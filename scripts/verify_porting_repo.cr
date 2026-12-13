require "../src/porting"
require "../src/porting/typed_extraction"
require "file_utils"

repo = File.expand_path(ARGV.first? || File.expand_path("..", __DIR__))
relative_source = "src/porting/naming.cr"
path = File.join(repo, relative_source)
content = File.read(path)
source_hash = Digest::SHA256.hexdigest(content)
ledger = File.join(repo, "plans/inventory/typescript_port_inventory.tsv")
ledger_hash = Digest::SHA256.hexdigest(File.read(ledger))
reader = Porting::Inventory::FileStore.new(ledger, Porting::Inventory::Format::LegacyTSV)
inventory = reader.read.receive.as(Porting::Inventory::ReadSuccess).snapshot

registrations = [Porting::Parser::LanguageRegistration.new("cr", "crystal", "crystal")]
grammars = {"crystal" => File.join(repo, "grammars/tree-sitter-crystal")}
parser = Porting::Parser::Service.new(registrations, grammars)
parsed = parser.parse_async(content, path).receive
raise parsed.error || "missing parsed tree" unless parsed.success?
tree = parsed.value.try(&.tree) || raise "missing parsed tree"
raise "syntax errors in real source" if tree.root_node.has_error?
raise "incomplete source parse" unless tree.root_node.end_byte == content.bytesize
shape = {tree.root_node.type, tree.root_node.end_byte}
borrowed = Porting::TypedExtraction.extract("crystal", tree, content, path, relative_source)
raise "borrowed tree changed" unless shape == {tree.root_node.type, tree.root_node.end_byte}

cache = Porting::ExtractionCache.new
cache_dir = File.tempname("chiasmus-typed-repo-smoke")
Dir.mkdir_p(cache_dir)
begin
  binding = Porting::TypedExtraction::CacheBinding.new(cache, cache_dir, "smoke")
  typed = Porting::TypedExtraction::Service.new(registrations, grammars, cache: binding)
  input = Porting::TypedExtraction::Input.new(path, logical_path: relative_source)
  cold = typed.extract_async(input).receive
  warm = typed.extract_async(input).receive
  raise "typed extraction failed: #{cold.diagnostics}" unless cold.status.ok?
  raise "unexpected initial cache hit" if cold.cache_hit
  raise "warm cache mismatch" unless warm.cache_hit && warm.typed.to_json == cold.typed.to_json && warm.discovery == cold.discovery
  raise "borrowed projection differs" unless borrowed.to_json == cold.typed.to_json
  declarations = cold.typed.declarations
  discovery = cold.discovery || raise "missing native discovery"
  raise "missing native discovery results" if discovery.items.empty?
  normalize = declarations.find(&.name.==("normalized_key")) || raise "missing normalized_key declaration"
  raise "missing typed identity" unless normalize.declaration_id && normalize.occurrence_id
  surfaces = cold.typed.method_surfaces
  surface = surfaces.find { |item| item.symbol_id == normalize.occurrence_id } || raise "missing normalized_key surface"
  raise "invalid normalized_key surface" unless surface.params.map(&.name) == ["name"] && surface.return_type.try(&.name) == "String"
  facts = cold.typed.declaration_facts
  raise "missing normalized_key facts" unless facts.includes?("normalized_key") && facts.includes?("signature(")
  raise "source changed" unless source_hash == Digest::SHA256.hexdigest(File.read(path))
  raise "ledger changed" unless ledger_hash == Digest::SHA256.hexdigest(File.read(ledger))

  puts({source: relative_source, root: shape[0], discovered_declarations: discovery.items.size,
        typed_declarations: declarations.size, surfaces: surfaces.size, declaration_facts: facts.lines.size,
        inventory_rows: inventory.rows.size, cold_miss: true, warm_hit: true, syntax_valid: true,
        tree_retained: true, source_unchanged: true, ledger_unchanged: true}.to_json)
ensure
  cache.close_async.receive.value!
  FileUtils.rm_rf(cache_dir)
end
