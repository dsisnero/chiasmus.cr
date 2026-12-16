require "../extractor"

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
        return source_inventory_queries if @source_inventory

        {
          "class"     => "(class name: (constant) @name) @def",
          "interface" => "(module name: (constant) @name) @def",
          "method"    => METHOD_QUERY,
        }
      end

      private def source_inventory_queries : Hash(String, String)
        {
          "class"  => "(class name: [(constant) (scope_resolution)] @name) @def",
          "module" => "(module name: [(constant) (scope_resolution)] @name) @def",
          "const"  => <<-QUERY,
            (assignment left: [(constant) (scope_resolution)] @name)
            (operator_assignment left: [(constant) (scope_resolution)] @name)
            (left_assignment_list [(constant) (scope_resolution)] @name)
            (destructured_left_assignment [(constant) (scope_resolution)] @name)
            (rest_assignment [(constant) (scope_resolution)] @name)
          QUERY
          "method" => METHOD_QUERY,
        }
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
        when "const"
          return name unless @source_inventory

          if node && constant_assignment?(node)
            qualify_lexical_name(node, source)
          end
        when "module"
          @source_inventory && node ? qualify_lexical_name(node, source) : name
        when "definition.import"
          # Only keep require/require_relative calls
          name =~ /^(require|require_relative)$/ ? name : nil
        else name
        end
      end

      # A destructuring node may also occur outside an assignment.
      private def constant_assignment?(node : TreeSitter::Node) : Bool
        current = node.parent
        while current && current.type.in?("left_assignment_list", "destructured_left_assignment", "rest_assignment")
          current = current.parent
        end
        !current.nil? && current.type.in?("assignment", "operator_assignment")
      end

      private def qualify_lexical_name(node : TreeSitter::Node, source : String) : String
        parts = [namespace_spelling(node, source)]
        current = node.parent.try(&.parent)
        while current && !parts.last.starts_with?("::")
          if current.type.in?("class", "module")
            if owner = current.child_by_field_name("name")
              parts << namespace_spelling(owner, source)
            end
          end
          current = current.parent
        end
        parts.reverse!.join("::").lchop("::")
      end

      private def namespace_spelling(node : TreeSitter::Node, source : String) : String
        if node.type == "scope_resolution" && (name = node.child_by_field_name("name"))
          scope = node.child_by_field_name("scope")
          "#{scope.try { |owner| namespace_spelling(owner, source) }}::#{name.text(source)}"
        else
          node.text(source)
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
