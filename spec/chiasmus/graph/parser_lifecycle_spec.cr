require "spec"
require "../../../src/chiasmus/graph/parser"

private alias LifecycleParser = Chiasmus::Graph::Parser

private class LifecycleEnvironment < LifecycleParser::Environment
  getter setup_calls = 0

  def initialize(@fail_first = false)
  end

  def ensure_tree_sitter_config : Nil
    @setup_calls += 1
    raise "setup unavailable" if @fail_first && @setup_calls == 1
  end
end

private class LifecycleResolver < LifecycleParser::LanguageResolver
  def supported_languages : Array(String)
    ["ruby"]
  end
end

private class LifecycleGrammar < LifecycleParser::GrammarGateway
  getter requests = Channel({Fiber, Channel(TreeSitterManager::StringResult)}).new(2)
  getter parse_requests = Channel({Fiber, Channel(String)}).new(1)
  getter ensures = Channel(Channel(TreeSitterManager::BoolResult)).new(1)

  def init(cache_dir : String? = nil) : Nil
  end

  def get_grammar_path_async(language : String) : Channel(TreeSitterManager::StringResult)
    channel = Channel(TreeSitterManager::StringResult).new(1)
    @requests.send({Fiber.current, channel})
    channel
  end

  def get_grammar_path(language : String) : String?
    channel = Channel(String).new(1)
    @parse_requests.send({Fiber.current, channel})
    channel.receive
  end

  def ensure_grammar_async(language : String, timeout_ms : Int32 = 120_000) : Channel(TreeSitterManager::BoolResult)
    channel = Channel(TreeSitterManager::BoolResult).new(1)
    @ensures.send(channel)
    channel
  end

  def grammar_available_async(language : String) : Channel(TreeSitterManager::BoolResult)
    channel = Channel(TreeSitterManager::BoolResult).new(1)
    channel.send(TreeSitterManager::BoolResult.new(value: false))
    channel
  end
end

private class LifecycleLoader < LifecycleParser::LanguageGateway
  getter support_requests = Channel({Fiber, Channel(Array(String))}).new(1)

  def load_language_from_grammar_path(language : String, grammar_path : String?) : TreeSitter::Language?
    return unless grammar_path

    TreeSitter::Language.new(grammar_path, Pointer(LibTreeSitter::TSLanguage).malloc(1_u64))
  end

  def repository_language_names : Array(String)
    channel = Channel(Array(String)).new(1)
    @support_requests.send({Fiber.current, channel})
    channel.receive
  end
end

private class LifecycleTreeBuilder < LifecycleParser::TreeBuilder
  def build(lang : TreeSitter::Language, content : String) : TreeSitter::Tree?
    nil
  end
end

private def lifecycle_result(channel : Channel(T)) : T forall T
  TreeSitterManager::Timeout.with_timeout_async(2_000, channel) || raise "expected parser result"
end

private def lifecycle_done(worker : Fiber) : Nil
  TreeSitterManager::Timeout.with_timeout(2_000) do
    until worker.dead?
      Fiber.yield
    end
    true
  end.should eq(true)
end

private def lifecycle_service(grammar : LifecycleGrammar, loader = LifecycleLoader.new, environment = LifecycleEnvironment.new) : LifecycleParser::Service
  LifecycleParser::Service.new(LifecycleResolver.new, environment, grammar, loader, LifecycleTreeBuilder.new)
end

