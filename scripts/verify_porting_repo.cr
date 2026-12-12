require "../src/porting"
require "../src/porting/parser"
require "../src/porting/native_discovery"
require "../src/porting/extraction_cache"
require "file_utils"

repo = ARGV.first? || File.expand_path("..", __DIR__)
relative_source = "src/porting/naming.cr"
path = File.join(repo, relative_source)
content = File.read(path)
ledger = File.join(repo, "plans/inventory/typescript_port_inventory.tsv")
before = Digest::SHA256.hexdigest(File.read(ledger))
reader = Porting::Inventory::FileStore.new(ledger, Porting::Inventory::Format::LegacyTSV)
inventory = reader.read.receive.as(Porting::Inventory::ReadSuccess).snapshot
parser = Porting::Parser::Service.new(
  [Porting::Parser::LanguageRegistration.new("cr", "crystal", "crystal")],
  {"crystal" => File.join(repo, "grammars/tree-sitter-crystal")})
parsed = parser.parse_async(content, path).receive
raise parsed.error || "missing parsed tree" unless parsed.success?
tree = parsed.value.try(&.tree) || raise "missing parsed tree"
raise "syntax errors in real source" if tree.root_node.has_error?
raise "incomplete source parse" unless tree.root_node.end_byte == content.bytesize
shape = {tree.root_node.type, tree.root_node.end_byte}
found = Porting::NativeDiscovery.discover_tree("crystal", tree, content, relative_source)
raise "no declarations in real source" if found.items.empty?
raise "borrowed tree changed" unless shape == {tree.root_node.type, tree.root_node.end_byte}
cache = Porting::ExtractionCache.new
cache_dir = File.tempname("chiasmus-parser-repo-smoke")
Dir.mkdir_p(cache_dir)
begin
  fingerprint = "porting-parser-repo-smoke-v1"
  cold = cache.fetch_async(path, content, "crystal", fingerprint, cache_dir, "smoke").receive.value!
  raise "unexpected warm cache" unless cold.nil?
  payload = found.items.map(&.id).to_json
  cache.save_async(path, content, "crystal", fingerprint, payload, cache_dir, "smoke").receive.value!
  warm = cache.fetch_async(path, content, "crystal", fingerprint, cache_dir, "smoke").receive.value!
  raise "warm cache mismatch" unless warm == {payload: payload, origin_path: path}
  raise "ledger changed" unless before == Digest::SHA256.hexdigest(File.read(ledger))
  puts({source: relative_source, root: shape[0], declarations: found.items.size,
        inventory_rows: inventory.rows.size, cold_miss: true, warm_hit: true,
        syntax_valid: true, tree_retained: true, ledger_unchanged: true}.to_json)
ensure
  cache.close_async.receive.value!
  FileUtils.rm_rf(cache_dir)
end
