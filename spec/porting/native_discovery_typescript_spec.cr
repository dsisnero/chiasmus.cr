require "spec"
require "../../src/porting/native_discovery"

private def load_typescript_language : TreeSitter::Language?
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  Porting::NativeDiscovery.load_language("typescript")
end

private def load_javascript_language : TreeSitter::Language?
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  Porting::NativeDiscovery.load_language("javascript")
end

describe "native TypeScript predicate queries" do
  it "compiles reference.call_sel with the object field before property" do
    language = load_typescript_language
    next pending "typescript grammar not available" unless language

    extractor = Porting::NativeDiscovery::TypeScriptExtractor.new
    TreeSitter::Query.new(language, extractor.predicate_queries["reference.call_sel"])
  end

  it "compiles the JavaScript reference.call_sel query" do
    language = load_javascript_language
    next pending "javascript grammar not available" unless language

    extractor = Porting::NativeDiscovery::JavaScriptExtractor.new
    TreeSitter::Query.new(language, extractor.predicate_queries["reference.call_sel"])
  end
end

describe "native TypeScript test extraction" do
  it "does not treat arbitrary identifier calls with string arguments as tests" do
    next pending "typescript grammar not available" unless load_typescript_language

    source = <<-TS
      define(target, "function");
      define(target, "variable");
      test("adds numbers", () => {});
      TS
    result = Porting::NativeDiscovery.discover_tests("typescript", source, "fixture.ts").receive.value || raise "test discovery failed"
    report = result.test_reports.first
    report.status.should eq(Porting::Discovery::Status::Ok)
    report.candidates.map(&.name).should eq(["adds numbers"])
  end
end
