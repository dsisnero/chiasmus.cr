require "../types"

module Chiasmus
  module Graph
    module Walkers
      # Extract definitions with the names and kinds used by Ruby discovery.
      def walk_ruby_definitions(
        node : TreeSitter::Node,
        source : String,
        file_path : String,
        defines : Array(DefinesFact),
        owner : String? = nil,
      ) : Nil
        kind = case node.type
               when "class"                      then SymbolKind::Class
               when "module"                     then SymbolKind::Interface
               when "method", "singleton_method" then SymbolKind::Method
               end

        if kind && (name_node = node.child_by_field_name("name"))
          name = name_node.text(source)
          if kind.method?
            name = "#{owner}.#{name}" if owner
          else
            owner = name
          end
          defines << DefinesFact.new(file: file_path, name: name, kind: kind, span: Span.from_node(node))
        end

        node.children.each do |child|
          walk_ruby_definitions(child, source, file_path, defines, owner)
        end
      end
    end
  end
end
