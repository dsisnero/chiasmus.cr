require "../../porting/extraction_cache/sqlite_store"

module Chiasmus
  module Graph
    alias CacheClosedError = Porting::ExtractionCache::CacheClosedError
    alias SQLiteCacheEntry = Porting::ExtractionCache::SQLiteCacheEntry
    alias SQLiteCacheStore = Porting::ExtractionCache::SQLiteCacheStore
  end
end
