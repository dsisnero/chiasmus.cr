require "porting/bundle_cache"

{% for namespace in %w[Chiasmus Crig MCP TreeSitter TreeSitterManager LibPortingSpawn] %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden extraction cache dependency: #{namespace.id}" %}
  {% end %}
{% end %}

{% if Porting.has_constant?("SQLiteStore") %}
  {% raise "Forbidden extraction cache dependency: Porting::SQLiteStore" %}
{% end %}

alias ExtractionCache = Porting::ExtractionCache
alias BundleCache = Porting::BundleCache

def complete(channel : Channel(ExtractionCache::Result(T))) : T forall T
  result = channel.receive
  raise "Expected exactly one result" unless channel.receive?.nil?
  result.value!
end

def assert(condition : Bool, message : String) : Nil
  raise message unless condition
end

def verify_legacy_rows(cache : ExtractionCache, bundle : BundleCache, cache_dir : String) : Nil
  inputs = ["source.pl", nil] of String?
  artifacts = {
    "maps.tsv"            => "legacy replay probe\n",
    "surfaces.tsv"        => "surfaces 🗺\n",
    "maps.pl"             => "map(a,b).\n",
    "port-concepts.jsonl" => "{}\n",
    "divergences.tsv"     => "legacy divergence\n",
  }
  assert(complete(bundle.load_async(cache_dir, inputs, "captured-input-v1", repo_key: "legacy")) == artifacts,
    "Expected bundle saved by hosted cache before extraction")
  opaque = %({"legacy":true}) + "\n"
  cached = complete(cache.fetch_async("source.pl", "opaque-source", "ruby", "provider-v1", cache_dir, "legacy"))
  assert(cached == {payload: opaque, origin_path: "source.pl"}, "Expected original opaque bytes and path")

  assert(complete(bundle.load_async(cache_dir, inputs, "captured-input-v1", repo_key: "current")).nil?,
    "Expected cold cache in separate repository")
  complete(bundle.save_async(cache_dir, inputs, artifacts, "captured-input-v1", repo_key: "current"))
  complete(cache.save_async("source.pl", "opaque-source", "ruby", "provider-v1", opaque, cache_dir, "current"))
  assert(complete(cache.fetch_async("source.pl", "opaque-source", "ruby", "provider-v2", cache_dir, "current")).nil?,
    "Expected a changed provider fingerprint to miss")
end

def verify_bundle_inputs(cache : ExtractionCache, bundle : BundleCache, cache_dir : String) : Nil
  inputs = ["source.pl", "target.pl", "absent.pl", nil] of String?
  artifacts = {"maps.tsv" => "maps", "surfaces.tsv" => "surfaces", "maps.pl" => "prolog", "port-concepts.jsonl" => "concepts"}
  File.write("source.pl", "first")
  File.write("target.pl", "target")
  fingerprint = complete(BundleCache.fingerprint_async(inputs))
  request_inputs = inputs.dup
  request_artifacts = artifacts.dup
  save = bundle.save_async(cache_dir, request_inputs, request_artifacts, repo_key: "bundle-checks")
  request_inputs.clear
  request_artifacts.clear
  complete(save)
  assert(complete(bundle.load_async(cache_dir, inputs, repo_key: "bundle-checks")) == artifacts,
    "Expected async save to retain inputs and artifacts")
  File.write("absent.pl", "now exists")
  assert(complete(bundle.load_async(cache_dir, inputs, repo_key: "bundle-checks")).nil?, "Expected now-present input to miss")
  File.delete("absent.pl")
  assert(complete(BundleCache.fingerprint_async(inputs)) == fingerprint, "Expected restored input fingerprint")
  File.write("target.pl", "changed")
  assert(complete(bundle.load_async(cache_dir, inputs, repo_key: "bundle-checks")).nil?, "Expected changed bytes to miss")

  invalid_payloads = ["{", artifacts.reject("maps.tsv").to_json, artifacts.merge({"unknown" => ""}).to_json]
  invalid_payloads.each do |payload|
    complete(cache.save_async("source.pl", "invalid", "parity-bundle", BundleCache::VERSION, payload, cache_dir, "bundle-checks"))
    assert(complete(bundle.load_async(cache_dir, inputs, "invalid", repo_key: "bundle-checks")).nil?,
      "Expected malformed or incompatible bundle to miss")
  end

  oversized = artifacts.merge({"maps.tsv" => "x" * BundleCache::MAX_BUNDLE_BYTES})
  complete(bundle.save_async(cache_dir, inputs, oversized, "oversized", repo_key: "bundle-checks"))
  assert(complete(cache.fetch_async("source.pl", "oversized", "parity-bundle", BundleCache::VERSION, cache_dir, "bundle-checks")).nil?,
    "Expected oversized serialization to skip storage")
end

def verify_dispatch_directory(cache : ExtractionCache, bundle : BundleCache, cache_dir : String) : Nil
  original = File.join(cache_dir, "dispatch-origin")
  other = File.join(cache_dir, "dispatch-other")
  Dir.mkdir_p(File.join(original, ".git"))
  Dir.mkdir_p(other)
  File.write(File.join(original, ".git", "HEAD"), "ref: refs/heads/main\n")
  File.write(File.join(original, "source.pl"), "intended input")
  File.write(File.join(other, "source.pl"), "wrong input")
  inputs = ["./source.pl"] of String?
  artifacts = {"maps.tsv" => "a", "surfaces.tsv" => "b", "maps.pl" => "c", "port-concepts.jsonl" => "d"}

  Dir.cd(original) do
    expected = BundleCache.fingerprint(inputs)
    fingerprint = BundleCache.fingerprint_async(inputs)
    saved = bundle.save_async("store", inputs, artifacts, repo_key: "explicit")
    opaque_saved = cache.save_async("./source.pl", "opaque", "ruby", "provider", "projection", "store", "explicit")
    Dir.cd(other) do
      assert(complete(fingerprint) == expected, "Expected fingerprint to use dispatch directory")
      complete(saved)
      complete(opaque_saved)
      assert(!Dir.exists?("store"), "Expected relative cache directory captured at dispatch")
    end

    loaded = bundle.load_async("store", inputs, repo_key: "explicit")
    opaque_loaded = cache.fetch_async("source.pl", "opaque", "ruby", "provider", "store", "explicit")
    Dir.cd(other) do
      assert(complete(loaded) == artifacts, "Expected relative bundle input paths captured at dispatch")
      assert(complete(opaque_loaded) == {payload: "projection", origin_path: "./source.pl"},
        "Expected Git-relative key and original spelling in the payload origin")
    end
  end
end

def verify_independent_writers(first : ExtractionCache, cache_dir : String) : Nil
  second = ExtractionCache.new
  count = 12
  begin
    # Bootstrap the existing schema before overlapping independent writers.
    complete(first.fetch_async("absent", "", "ruby", "provider", cache_dir, "writers"))
    complete(second.fetch_async("absent", "", "ruby", "provider", cache_dir, "writers"))
    writes = (1..count).map do |index|
      writer = index.even? ? first : second
      writer.save_async("input-#{index}", "content", "ruby", "provider", "projection-#{index}", cache_dir, "writers")
    end
    writes.each { |write| complete(write) }
    reader = second.open_store(ExtractionCache.resolve_cache_paths(cache_dir, "writers")["database_path"])
    assert(reader.size == count, "Expected every independent write to remain visible")

    # Hold the transaction ordering and eviction clock steady by inserting a
    # known oldest entry through the same SQLite pool.
    old = ExtractionCache::SQLiteCacheEntry.new("old", "old", "old", "x", 1_i64, 1_i64)
    reader.apply_batch([old], [] of String)
    budget = (1..count).sum { |index| "projection-#{index}".bytesize }
    reader.evict_over_budget(budget)
    assert(reader.size == count && !reader.paths.includes?("old"), "Expected oldest entry to meet the shared byte budget")
  ensure
    complete(second.close_async)
  end
end

def verify_busy_writer(cache : ExtractionCache, cache_dir : String) : Nil
  # Crystal 1.20 supports cooperative fibers only. On newer versions a
  # standalone SQLite write must allow the caller's context to release a lock.
  {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
    complete(cache.fetch_async("absent", "", "ruby", "provider", cache_dir, "busy"))
    database = ExtractionCache.resolve_cache_paths(cache_dir, "busy")["database_path"]
    DB.connect("sqlite3:#{database}") do |lock|
      lock.exec("BEGIN IMMEDIATE")
      begin
        started = Time.instant
        write = cache.save_async("input", "content", "ruby", "provider", "projection", cache_dir, "busy")
        select
        when result = write.receive
          result.value!
          raise "Write finished while the independent transaction held SQLite's writer lock"
        when timeout(25.milliseconds)
          raise "SQLite busy wait blocked the caller's execution context" if started.elapsed > 2.seconds
        end
      ensure
        lock.exec("ROLLBACK")
      end
      complete(write || raise "No async writer")
    end
  {% end %}
end

def verify_async_close_lease(cache : ExtractionCache, cache_dir : String) : Nil
  database = ExtractionCache.resolve_cache_paths(cache_dir, "writers")["database_path"]
  store = cache.open_store(database)
  closing = store.with_lease do
    close = cache.close_async
    started = Time.instant
    loop do
      begin
        cache.open_store(database)
      rescue ExtractionCache::CacheClosedError
        break
      end
      raise "Async close failed to block store checkouts" if started.elapsed > 2.seconds
      Fiber.yield
    end
    select
    when close.receive
      raise "Cache finished closing while a lease was held"
    when timeout(1.millisecond)
    end
    close
  end
  complete(closing)
end

cache_dir = ARGV[0]
cache = ExtractionCache.new
bundle = BundleCache.new(cache)
verify_legacy_rows(cache, bundle, cache_dir)
verify_bundle_inputs(cache, bundle, cache_dir)
verify_dispatch_directory(cache, bundle, cache_dir)
verify_independent_writers(cache, cache_dir)
verify_busy_writer(cache, cache_dir)
verify_async_close_lease(cache, cache_dir)

closed_fetch = cache.fetch_async("source.pl", "opaque-source", "ruby", "provider-v1", cache_dir, "current")
assert(closed_fetch.receive.error.is_a?(ExtractionCache::CacheClosedError), "Expected closed-cache error")
assert(closed_fetch.receive?.nil?, "Expected closed error channel")
reopened = ExtractionCache.new
assert(complete(reopened.fetch_async("source.pl", "opaque-source", "ruby", "provider-v1", cache_dir, "current")).try(&.[:origin_path]) == "source.pl",
  "Expected a fresh instance to reopen persisted opaque rows")
complete(reopened.close_async)
