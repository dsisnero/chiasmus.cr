require "tree_sitter"
require "tree-sitter-manager"
require "./parser_language_resolver"
require "./parser_environment"

module Chiasmus
  module Graph
    module Parser
      class GrammarGateway
        def init(cache_dir : String? = nil) : Nil
          TreeSitterManager::GrammarManager.init(cache_dir)
        end

        def ensure_grammar_async(language : String, timeout_ms : Int32 = 120_000) : Channel(TreeSitterManager::BoolResult)
          TreeSitterManager::GrammarManager.instance.ensure_grammar_async(language, timeout_ms)
        end

        def grammar_available_async(language : String) : Channel(TreeSitterManager::BoolResult)
          TreeSitterManager::GrammarManager.instance.grammar_available_async(language)
        end

        def get_grammar_path_async(language : String) : Channel(TreeSitterManager::StringResult)
          TreeSitterManager::GrammarManager.instance.get_grammar_path_async(language)
        end

        def ensure_grammar(language : String, timeout_ms : Int32 = 120_000) : Bool
          TreeSitterManager::GrammarManager.ensure_grammar(language, timeout_ms)
        end

        def get_grammar_path(language : String) : String?
          TreeSitterManager::GrammarManager.get_grammar_path(language)
        end
      end

      class LanguageGateway
        def repository_language_names : Array(String)
          TreeSitter::Repository.language_names
        end

        def load_language_from_grammar_path(language : String, grammar_path : String?) : TreeSitter::Language?
          TreeSitterManager::LanguageLoader.load_language_from_grammar_path(language, grammar_path)
        end

        def load_language(language : String) : TreeSitter::Language?
          TreeSitterManager::GrammarLoader.load_language(language)
        end
      end

      class TreeBuilder
        def build(lang : TreeSitter::Language, content : String) : TreeSitter::Tree?
          parser = TreeSitter::Parser.new(language: lang)
          io = IO::Memory.new(content)
          parser.parse(io)
        end
      end

      class ParseRunner
        def initialize(
          @resolver : LanguageResolver,
          @grammar_gateway : GrammarGateway,
          @language_gateway : LanguageGateway,
          @tree_builder : TreeBuilder,
          @grammar_cache : Hash(String, TreeSitter::Language?),
          @state_mutex : Mutex,
        )
        end

        def run(content : String, file_path : String, timeout_ms : Int32) : ParseOutcome
          logical_language = @resolver.language_for_file(file_path)
          return unsupported_file_result(file_path) unless logical_language

          grammar_language = @resolver.grammar_language_for_file(file_path)
          return unsupported_file_result(file_path) unless grammar_language

          lang = resolve_language(grammar_language, timeout_ms)
          return missing_language_result(logical_language, grammar_language, file_path, timeout_ms) unless lang

          ParseOutcome.new(tree: @tree_builder.build(lang, content))
        rescue ex
          unexpected_parse_error(file_path, ex)
        end

        private def resolve_language(language : String, timeout_ms : Int32) : TreeSitter::Language?
          cached = @state_mutex.synchronize { @grammar_cache[language]? }
          return cached if cached

          lang = try_load_language(language)
          if lang
            @state_mutex.synchronize { @grammar_cache[language] = lang }
            return lang
          end

          return nil unless @grammar_gateway.ensure_grammar(language, timeout_ms)

          lang = try_load_language(language)
          @state_mutex.synchronize { @grammar_cache[language] = lang } if lang
          lang
        end

        private def try_load_language(language : String) : TreeSitter::Language?
          # Try grammar manager path first
          if path = @grammar_gateway.get_grammar_path(language)
            if lang = @language_gateway.load_language_from_grammar_path(language, path)
              return lang
            end
          end

          # A stale or ABI-incompatible cache entry must not hide a bundled or
          # explicitly registered grammar directory.
          @language_gateway.load_language(language) ||
            @language_gateway.load_language_from_grammar_path(language, nil)
        rescue
          nil
        end

        private def unsupported_file_result(file_path : String) : ParseOutcome
          ParseOutcome.new(error: "Unsupported file extension", details: {"file_path" => file_path})
        end

        private def missing_language_result(
          logical_language : String,
          grammar_language : String,
          file_path : String,
          timeout_ms : Int32,
        ) : ParseOutcome
          ParseOutcome.new(
            error: "Failed to get language",
            details: {
              "language"         => grammar_language,
              "logical_language" => logical_language,
              "file_path"        => file_path,
              "timeout_ms"       => timeout_ms.to_s,
            }
          )
        end

        private def unexpected_parse_error(file_path : String, ex : Exception) : ParseOutcome
          ParseOutcome.new(
            error: "Unexpected error parsing file: #{ex.message}",
            details: {"file_path" => file_path, "exception" => ex.class.to_s}
          )
        end
      end

      class Service
        alias LanguageResult = TreeSitterManager::Result(TreeSitter::Language?)

        getter grammar_cache, pending_requests
        getter supported_languages_cache

        def initialize(
          @resolver = LanguageResolver.new,
          @environment = Environment.new,
          @grammar_gateway = GrammarGateway.new,
          @language_gateway = LanguageGateway.new,
          @tree_builder = TreeBuilder.new,
        )
          @initialized = false
          @state_mutex = Mutex.new
          @grammar_cache = {} of String => TreeSitter::Language?
          @pending_requests = {} of String => Array(Channel(LanguageResult))
          @supported_languages_cache = nil.as(Array(String)?)
        end

        def init(cache_dir : String? = nil) : Nil
          @state_mutex.synchronize { init_locked(cache_dir) }
        end

        def get_language_for_file(file_path : String) : String?
          @resolver.language_for_file(file_path)
        end

        def grammar_language_for_file(file_path : String) : String?
          @resolver.grammar_language_for_file(file_path)
        end

        def supported_extensions : Array(String)
          @resolver.supported_extensions
        end

        def parse_async(content : String, file_path : String, timeout_ms : Int32 = 30_000) : Channel(TreeSitterManager::Result(ParseArtifact))
          result_channel = Channel(TreeSitterManager::Result(ParseArtifact)).new(1)
          runner = begin
            parse_runner
          rescue ex
            result_channel.send(TreeSitterManager::Result(ParseArtifact).failure(
              "Parser setup failed: #{ex.message}",
              {"file_path" => file_path, "exception" => ex.class.to_s}
            ))
            return result_channel
          end

          spawn { send_result(result_channel, to_parse_result(runner.run(content, file_path, timeout_ms))) }
          result_channel
        end

        def parse(content : String, file_path : String, timeout_ms : Int32 = 30_000) : TreeSitter::Tree?
          parse_runner.run(content, file_path, timeout_ms).tree
        end

        def get_language_async(language : String, timeout_ms : Int32 = 60_000) : Channel(LanguageResult)
          request_language(language, timeout_ms)
        rescue ex
          channel = Channel(LanguageResult).new(1)
          channel.send(LanguageResult.failure(
            "Parser setup failed: #{ex.message}",
            {"language" => language, "exception" => ex.class.to_s}
          ))
          channel
        end

        def get_language(language : String, timeout_ms : Int32 = 60_000) : TreeSitter::Language?
          result = TreeSitterManager::Timeout.with_timeout_async(timeout_ms, request_language(language, timeout_ms))
          return nil unless result && result.success?

          result.value
        end

        def supports_language_async?(language : String) : Channel(Bool)
          channel = Channel(Bool).new(1)
          cache = @state_mutex.synchronize { @grammar_cache }
          spawn { send_result(channel, compute_support(language, cache)) }

          channel
        end

        def supports_language?(language : String) : Bool
          TreeSitterManager::Timeout.with_timeout_async(60_000, supports_language_async?(language)) || false
        end

        def supported_languages_async : Channel(Array(String))
          channel = Channel(Array(String)).new(1)
          cache, supported = @state_mutex.synchronize { {@grammar_cache, @supported_languages_cache} }
          spawn { send_result(channel, supported || compute_supported_languages(cache)) }

          channel
        end

        def supported_languages : Array(String)
          TreeSitterManager::Timeout.with_timeout_async(60_000, supported_languages_async) || [] of String
        end

        def clear_cache : Nil
          invalidate("Parser cache cleared")
        end

        def shutdown : Nil
          invalidate("Parser service shut down", shutdown: true)
        end

        def reset_for_test : Nil
          shutdown
        end

        def seed_cache_for_test(language : String, lang : TreeSitter::Language) : Nil
          @state_mutex.synchronize { @grammar_cache[language] = lang }
        end

        def seed_waiters_for_test(language : String, count : Int32) : Array(Channel(TreeSitterManager::Result(TreeSitter::Language?)))
          waiters = Array(Channel(TreeSitterManager::Result(TreeSitter::Language?))).new(count) do
            Channel(TreeSitterManager::Result(TreeSitter::Language?)).new(1)
          end
          @state_mutex.synchronize { @pending_requests[language] = waiters }
          waiters
        end

        def notify_for_test(language : String, result : TreeSitterManager::Result(TreeSitter::Language?)) : Nil
          waiters = @state_mutex.synchronize { @pending_requests.delete(language) }
          waiters.try(&.each { |waiter| send_result(waiter, result) })
        end

        private def invalidate(reason : String, *, shutdown : Bool = false) : Nil
          pending = @state_mutex.synchronize do
            # Admitted parses may finish for their own callers. Any language
            # they load belongs to the cache that existed when they began.
            @grammar_cache = {} of String => TreeSitter::Language?
            @supported_languages_cache = nil
            @initialized = false if shutdown
            detached = @pending_requests
            @pending_requests = {} of String => Array(Channel(LanguageResult))
            detached
          end

          pending.each do |language, waiters|
            result = LanguageResult.failure(reason, {"language" => language})
            waiters.each { |waiter| send_result(waiter, result) }
          end
        end

        private def to_parse_result(outcome : ParseOutcome) : TreeSitterManager::Result(ParseArtifact)
          if outcome.success?
            TreeSitterManager::Result(ParseArtifact).success(ParseArtifact.new(outcome.tree))
          else
            TreeSitterManager::Result(ParseArtifact).failure(outcome.error || "Unknown parse error", outcome.details)
          end
        end

        private def request_language(language : String, timeout_ms : Int32) : Channel(LanguageResult)
          result_channel = Channel(LanguageResult).new(1)
          @state_mutex.synchronize do
            init_locked

            if cached = @grammar_cache[language]?
              result_channel.send(LanguageResult.success(cached))
              return result_channel
            end

            if waiters = @pending_requests[language]?
              waiters << result_channel
              return result_channel
            end

            waiters = [result_channel]
            @pending_requests[language] = waiters
            spawn resolve_language(language, timeout_ms, waiters)
          end

          result_channel
        end

        private def resolve_language(language : String, timeout_ms : Int32, waiters : Array(Channel(LanguageResult))) : Nil
          result = language_result(language, timeout_ms)
          completed = @state_mutex.synchronize do
            active = @pending_requests[language]?
            if active && active.same?(waiters)
              if lang = result.value
                @grammar_cache[language] = lang
              end
              @pending_requests.delete(language)
            end
          end
          completed.try(&.each { |waiter| send_result(waiter, result) })
        end

        private def language_result(language : String, timeout_ms : Int32) : LanguageResult
          if lang = try_load_language(language)
            return LanguageResult.success(lang)
          end

          ensure_channel = @grammar_gateway.ensure_grammar_async(language, timeout_ms)
          ensure_result = TreeSitterManager::Timeout.with_timeout_async(timeout_ms, ensure_channel)

          unless ensure_result
            return LanguageResult.failure("Timeout ensuring grammar", {"language" => language, "timeout_ms" => timeout_ms.to_s})
          end

          if ensure_result.failure?
            return LanguageResult.failure("Failed to ensure grammar: #{ensure_result.error}", ensure_result.details.merge({"language" => language}))
          end

          if lang = try_load_language(language)
            LanguageResult.success(lang)
          else
            LanguageResult.failure("Grammar ensured but failed to load", {"language" => language})
          end
        rescue ex
          LanguageResult.failure(
            "Unexpected error getting language: #{ex.message}",
            {"language" => language, "exception" => ex.class.to_s}
          )
        end

        private def report_support(channel : Channel(Bool), language : String, cache : Hash(String, TreeSitter::Language?)) : Nil
          send_result(channel, compute_support(language, cache))
        end

        private def compute_support(language : String, cache : Hash(String, TreeSitter::Language?)) : Bool
          return false unless @resolver.known_language?(language)
          return true if @state_mutex.synchronize { cache[language]? }

          result = @grammar_gateway.grammar_available_async(language).receive?
          !!(result && result.success? && result.value == true)
        rescue
          false
        end

        private def compute_supported_languages(cache : Hash(String, TreeSitter::Language?)) : Array(String)
          all_languages = @resolver.supported_languages
          supported = [] of String

          system_grammars = @language_gateway.repository_language_names
          fast_supported = all_languages.select { |lang| system_grammars.includes?(lang) }
          supported.concat(fast_supported)

          remaining = all_languages - fast_supported
          remaining.each_slice(5) do |batch|
            batch_channels = batch.map do |language|
              channel = Channel(Bool).new(1)
              spawn report_support(channel, language, cache)
              {language, channel}
            end
            batch_channels.each do |language, supports_channel|
              supported << language if supports_channel.receive
            end
          end

          @state_mutex.synchronize do
            @supported_languages_cache = supported if @grammar_cache.same?(cache)
          end
          supported
        rescue
          [] of String
        end

        private def parse_runner : ParseRunner
          @state_mutex.synchronize do
            init_locked
            ParseRunner.new(
              @resolver,
              @grammar_gateway,
              @language_gateway,
              @tree_builder,
              @grammar_cache,
              @state_mutex
            )
          end
        end

        private def try_load_language(language : String) : TreeSitter::Language?
          path_channel = @grammar_gateway.get_grammar_path_async(language)
          if path_result = TreeSitterManager::Timeout.with_timeout_async(5_000, path_channel)
            if path_result.success? && (path = path_result.value)
              return @language_gateway.load_language_from_grammar_path(language, path)
            end
          end

          nil
        rescue
          nil
        end

        private def send_result(channel : Channel(T), result : T) : Nil forall T
          channel.send(result)
        rescue Channel::ClosedError
          # Cancelling one result must not interrupt delivery to other callers.
        end

        private def init_locked(cache_dir : String? = nil) : Nil
          return if @initialized

          @environment.ensure_tree_sitter_config
          @grammar_gateway.init(cache_dir)
          @initialized = true
        end
      end
    end
  end
end
