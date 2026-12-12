require "../../spec_helper"
require "../../../src/chiasmus/graph/cache"
require "../../../src/chiasmus/parity/bundle_cache"

describe Porting::ExtractionCache do
  it "shares hosted graph and bundle stores and accepts either writer's payloads" do
    dir = File.tempname("chiasmus-extraction-cache-compatibility")
    Dir.mkdir_p(dir)
    graph = Chiasmus::Graph::GraphCache
    hosted_bundle = Chiasmus::Parity::BundleCache
    standalone_cache = Porting::ExtractionCache.new
    standalone_bundle = Porting::BundleCache.new(standalone_cache)
    begin
      Dir.cd(dir) do
        repo_key = graph.default_repo_key
        database = graph.resolve_cache_paths("cache", repo_key)["database_path"]
        shared = graph.extraction_cache
        shared.open_store(database).same?(shared.open_store(File.expand_path(database))).should be_true

        path = "source.pl"
        inputs = [path] of String?
        artifacts = {
          "maps.tsv"            => "maps\u0000",
          "surfaces.tsv"        => "🗺",
          "maps.pl"             => "prolog",
          "port-concepts.jsonl" => "concepts",
        }

        hosted_bundle.save("cache", inputs, artifacts, "hosted")
        standalone_bundle.load_async("cache", inputs, "hosted", repo_key: repo_key).receive.value!.should eq(artifacts)

        updated = artifacts.merge({"maps.pl" => "updated"})
        standalone_bundle.save_async("cache", inputs, updated, "standalone", repo_key: repo_key).receive.value!
        hosted_bundle.load("cache", inputs, "standalone").should eq(updated)

        graph.close_file_cache_stores
        expect_raises(Chiasmus::Graph::GraphCache::CacheClosedError) { hosted_bundle.load("cache", inputs, "standalone") }
        shared.fetch_async(path, "standalone", "parity-bundle", Porting::BundleCache::VERSION, "cache", repo_key)
          .receive.error.should be_a(Chiasmus::Graph::GraphCache::CacheClosedError)
      end
    ensure
      standalone_cache.close
      graph.close_file_cache_stores_for_test
      FileUtils.rm_rf(dir)
    end
  end
end
