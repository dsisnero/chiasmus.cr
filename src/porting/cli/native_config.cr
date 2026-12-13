module Porting::CLI
  record LanguageConfig, extension : String, logical_language : String, grammar_language : String
  record NativeCacheConfig, directory : String, repo_key : String, max_bytes : Int32?

  class NativeConfig
    getter root : String
    getter language : String
    getter timeout_ms : Int32
    getter typed_cache : NativeCacheConfig?
    @registrations : Array(LanguageConfig)
    @grammar_directories : Hash(String, String)
    @include_paths : Array(String)
    @exclude_patterns : Array(String)

    def initialize(value : JSON::Any, config : Configuration)
      fields = CLI.strict_object(value, "native configuration", {"parser", "registrations", "grammar_directories", "scope", "timeout_ms", "typed_cache"})
      parser = CLI.required_string(fields, "parser")
      unless parser == "tree-sitter"
        raise CommandError.new("unsupported_parser", "Use tree-sitter for configured discovery. Use the existing legacy tools for #{parser.inspect}.", 3)
      end
      @registrations = read_registrations(fields)
      directories = fields["grammar_directories"]?.try(&.as_h?) || CLI.invalid("Expected a grammar_directories object")
      @grammar_directories = directories.to_h do |language, _|
        validate_language(language)
        {language, config.resolve(CLI.required_string(directories, language))}
      end

      scope = CLI.strict_object(fields["scope"]?, "native scope", {"root", "language", "include_paths", "exclude_patterns"})
      root_name = CLI.required_string(scope, "root")
      @root = case root_name
              when "source" then config.source_root
              when "target" then config.target_root
              else               CLI.invalid("Expected native scope root to be source or target")
              end
      @language = CLI.required_string(scope, "language")
      validate_language(@language)
      @include_paths = path_list(scope, "include_paths")
      CLI.invalid("Native scope needs at least one include path") if @include_paths.empty?
      @exclude_patterns = scope.has_key?("exclude_patterns") ? path_list(scope, "exclude_patterns") : [] of String

      timeout = fields["timeout_ms"]?.try(&.as_i64?) || (fields.has_key?("timeout_ms") ? CLI.invalid("Expected an integer timeout_ms") : 30_000_i64)
      CLI.invalid("Expected timeout_ms between 1 and 120000") unless timeout.in?(1..120_000)
      @timeout_ms = timeout.to_i32
      if cache = fields["typed_cache"]?
        @typed_cache = read_cache(cache, config)
      end
    end

    def include_paths : Array(String)
      @include_paths.dup
    end

    def exclude_patterns : Array(String)
      @exclude_patterns.dup
    end

    def registrations : Array(LanguageConfig)
      @registrations.dup
    end

    def grammar_directories : Hash(String, String)
      @grammar_directories.dup
    end

    private def read_cache(value : JSON::Any, config : Configuration) : NativeCacheConfig
      fields = CLI.strict_object(value, "native cache", {"directory", "repo_key", "max_bytes"})
      directory = config.resolve(CLI.required_string(fields, "directory"))
      key = CLI.required_string(fields, "repo_key")
      CLI.invalid("Expected a cache repo_key of 1 to 128 letters, digits, dots, underscores or hyphens") unless key.matches?(/\A[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}\z/)
      if fields.has_key?("max_bytes")
        size = fields["max_bytes"].as_i64?
        CLI.invalid("Expected native cache max_bytes between 1 and #{Int32::MAX}") unless size && size.in?(1..Int32::MAX)
      end
      NativeCacheConfig.new(directory, key, size.try(&.to_i32))
    end

    private def read_registrations(fields : Hash(String, JSON::Any)) : Array(LanguageConfig)
      rows = fields["registrations"]?.try(&.as_a?) || CLI.invalid("Expected a registrations array")
      CLI.invalid("Native configuration needs at least one registration") if rows.empty?
      extensions = Set(String).new
      rows.map do |entry|
        row = CLI.strict_object(entry, "language registration", {"extension", "logical_language", "grammar_language"})
        extension = CLI.required_string(row, "extension")
        CLI.invalid("Invalid file extension #{extension.inspect}") unless extension.matches?(/\A\.?[a-zA-Z0-9_+-]+\z/)
        CLI.invalid("Duplicate parser extension #{extension.inspect}") unless extensions.add?(extension.lstrip('.').downcase)
        language = CLI.required_string(row, "logical_language")
        grammar = CLI.required_string(row, "grammar_language")
        validate_language(language)
        validate_language(grammar)
        LanguageConfig.new(extension, language, grammar)
      end
    end

    private def validate_language(language : String) : Nil
      CLI.invalid("Invalid language name #{language.inspect}") unless language.matches?(/\A[a-z][a-z0-9_+-]*\z/)
    end

    private def path_list(fields : Hash(String, JSON::Any), key : String) : Array(String)
      entries = fields[key]?.try(&.as_a?) || CLI.invalid("Expected a #{key} array")
      entries.map do |entry|
        path = entry.as_s? || CLI.invalid("Expected strings in #{key}")
        unless path == "." || normalized_relative?(path)
          CLI.invalid("Expected normalized root-relative paths in #{key}: #{path.inspect}")
        end
        path
      end.uniq!
    end

    private def normalized_relative?(path : String) : Bool
      !path.blank? && !path.includes?('\0') && !path.includes?('\\') &&
        !path.matches?(/\A[a-zA-Z]:/) && !path.split('/').any?(&.in?("", ".", ".."))
    end
  end
end
