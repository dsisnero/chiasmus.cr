require "tree_sitter"
require "./predicate_evaluator"
require "./span"
require "../discovery"

module Porting
  module NativeDiscovery
    # Abstract base for language-specific symbol extraction.
    # Subclasses define query patterns and post-filter logic.
    #
    # Implements the Strategy pattern: Pipeline depends on this
    # abstraction, not on concrete language extractors.
    abstract struct LanguageExtractor
      # These names are part of the hosted extraction-cache fingerprint.
      private LEGACY_EXTRACTOR_TYPES = %w[
        BashExtractor CExtractor CppExtractor CrystalExtractor
        CSharpExtractor DartExtractor GoExtractor JavaExtractor
        JavaScriptExtractor TSXExtractor KotlinExtractor PerlExtractor
        PhpExtractor ProtobufExtractor PythonExtractor RubyExtractor
        RustExtractor ScalaExtractor TypeScriptExtractor TestExtractor
      ]

      abstract def language : String
      abstract def extensions : Array(String)
      abstract def grammar_language : String

      # Include configuration that changes extraction when instances of the
      # same type can produce different results.
      def cache_identity : String
        name = self.class.name
        if (type = name.lchop?("Porting::NativeDiscovery::")) && LEGACY_EXTRACTOR_TYPES.includes?(type)
          return "Chiasmus::Discovery::#{type}"
        end
        name
      end

      # Cache identity for the configured, borrowed-tree entry point.
      def configured_cache_identity : String
        cache_identity
      end

      # Declares whether this extractor implements native test discovery.
      def supports_tests? : Bool
        false
      end

      # Captures test-specific extraction failures for the native coordinator.
      def extract_with_test_diagnostics(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Porting::Discovery::Diagnostic),
      ) : Array(Item)
        extract(root_node, source, file_path)
      end

      # Extract declarations from a parsed AST.
      # Returns items with stable IDs: {file_path}::{kind}::{name}
      abstract def extract(
        root_node : TreeSitter::Node,
        source : String,
        file_path : String,
      ) : Array(Item)

      # Extract against the grammar of a configured, already parsed tree.
      # Non-query extractors can use their usual borrowed-root implementation.
      def extract_with_tree_grammar(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Porting::Discovery::Diagnostic),
      ) : Array(Item)
        extract_with_test_diagnostics(root_node, source, file_path, diagnostics)
      end
    end

    # Base class providing tree-sitter query execution helpers.
    #
    # Subclasses override `queries` to return kind→query_pattern mappings
    # and `post_filter` for kind-specific name filtering/transformation.
    #
    # To use codeium-parse-style predicate queries with enriched captures
    # (doc, params, return_type, lineage), override `predicate_queries`
    # which returns kind→query_source mappings processed with predicate evaluation.
    abstract struct QueryExtractor < LanguageExtractor
      @@cache_mutex = Mutex.new
      @@language_cache = {} of String => TreeSitter::Language?
      @@compiled_query_cache = {} of Tuple(String, String) => TreeSitter::Query
      @@configured_query_cache = {} of Tuple(LibTreeSitter::TSLanguage*, String) => TreeSitter::Query

      abstract def queries : Hash(String, String)

      # Override to add codeium-parse-style queries with custom predicates.
      # These queries support @doc, @codeium.parameters, @codeium.return_type,
      # @parent, and custom predicate evaluation.
      def predicate_queries : Hash(String, String)
        {} of String => String
      end

      # Query order affects item order and which duplicates are kept.
      def cache_identity : String
        {extractor: super, queries: queries.to_a, predicate_queries: predicate_queries.to_a}.to_json
      end

      # Configured queries use the actual tree grammar and may have different patterns.
      def configured_predicate_queries : Hash(String, String)
        predicate_queries
      end

      def configured_cache_identity : String
        {extractor: cache_identity, configured_predicate_queries: configured_predicate_queries.to_a}.to_json
      end

      # Post-filter: transform or reject a matched name.
      # Return nil to reject, or a string to set the name.
      def post_filter(kind : String, name : String, node : TreeSitter::Node?, source : String) : String?
        name
      end

      def supports_tests? : Bool
        queries.has_key?("test") || predicate_queries.has_key?("test")
      end

      def extract(root_node : TreeSitter::Node, source : String, file_path : String) : Array(Item)
        items = extract_with_test_diagnostics(root_node, source, file_path, [] of Porting::Discovery::Diagnostic)
        deduplicate(items)
      end

      def extract_with_test_diagnostics(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Porting::Discovery::Diagnostic),
      ) : Array(Item)
        query_items(root_node, source, file_path, diagnostics, nil)
      end

      def extract_with_tree_grammar(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Porting::Discovery::Diagnostic),
      ) : Array(Item)
        query_items(root_node, source, file_path, diagnostics, root_node.language)
      end

      protected def query_items(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Porting::Discovery::Diagnostic), tree_language : TreeSitter::Language?,
      ) : Array(Item)
        items = [] of Item

        queries.each do |kind, query_src|
          process_query(kind, query_src, root_node, source, file_path, items, tree_language)
        rescue error
          record_query_failure(kind, error, diagnostics, configured: !tree_language.nil?)
        end

        selected_predicates = tree_language ? configured_predicate_queries : predicate_queries
        selected_predicates.each do |kind, query_src|
          process_predicate_query(kind, query_src, root_node, source, file_path, items, tree_language)
        rescue error
          record_query_failure(kind, error, diagnostics, configured: !tree_language.nil?)
        end

        items
      end

      private def record_query_failure(kind : String, error : Exception, diagnostics : Array(Porting::Discovery::Diagnostic), *, configured : Bool) : Nil
        return unless configured || kind == "test"

        code = kind == "test" ? "native_test_query_failed" : "native_query_failed"
        diagnostics << Porting::Discovery::Diagnostic.new(code, error.message || error.class.name, metadata: {"kind" => kind})
      end

      def clear_caches_for_test : Nil
        @@cache_mutex.synchronize do
          @@language_cache.clear
          @@compiled_query_cache.clear
          @@configured_query_cache.clear
        end
      end

      def cache_counts_for_test : NamedTuple(languages: Int32, queries: Int32)
        @@cache_mutex.synchronize do
          {
            languages: @@language_cache.size,
            queries:   @@compiled_query_cache.size,
          }
        end
      end

      private def process_query(
        kind : String,
        query_src : String,
        root_node : TreeSitter::Node,
        source : String,
        file : String,
        items : Array(Item),
        tree_language : TreeSitter::Language?,
      ) : Nil
        query = query_for_tree(query_src, tree_language)

        if multi_capture_query?(kind)
          process_multi_capture(kind, query, root_node, source, file, items)
        else
          process_single_capture(kind, query, root_node, source, file, items)
        end
      end

      private def process_predicate_query(
        kind : String,
        query_src : String,
        root_node : TreeSitter::Node,
        source : String,
        file : String,
        items : Array(Item),
        tree_language : TreeSitter::Language?,
      ) : Nil
        query = query_for_tree(query_src, tree_language)
        cursor = TreeSitter::QueryCursor.new(query)
        cursor.exec(root_node)

        while match = cursor.next_match
          metadata = {} of String => String
          adjacent = {} of String => Array(TreeSitter::Node)

          # Evaluate custom predicates
          next unless PredicateEvaluator.evaluate_match_predicates(query, match, source, metadata, adjacent)

          name = extract_name_from_match(match, source, kind)
          next unless name

          name_node = match.captures.find(&.rule.==("name")).try(&.node)
          filtered = post_filter(kind, name, name_node, source)
          next unless filtered

          scope = kind.starts_with?("reference.") ? "source" : (kind == "test" ? "test" : "source")
          items << Item.new(
            id: "#{file}::#{kind}::#{filtered}",
            kind: kind,
            scope: scope,
            name: filtered,
            file: file
          )

          # Extract doc comments as documentation items
          # NB: doc capture is available via match.captures for consumers
          # that need doc text via PredicateEvaluator.doc_text

          # Extract params as additional items
          params_cap = match.captures.find(&.rule.==("codeium.parameters"))
          if params_cap
            params_text = params_cap.node.text(source)
            items << Item.new(
              id: "#{file}::params::#{filtered}",
              kind: "params",
              scope: scope,
              name: params_text,
              file: file
            )
          end

          # Extract return type
          return_cap = match.captures.find(&.rule.==("codeium.return_type"))
          if return_cap
            return_text = return_cap.node.text(source)
            items << Item.new(
              id: "#{file}::return_type::#{filtered}",
              kind: "return_type",
              scope: scope,
              name: return_text,
              file: file
            )
          end
        end
      end

      private def extract_name_from_match(match : TreeSitter::Match, source : String, kind : String) : String?
        # Standard name capture
        name_cap = match.captures.find(&.rule.==("name"))
        return name_cap.node.text(source) if name_cap

        # Fallback: use the first capture whose rule starts with the kind prefix
        match.captures.each do |cap|
          if cap.rule.starts_with?("definition.") || cap.rule.starts_with?("reference.")
            return cap.node.text(source)
          end
        end

        nil
      end

      private def process_single_capture(
        kind : String,
        query : TreeSitter::Query,
        root_node : TreeSitter::Node,
        source : String,
        file : String,
        items : Array(Item),
      ) : Nil
        cursor = TreeSitter::QueryCursor.new(query)
        cursor.exec(root_node) do |capture|
          next unless capture.rule == "name"
          name = capture.node.text(source)
          filtered = post_filter(kind, name, capture.node, source)
          next unless filtered

          # Walk to parent for full declaration byte range (Cursor-style AST chunking)
          def_node = find_definition_parent(capture.node, kind)

          scope = kind == "test" ? "test" : "source"
          items << Item.new(
            id: "#{file}::#{kind}::#{filtered}",
            kind: kind,
            scope: scope,
            name: filtered,
            file: file,
            span: def_node.try { |definition_node| Span.from_node(definition_node) },
          )
        end
      end

      # Walk up from a capture node to find the enclosing definition node.
      # Looks for parent nodes matching the expected kind (function_declaration,
      # class_declaration, etc.). Falls back to the name node itself.
      private def find_definition_parent(node : TreeSitter::Node, kind : String) : TreeSitter::Node
        expected = case kind
                   when "function", "test" then {"function_declaration", "method_declaration", "fmrule", "valbind"}
                   when "method"           then "method_declaration"
                   when "class"            then {"class_declaration", "type_spec", "struct_specifier", "class_definition", "class_body"}
                   when "interface"        then {"interface_declaration", "interface_type", "trait_declaration", "interface_definition", "sigbind"}
                   when "enum"             then {"enum_declaration", "enum_definition"}
                   when "type"             then {"type_alias_declaration", "type_spec", "type_alias", "typbind", "datbind", "datdesc", "typedesc", "datarepl_dec", "datarepl_spec"}
                   when "const"            then {"lexical_declaration", "variable_declaration", "field_declaration"}
                   when "constructor"      then {"constructor_declaration", "conbind", "condesc", "exbind", "exdesc"}
                   when "namespace"        then {"strbind", "fctbind", "strdesc"}
                   else
                     nil
                   end

        current = node
        while parent = current.parent
          if expected_matches?(parent, expected)
            return parent
          end
          current = parent
        end
        node
      end

      private def expected_matches?(node : TreeSitter::Node, expected) : Bool
        case expected
        when String then node.type == expected
        when Array  then expected.includes?(node.type)
        else             false
        end
      end

      private def process_multi_capture(
        kind : String,
        query : TreeSitter::Query,
        root_node : TreeSitter::Node,
        source : String,
        file : String,
        items : Array(Item),
      ) : Nil
        cursor = TreeSitter::QueryCursor.new(query)
        cursor.exec(root_node)
        while match = cursor.next_match
          metadata = {} of String => String
          adjacent = {} of String => Array(TreeSitter::Node)
          next unless PredicateEvaluator.evaluate_match_predicates(query, match, source, metadata, adjacent)

          name = nil
          name_node = nil
          meta = {} of String => String
          match.captures.each do |cap|
            if cap.rule == "name"
              name = cap.node.text(source)
              name_node = cap.node
            elsif cap.rule.starts_with?("meta_")
              meta[cap.rule] = cap.node.text(source)
            end
          end
          next unless name

          filtered = post_filter(kind, name, nil, source)
          next unless filtered

          def_node = name_node ? find_definition_parent(name_node, kind) : nil

          scope = kind == "test" ? "test" : "source"
          items << Item.new(
            id: "#{file}::#{kind}::#{filtered}",
            kind: kind,
            scope: scope,
            name: filtered,
            file: file,
            span: def_node.try { |definition_node| Span.from_node(definition_node) },
          )
        end
      end

      private def multi_capture_query?(kind : String) : Bool
        kind == "test"
      end

      private def load_grammar_language : TreeSitter::Language?
        grammar = grammar_language
        @@cache_mutex.synchronize do
          return @@language_cache[grammar]? if @@language_cache.has_key?(grammar)
        end

        lang = TreeSitterManager::GrammarLoader.load_language(grammar)
        @@cache_mutex.synchronize { @@language_cache[grammar] = lang }
        lang
      end

      private def query_for_tree(query_src : String, tree_language : TreeSitter::Language?) : TreeSitter::Query
        if tree_language
          return TreeSitter::Query.new(tree_language, query_src) if isolated_query_instance_required?

          key = {tree_language.to_unsafe, query_src}
          return @@cache_mutex.synchronize do
            @@configured_query_cache[key] ||= TreeSitter::Query.new(tree_language, query_src)
          end
        end

        lang = load_grammar_language || raise "Grammar unavailable: #{grammar_language}"
        load_compiled_query(lang, query_src)
      end

      private def load_compiled_query(lang : TreeSitter::Language, query_src : String) : TreeSitter::Query
        return TreeSitter::Query.new(lang, query_src) if isolated_query_instance_required?

        cache_key = {grammar_language, query_src}
        @@cache_mutex.synchronize do
          if cached = @@compiled_query_cache[cache_key]?
            return cached
          end
        end

        query = TreeSitter::Query.new(lang, query_src)
        @@cache_mutex.synchronize { @@compiled_query_cache[cache_key] = query }
        query
      end

      private def isolated_query_instance_required? : Bool
        Fiber::ExecutionContext.current != Fiber::ExecutionContext.default
      end

      private def deduplicate(items : Array(Item)) : Array(Item)
        seen = Set(String).new
        items.select { |item| seen.add?(item.id) }
      end

      # Find the enclosing type or module name for a method node.
      private def find_enclosing_class(node : TreeSitter::Node, source : String) : String?
        current = node.parent
        while current
          case current.type
          when "class_declaration", "abstract_class_declaration",
               "class_definition", "class_def", "struct_def",
               "module_def", "struct_item", "impl_item"
            name_node = current.child_by_field_name("name")
            return name_node.try(&.text(source))
          when "class_body", "block", "declaration_list"
            current = current.parent
            next
          end
          current = current.parent
        end
        nil
      end

      # Qualify method name with enclosing class
      def qualify_method(node : TreeSitter::Node, source : String, name : String) : String
        class_name = find_enclosing_class(node, source)
        class_name ? "#{class_name}.#{name}" : name
      end
    end
  end
end
