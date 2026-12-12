require "spec"
require "../../../src/chiasmus/discovery/extractors/ruby_extractor"
require "../../../src/chiasmus/discovery/providers/rspec"
require "../../../src/chiasmus/graph/span"

private module NativeDiscoveryCompatibilityFixtures
  struct ThirdPartyExtractor < Chiasmus::Discovery::QueryExtractor
    def language : String
      "fixture"
    end

    def grammar_language : String
      "ruby"
    end

    def extensions : Array(String)
      [".fixture"]
    end

    def queries : Hash(String, String)
      {"class" => "(class name: (constant) @name) @def"}
    end
  end
end

describe "Native discovery compatibility" do
  it "shares the default pipeline across both entry points" do
    legacy = Chiasmus::Discovery.default_pipeline
    portable = Porting::NativeDiscovery.default_pipeline

    legacy.same?(portable).should be_true
  end

  it "keeps the original import paths and type aliases" do
    (Chiasmus::Discovery::Item == Porting::NativeDiscovery::Item).should be_true
    (Chiasmus::Discovery::Pipeline == Porting::NativeDiscovery::Pipeline).should be_true
    (Chiasmus::Discovery::RubyExtractor == Porting::NativeDiscovery::RubyExtractor).should be_true
    (Chiasmus::Discovery::Providers::RSpec == Porting::NativeDiscovery::Providers::RSpec).should be_true
    (Chiasmus::Graph::Span == Porting::Span).should be_true
  end

  it "keeps a third-party extractor's own class name in its cache identity" do
    extractor = NativeDiscoveryCompatibilityFixtures::ThirdPartyExtractor.new

    signature = JSON.parse(extractor.cache_identity)
    signature["extractor"].as_s.should eq(extractor.class.name)
  end
end
