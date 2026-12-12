require "openssl"
require "./extraction_cache/repository_identity"
require "./extraction_cache/sqlite_store"

{% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
  require "fiber/execution_context"
{% end %}

module Porting
  # Persistent storage for versioned, caller-encoded extraction projections.
  class ExtractionCache
    DEFAULT_MAX_BYTES = 64 * 1024 * 1024

    # Bump when cached graph or discovery output changes.
    # Version 7 adds Ruby graph definitions.
    VERSION = "7"

    {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
      # SQLite can block in native code during lock contention. Keep standalone
      # waits out of the caller's context without changing hosted scheduling.
      private WORKERS = Fiber::ExecutionContext::Parallel.new("porting-extraction-cache", 2)
    {% end %}

    alias Payload = NamedTuple(payload: String, origin_path: String)

    struct Result(T)
      getter error : Exception?

      def initialize(@value : T? = nil, @error : Exception? = nil)
      end

      def value! : T
        if error = @error
          raise error
        end
        @value.as(T)
      end

      # A caller may abandon the receive without leaving a blocked writer.
      def self.run(&operation : -> T) : Channel(Result(T))
        result = Channel(Result(T)).new(1)
        task = operation
        {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
          WORKERS.spawn { deliver(result, task) }
        {% else %}
          spawn deliver(result, task)
        {% end %}
        result
      end

      private def self.deliver(result : Channel(Result(T)), operation : Proc(T)) : Nil
        result.send(new(value: operation.call))
      rescue ex
        result.send(new(error: ex))
      ensure
        result.close
      end
    end

    def initialize
      @store_mutex = Mutex.new
      @stores = Hash(String, SQLiteCacheStore).new
      @stores_closed = false
    end

    def self.default_repo_key(root : String) : String
      key_source = RepositoryIdentity.context_for(root).try(&.common_dir) || RepositoryIdentity.canonical_path(root)
      OpenSSL::Digest.new("SHA256").update(key_source).final.hexstring[0, 16]
    end

    def self.resolve_cache_paths(cache_dir : String, repo_key : String) : Hash(String, String)
      repo_dir = File.join(cache_dir, repo_key)
      {
        "cache_dir"     => cache_dir,
        "repo_dir"      => repo_dir,
        "files_dir"     => File.join(repo_dir, "files"),
        "manifest_path" => File.join(repo_dir, "manifest.json"),
        "database_path" => File.join(repo_dir, "graph-cache.sqlite3"),
      }
    end

    def fetch_async(path : String, content : String, language : String, fingerprint : String, cache_dir : String, repo_key : String) : Channel(Result(Payload?))
      working_dir = Dir.current
      Result(Payload?).run { fetch(path, content, language, fingerprint, cache_dir, repo_key, working_dir: working_dir) }
    end

    def save_async(path : String, content : String, language : String, fingerprint : String, payload : String, cache_dir : String, repo_key : String, max_bytes : Int32 = DEFAULT_MAX_BYTES) : Channel(Result(Nil))
      working_dir = Dir.current
      Result(Nil).run { save(path, content, language, fingerprint, payload, cache_dir, repo_key, max_bytes, working_dir: working_dir) }
    end

    def close_async : Channel(Result(Nil))
      Result(Nil).run { close }
    end

    # Synchronous operations for hosted cache workers and compatibility callers.
    def fetch(path : String, content : String, language : String, fingerprint : String, cache_dir : String, repo_key : String, *, working_dir : String? = nil) : Payload?
      key = extraction_cache_key(path, language, fingerprint, content, working_dir)
      entry = open_store(self.class.resolve_cache_paths(RepositoryIdentity.at_root(cache_dir, working_dir), repo_key)["database_path"]).fetch(key[:path], key[:hash])
      entry ? {payload: entry.payload, origin_path: entry.origin_path} : nil
    end

    def save(path : String, content : String, language : String, fingerprint : String, payload : String, cache_dir : String, repo_key : String, max_bytes : Int32 = DEFAULT_MAX_BYTES, *, working_dir : String? = nil) : Nil
      key = extraction_cache_key(path, language, fingerprint, content, working_dir)
      entry = SQLiteCacheEntry.new(key[:path], key[:hash], path, payload, payload.bytesize.to_i64, Time.utc.to_unix_ms)
      store = open_store(self.class.resolve_cache_paths(RepositoryIdentity.at_root(cache_dir, working_dir), repo_key)["database_path"])
      store.apply_batch([entry], [] of String)
      store.evict_over_budget(max_bytes)
    end

    # The hosted graph cache uses the same stores and disk budget as opaque
    # projections. Closing rejects new store checkouts before waiting on leases.
    def open_store(database_path : String) : SQLiteCacheStore
      database_path = File.join(Dir.current, database_path) unless Path.new(database_path).absolute?
      @store_mutex.synchronize do
        raise CacheClosedError.new("graph cache stores are closed") if @stores_closed
        @stores[database_path] ||= SQLiteCacheStore.new(database_path)
      end
    end

    def close_store(database_path : String) : Nil
      database_path = File.join(Dir.current, database_path) unless Path.new(database_path).absolute?
      store = @store_mutex.synchronize { @stores.delete(database_path) }
      store.try(&.close)
    end

    def close : Nil
      stores = @store_mutex.synchronize do
        @stores_closed = true
        @stores.values
      end
      stores.each(&.close)
      @store_mutex.synchronize { @stores.clear }
    end

    def reset_for_test : Nil
      close
      @store_mutex.synchronize { @stores_closed = false }
    end

    private def extraction_cache_key(path : String, language : String, fingerprint : String, content : String, working_dir : String?) : NamedTuple(path: String, hash: String)
      filesystem_path = RepositoryIdentity.at_root(path, working_dir)
      logical_path = if context = RepositoryIdentity.context_for(filesystem_path)
                       RepositoryIdentity.relative_path(context.repo_root, filesystem_path) || path
                     else
                       path
                     end
      hash = OpenSSL::Digest.new("SHA256")
        .update(VERSION)
        .update("\u0000")
        .update(fingerprint)
        .update("\u0000")
        .update(content)
        .final.hexstring
      {path: "extraction:#{language}:#{logical_path}", hash: hash}
    end
  end
end
