require "../graph/cache"
require "../../porting/bundle_cache"

module Chiasmus
  module Parity
    module BundleCache
      extend self

      VERSION            = Porting::BundleCache::VERSION
      MAX_BUNDLE_BYTES   = Porting::BundleCache::MAX_BUNDLE_BYTES
      REQUIRED_ARTIFACTS = Porting::BundleCache::REQUIRED_ARTIFACTS
      OPTIONAL_ARTIFACTS = Porting::BundleCache::OPTIONAL_ARTIFACTS
      ALLOWED_ARTIFACTS  = Porting::BundleCache::ALLOWED_ARTIFACTS

      private CACHE = Porting::BundleCache.new(Graph::GraphCache.extraction_cache)

      def load(cache_dir : String, input_paths : Array(String?), content_fingerprint : String? = nil) : Hash(String, String)?
        CACHE.load(cache_dir, input_paths, content_fingerprint, repo_key: Graph::GraphCache.default_repo_key)
      end

      def save(cache_dir : String, input_paths : Array(String?), artifacts : Hash(String, String), content_fingerprint : String? = nil) : Nil
        CACHE.save(cache_dir, input_paths, artifacts, content_fingerprint, repo_key: Graph::GraphCache.default_repo_key)
      end

      def fingerprint(input_paths : Array(String?)) : String
        Porting::BundleCache.fingerprint(input_paths)
      end
    end
  end
end
