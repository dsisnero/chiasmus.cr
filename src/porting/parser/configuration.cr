require "tree_sitter"
require "lib_c"
require "tree-sitter-manager/tree_sitter_manager/language_loader"
require "tree-sitter-manager/tree_sitter_manager/platform"
require "tree-sitter-manager/tree_sitter_manager/result"
{% if flag?(:win32) %}
  require "c/libloaderapi"
{% end %}

module Porting
  # Optional native parser lifecycle with explicit, per-service configuration.
  module Parser
    # The resulting tree belongs to the caller and can be borrowed by discovery.
    record ParseArtifact, tree : TreeSitter::Tree?

    # Internal parse outcome shared by the synchronous and asynchronous entrypoints.
    record ParseOutcome,
      tree : TreeSitter::Tree? = nil,
      error : String? = nil,
      details : Hash(String, String) = {} of String => String do
      def success? : Bool
        error.nil?
      end
    end

    # Maps a file extension to its logical language and native grammar symbol.
    record LanguageRegistration, extension : String, logical_language : String, grammar_language : String

    # Resolves files from an explicit snapshot of extension registrations.
    class LanguageResolver
      @by_extension = {} of String => LanguageRegistration
      @by_language = {} of String => Array(String)

      def initialize(registrations : Enumerable(LanguageRegistration) = [] of LanguageRegistration)
        registrations.each do |registration|
          extension = normalize_extension(registration.extension)
          if extension.blank? || registration.logical_language.blank? || registration.grammar_language.blank?
            raise ArgumentError.new("Parser registrations require an extension, logical language and grammar language")
          end
          if @by_extension.has_key?(extension)
            raise ArgumentError.new("Duplicate parser extension: .#{extension}")
          end
          @by_extension[extension] = registration
        end
        @by_extension.each_value do |registration|
          grammars = (@by_language[registration.logical_language] ||= [] of String)
          grammars << registration.grammar_language unless grammars.includes?(registration.grammar_language)
        end
      end

      def language_for_file(file_path : String) : String?
        @by_extension[normalized_extension(file_path)]?.try(&.logical_language)
      end

      def grammar_language_for_file(file_path : String) : String?
        @by_extension[normalized_extension(file_path)]?.try(&.grammar_language)
      end

      def supported_extensions : Array(String)
        @by_extension.keys.map! { |extension| ".#{extension}" }.sort!
      end

      def supported_languages : Array(String)
        @by_language.keys
      end

      def known_language?(language : String) : Bool
        @by_language.has_key?(language) || @by_language.each_value.any?(&.includes?(language))
      end

      def grammar_languages_for(language : String) : Array(String)
        @by_language[language]?.try(&.dup) || [language]
      end

      private def normalized_extension(file_path : String) : String
        normalize_extension(File.extname(file_path))
      end

      private def normalize_extension(extension : String) : String
        extension.lstrip('.').downcase
      end
    end

    # A standalone service requires no environment setup. Hosts can supply their own.
    class Environment
      def ensure_tree_sitter_config : Nil
      end
    end

    # Locates and prepares native grammars using the host's chosen policy.
    abstract class GrammarGateway
      abstract def init(cache_dir : String? = nil) : Nil
      abstract def ensure_grammar_async(language : String, timeout_ms : Int32 = 120_000) : Channel(TreeSitterManager::BoolResult)
      abstract def grammar_available_async(language : String) : Channel(TreeSitterManager::BoolResult)
      abstract def get_grammar_path_async(language : String) : Channel(TreeSitterManager::StringResult)
      abstract def ensure_grammar(language : String, timeout_ms : Int32 = 120_000) : Bool
      abstract def get_grammar_path(language : String) : String?
    end

    # Uses only configured directories containing conventionally named native libraries.
    class PrebuiltGrammarGateway < GrammarGateway
      def initialize(grammar_directories : Hash(String, String) = {} of String => String)
        @grammar_directories = {} of String => String
        grammar_directories.each do |language, directory|
          @grammar_directories[language] = File.expand_path(directory)
        end
      end

      def init(cache_dir : String? = nil) : Nil
      end

      def ensure_grammar_async(language : String, timeout_ms : Int32 = 120_000) : Channel(TreeSitterManager::BoolResult)
        result = if ensure_grammar(language, timeout_ms)
                   TreeSitterManager::BoolResult.success
                 else
                   TreeSitterManager::BoolResult.failure("Prebuilt grammar not found", {"language" => language})
                 end
        completed(result)
      end

      def grammar_available_async(language : String) : Channel(TreeSitterManager::BoolResult)
        completed(TreeSitterManager::BoolResult.new(value: ensure_grammar(language)))
      end

      def get_grammar_path_async(language : String) : Channel(TreeSitterManager::StringResult)
        result = if path = get_grammar_path(language)
                   TreeSitterManager::StringResult.success(path)
                 else
                   TreeSitterManager::StringResult.failure("Prebuilt grammar not found", {"language" => language})
                 end
        completed(result)
      end

      def ensure_grammar(language : String, timeout_ms : Int32 = 120_000) : Bool
        !get_grammar_path(language).nil?
      end

      def get_grammar_path(language : String) : String?
        return unless directory = @grammar_directories[language]?

        path = File.join(directory, TreeSitterManager::Platform.lib_name(language))
        path if File.file?(path)
      end

      private def completed(result : T) : Channel(T) forall T
        channel = Channel(T).new(1)
        channel.send(result)
        channel
      end
    end

    # Loads a library from an explicit path using the existing native runtime.
    class LanguageGateway
      # Grammar languages whose exported symbol differs from the library name.
      private GRAMMAR_SYMBOLS = {"csharp" => "c_sharp"}

      def repository_language_names : Array(String)
        [] of String
      end

      def load_language_from_grammar_path(language : String, grammar_path : String?) : TreeSitter::Language?
        return if grammar_path.nil? || grammar_path.empty?

        if symbol = GRAMMAR_SYMBOLS[language]?
          return load_aliased_language(language, symbol, grammar_path)
        end

        TreeSitterManager::LanguageLoader.load_language_from_grammar_path(language, grammar_path)
      end

      def load_language(language : String) : TreeSitter::Language?
        nil
      end

      private def load_aliased_language(language : String, symbol : String, grammar_path : String) : TreeSitter::Language?
        directory = Dir.exists?(grammar_path) ? grammar_path : File.dirname(grammar_path)
        path = [TreeSitterManager::Platform.lib_name(language), TreeSitterManager::Platform.lib_name(symbol)]
          .map { |name| File.join(directory, name) }
          .find { |candidate| File.file?(candidate) }
        return unless path

        handle = {% if flag?(:win32) %}
                   LibC.LoadLibraryExW(path.to_utf16, Pointer(Void).null, 0)
                 {% else %}
                   LibC.dlopen(path, LibC::RTLD_LAZY | LibC::RTLD_LOCAL)
                 {% end %}
        return if handle.null?

        pointer = {% if flag?(:win32) %}
                    LibC.GetProcAddress(handle, "tree_sitter_#{symbol}").as(Void*)
                  {% else %}
                    LibC.dlsym(handle, "tree_sitter_#{symbol}")
                  {% end %}
        return unless pointer

        ts_language = Proc(LibTreeSitter::TSLanguage*).new(pointer, Pointer(Void).null).call
        TreeSitter::Language.new(language, ts_language)
      rescue
        nil
      end
    end
  end
end
