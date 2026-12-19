require "../extractor"
require "../ruby/inventory"

module Porting
  module NativeDiscovery
    struct RubyExtractor < QueryExtractor
      def initialize(@source_inventory : Bool = false)
      end

      private METHOD_QUERY = <<-QUERY
        (method name: (identifier) @name) @def
        (singleton_method name: (identifier) @name) @def
      QUERY

      def language : String
        "ruby"
      end

      def extensions : Array(String)
        [".rb"]
      end

      def grammar_language : String
        "ruby"
      end

      def queries : Hash(String, String)
        return {} of String => String if @source_inventory

        {
          "class"     => "(class name: (constant) @name) @def",
          "interface" => "(module name: (constant) @name) @def",
          "method"    => METHOD_QUERY,
        }
      end

      def cache_identity : String
        return super unless @source_inventory

        {queries: super, ruby_source_inventory: RubySourceInventory::VERSION}.to_json
      end

      def extract_with_test_diagnostics(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Discovery::Diagnostic),
      ) : Array(Item)
        declarations = super
        if @source_inventory
          declarations.concat(RubySourceInventory.new(file_path, source, diagnostics).extract(root_node))
        end
        declarations
      end

      def extract_with_tree_grammar(
        root_node : TreeSitter::Node, source : String, file_path : String,
        diagnostics : Array(Discovery::Diagnostic),
      ) : Array(Item)
        declarations = super
        if @source_inventory
          declarations.concat(RubySourceInventory.new(file_path, source, diagnostics).extract(root_node))
        end
        declarations
      end

      def source_diagnostics_provider(diagnostics : Array(Discovery::Diagnostic)) : Discovery::ProviderResult?
        return if !@source_inventory || diagnostics.empty?

        status = if diagnostics.all?(&.code.==(RubySourceInventory::SYMBOL_INTERPOLATION))
                   Discovery::Status::Partial
                 else
                   Discovery::Status::Failed
                 end
        descriptor = Discovery::Descriptor.new(RubySourceInventory::PROVIDER, RubySourceInventory::VERSION, language)
        Discovery::ProviderResult.new(descriptor, status, [] of Discovery::Candidate, diagnostics)
      end

      def predicate_queries : Hash(String, String)
        queries = {
          "definition.module" => "(module name: (constant) @name)",
          "definition.import" => <<-QUERY,
            (call method: (identifier) @name (#match? @name "^(require|require_relative)$"))
          QUERY
          "reference.call"     => "(call method: (identifier) @name)",
          "reference.call_sel" => "(call method: (identifier) @name receiver: (constant) @parent)",
        }
        queries.delete("definition.module") if @source_inventory
        queries
      end

      def configured_predicate_queries : Hash(String, String)
        predicate_queries.merge({"reference.call_sel" => "(call receiver: (constant) @parent method: (identifier) @name)"})
      end

      def post_filter(kind : String, name : String, node : TreeSitter::Node?, source : String) : String?
        case kind
        when "method"
          node ? qualify_method_ruby(node, source, name) : name
        when "definition.import"
          # Only keep require/require_relative calls
          name =~ /^(require|require_relative)$/ ? name : nil
        else name
        end
      end

      private def qualify_method_ruby(node : TreeSitter::Node, source : String, name : String) : String
        class_name = find_enclosing_ruby_class(node, source)
        class_name ? "#{class_name}.#{name}" : name
      end

      private def find_enclosing_ruby_class(node : TreeSitter::Node, source : String) : String?
        current = node.parent
        while current
          case current.type
          when "class", "module"
            name_node = current.child_by_field_name("name")
            return name_node.try(&.text(source))
          when "body_statement"
            current = current.parent
            next
          end
          current = current.parent
        end
        nil
      end
    end
  end
end
