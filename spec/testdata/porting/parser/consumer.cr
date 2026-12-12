require "file_utils"
require "porting/parser"

{% for namespace in %w[Chiasmus Crig MCP DB SQLite3 Clip] %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden Porting parser dependency: #{namespace.id}" %}
  {% end %}
{% end %}

{% if TreeSitterManager.has_constant?("GrammarManager") || TreeSitterManager.has_constant?("Parser") %}
  {% raise "Forbidden Porting parser dependency: global Tree-sitter manager" %}
{% end %}

alias Parser = Porting::Parser

def await_result(channel : Channel(T)) : T forall T
  select
  when result = channel.receive
    result
  when timeout(5.seconds)
    raise "Parser did not deliver a result"
  end
end

def reject_registrations(registrations : Array(Parser::LanguageRegistration), expected_error : String) : Nil
  Parser::LanguageResolver.new(registrations)
  raise "Invalid parser registrations were accepted"
rescue ex : ArgumentError
  raise ex unless ex.message == expected_error
end

missing_registration = "Parser registrations require an extension, logical language and grammar language"
reject_registrations([Parser::LanguageRegistration.new(".", "ruby", "ruby")], missing_registration)
reject_registrations([Parser::LanguageRegistration.new("rb", " ", "ruby")], missing_registration)
reject_registrations([Parser::LanguageRegistration.new("rb", "ruby", "")], missing_registration)
reject_registrations([
  Parser::LanguageRegistration.new("rb", "ruby", "ruby"),
  Parser::LanguageRegistration.new(".RB", "other", "other"),
], "Duplicate parser extension: .rb")

first_directory, second_directory = ARGV
registrations = [
  Parser::LanguageRegistration.new(".LOCAL", "account-ruby", "ruby"),
  Parser::LanguageRegistration.new("rb", "ruby", "ruby"),
]
first_grammars = {"ruby" => first_directory}
first = Parser::Service.new(registrations, first_grammars)
second = Parser::Service.new(registrations, {"ruby" => second_directory})

# Both global lookup mechanisms point to a working grammar, so the second
# service would succeed here if either mechanism leaked into explicit lookup.
TreeSitterManager::GrammarLoader.register_grammar_directory(first_directory)
registrations.clear
first_grammars["ruby"] = second_directory

raise "Extension snapshot changed" unless first.supported_extensions == [".local", ".rb"]
raise "Logical binding changed" unless first.get_language_for_file("account.LOCAL") == "account-ruby"
raise "Grammar binding changed" unless first.grammar_language_for_file("account.LOCAL") == "ruby"
raise "Unexpected global binding" unless first.get_language_for_file("account.js").nil?
raise "Configured logical language is unavailable" unless first.supports_language?("account-ruby")
raise "Configured grammar is unavailable" unless first.supports_language?("ruby")
cached_languages = first.supported_languages
raise "Unexpected supported languages" unless cached_languages == ["account-ruby", "ruby"]
cached_languages.clear
first.supported_languages_cache.try(&.clear)
raise "Caller changed the cached supported languages" unless first.supported_languages == ["account-ruby", "ruby"]
raise "Explicit service shared a global grammar" unless second.supported_languages.empty?

source = "class Account\n  def total\n    20\n  end\nend\n"
first_parse = first.parse_async(source, "lib/account.LOCAL")
second_parse = second.parse_async(source, "lib/account.LOCAL", 13)
first_language = first.get_language_async("ruby")
second_language = first.get_language_async("ruby")
missing_language = second.get_language_async("ruby", 13)
result = await_result(first_parse).unwrap
tree = result.tree || raise "Expected a native tree"
root = tree.root_node
raise "Native parse fixture changed" unless {root.type, root.child_count, root.end_byte} == {"program", 1, 43}
language = await_result(first_language).unwrap
raise "Different coalesced grammar results" unless language.same?(await_result(second_language).unwrap)
first.grammar_cache.clear
raise "Caller changed the loaded language cache" unless language.same?(await_result(first.get_language_async("ruby")).unwrap)

failure = await_result(second_parse)
raise "Missing grammar returned a tree" unless failure.error == "Failed to get language"
raise "Missing grammar details changed" unless failure.details == {
                                                 "language" => "ruby", "logical_language" => "account-ruby", "file_path" => "lib/account.LOCAL", "timeout_ms" => "13",
                                               }
missing = await_result(missing_language)
raise "Absent grammar triggered an install" unless missing.error == "Failed to ensure grammar: Prebuilt grammar not found"
raise "Missing grammar identity changed" unless missing.details == {"language" => "ruby"}

unsupported = await_result(first.parse_async(source, "lib/account.unknown"))
raise "Unsupported result changed" unless unsupported.error == "Unsupported file extension" && unsupported.details == {"file_path" => "lib/account.unknown"}

second.shutdown
grammar_library = TreeSitterManager::Platform.lib_name("ruby")
FileUtils.cp(File.join(first_directory, grammar_library), File.join(second_directory, grammar_library))
raise "Explicit grammar could not be retried after restart" unless second.parse(source, "lib/account.LOCAL").try(&.root_node.type) == "program"
raise "Grammar did not become available to the restarted service" unless second.supported_languages == ["account-ruby", "ruby"]
first.clear_cache
raise "Returned tree lost its native ownership" unless tree.root_node.child_count == 1

class BlockedGrammar < Parser::PrebuiltGrammarGateway
  getter lookups = Channel({Fiber, Channel(TreeSitterManager::StringResult)}).new(2)
  getter ensures = Channel(Channel(TreeSitterManager::BoolResult)).new(1)

  def get_grammar_path_async(language : String) : Channel(TreeSitterManager::StringResult)
    channel = Channel(TreeSitterManager::StringResult).new(1)
    @lookups.send({Fiber.current, channel})
    channel
  end

  def ensure_grammar_async(language : String, timeout_ms : Int32 = 120_000) : Channel(TreeSitterManager::BoolResult)
    channel = Channel(TreeSitterManager::BoolResult).new(1)
    @ensures.send(channel)
    channel
  end
end

blocked_grammar = BlockedGrammar.new
waiting = Parser::Service.new(grammar_gateway: blocked_grammar)
timed = waiting.get_language_async("ruby", 50)
_, lookup = await_result(blocked_grammar.lookups)
lookup.send(TreeSitterManager::StringResult.failure("missing"))
ensure_result = await_result(blocked_grammar.ensures)
timeout_failure = await_result(timed)
raise "Timeout error changed" unless timeout_failure.error == "Timeout ensuring grammar"
raise "Timeout details changed" unless timeout_failure.details == {"language" => "ruby", "timeout_ms" => "50"}
ensure_result.send(TreeSitterManager::BoolResult.success)

old = waiting.get_language_async("ruby")
old_worker, old_lookup = await_result(blocked_grammar.lookups)
sibling = waiting.get_language_async("ruby")
waiting.pending_requests["ruby"].clear
waiting.clear_cache
[old, sibling].each do |waiter|
  raise "Detached waiter lost its cancellation" unless await_result(waiter).error == "Parser cache cleared"
end
fresh = waiting.get_language_async("ruby")
_, fresh_lookup = await_result(blocked_grammar.lookups)
old_lookup.send(TreeSitterManager::StringResult.success(first_directory))
deadline = Time.instant + 5.seconds
until old_worker.dead?
  raise "Old loader did not finish" if Time.instant >= deadline
  Fiber.yield
end
raise "Old completion published into the fresh cache" if waiting.grammar_cache.has_key?("ruby")
fresh_lookup.send(TreeSitterManager::StringResult.success(second_directory))
raise "Fresh loader was not notified" unless await_result(fresh).success?