describe "parser lifecycle" do
  it "cancels every old waiter on clear and rejects stale success for a fresh same-language request" do
    grammar = LifecycleGrammar.new
    service = lifecycle_service(grammar)
    first = service.get_language_async("ruby")
    worker, old_lookup = lifecycle_result(grammar.requests)
    second = service.get_language_async("ruby")

    service.clear_cache
    [first, second].each do |waiter|
      result = lifecycle_result(waiter)
      result.error.should eq("Parser cache cleared")
      result.details.should eq({"language" => "ruby"})
    end

    fresh = service.get_language_async("ruby")
    _, new_lookup = lifecycle_result(grammar.requests)
    old_lookup.send(TreeSitterManager::StringResult.success("old"))
    lifecycle_done(worker)
    service.grammar_cache["ruby"]?.should be_nil
    new_lookup.send(TreeSitterManager::StringResult.success("new"))
    lifecycle_result(fresh).value.try(&.name).should eq("new")
    lifecycle_result(service.get_language_async("ruby")).value.try(&.name).should eq("new")
  end

  it "restarts after shutdown and isolates fresh waiters from stale failure" do
    grammar = LifecycleGrammar.new
    environment = LifecycleEnvironment.new
    service = lifecycle_service(grammar, environment: environment)
    first = service.get_language_async("ruby")
    worker, old_lookup = lifecycle_result(grammar.requests)
    abandoned = service.get_language_async("ruby")
    abandoned.close
    second = service.get_language_async("ruby")
    old_lookup.send(TreeSitterManager::StringResult.failure("missing"))
    old_ensure = lifecycle_result(grammar.ensures)

    service.shutdown
    [first, second].each do |waiter|
      result = lifecycle_result(waiter)
      result.error.should eq("Parser service shut down")
      result.details.should eq({"language" => "ruby"})
    end

    fresh = service.get_language_async("ruby")
    _, new_lookup = lifecycle_result(grammar.requests)
    old_ensure.send(TreeSitterManager::BoolResult.failure("retired install failed"))
    lifecycle_done(worker)
    new_lookup.send(TreeSitterManager::StringResult.success("restarted"))
    lifecycle_result(fresh).value.try(&.name).should eq("restarted")
    environment.setup_calls.should eq(2)
  end

  it "broadcasts timeout and allows a retry even when a sibling closes its channel" do
    grammar = LifecycleGrammar.new
    service = lifecycle_service(grammar)
    abandoned = service.get_language_async("ruby", 50)
    worker, lookup = lifecycle_result(grammar.requests)
    live = service.get_language_async("ruby")
    abandoned.close
    lookup.send(TreeSitterManager::StringResult.failure("missing"))
    ensure_channel = lifecycle_result(grammar.ensures)
    lifecycle_done(worker)

    result = lifecycle_result(live)
    result.error.should eq("Timeout ensuring grammar")
    result.details.should eq({"language" => "ruby", "timeout_ms" => "50"})
    ensure_channel.send(TreeSitterManager::BoolResult.success)

    retry_result = service.get_language_async("ruby")
    _, new_lookup = lifecycle_result(grammar.requests)
    new_lookup.send(TreeSitterManager::StringResult.success("retry"))
    lifecycle_result(retry_result).value.try(&.name).should eq("retry")
  end

  it "returns typed setup failures and retries setup on the next request" do
    grammar = LifecycleGrammar.new
    environment = LifecycleEnvironment.new(fail_first: true)
    service = lifecycle_service(grammar, environment: environment)
    failed = lifecycle_result(service.get_language_async("ruby"))
    failed.error.should eq("Parser setup failed: setup unavailable")
    failed.details.should eq({"language" => "ruby", "exception" => "Exception"})

    pending = service.get_language_async("ruby")
    _, lookup = lifecycle_result(grammar.requests)
    lookup.send(TreeSitterManager::StringResult.success("ruby"))
    lifecycle_result(pending).value.try(&.name).should eq("ruby")
    environment.setup_calls.should eq(2)

    failing_parser = lifecycle_service(grammar, environment: LifecycleEnvironment.new(fail_first: true))
    failed_parse = lifecycle_result(failing_parser.parse_async("", "test.rb"))
    failed_parse.error.should eq("Parser setup failed: setup unavailable")
    failed_parse.details.should eq({"file_path" => "test.rb", "exception" => "Exception"})

    expect_raises(Exception, "setup unavailable") do
      lifecycle_service(grammar, environment: LifecycleEnvironment.new(fail_first: true)).parse("", "test.rb")
    end
  end

  it "returns an already admitted parse without publishing its loaded grammar after shutdown" do
    grammar = LifecycleGrammar.new
    service = lifecycle_service(grammar)
    parse = service.parse_async("class Account; end", "account.rb")
    worker, old_lookup = lifecycle_result(grammar.parse_requests)

    service.shutdown
    old_lookup.send("old")
    lifecycle_done(worker)
    lifecycle_result(parse).success?.should be_true
    service.grammar_cache["ruby"]?.should be_nil

    fresh = service.get_language_async("ruby")
    _, new_lookup = lifecycle_result(grammar.requests)
    new_lookup.send(TreeSitterManager::StringResult.success("fresh"))
    lifecycle_result(fresh).value.try(&.name).should eq("fresh")
  end

  it "does not republish an old supported-language list after clearing its cache" do
    grammar = LifecycleGrammar.new
    loader = LifecycleLoader.new
    service = lifecycle_service(grammar, loader)
    supported = service.supported_languages_async
    worker, old_lookup = lifecycle_result(loader.support_requests)

    service.clear_cache
    old_lookup.send(["ruby"])
    lifecycle_done(worker)
    lifecycle_result(supported).should eq(["ruby"])
    service.supported_languages_cache.should be_nil

    fresh = service.supported_languages_async
    _, new_lookup = lifecycle_result(loader.support_requests)
    new_lookup.send([] of String)
    lifecycle_result(fresh).should be_empty
  end
end
