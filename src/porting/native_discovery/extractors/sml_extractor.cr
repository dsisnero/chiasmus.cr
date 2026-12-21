require "../extractor"

module Porting
  module NativeDiscovery
    # Discovery-only extractor for Standard ML and SML/NJ syntax.
    #
    # Module declarations become namespaces, signatures interfaces, and values
    # and functions are lexically qualified by their enclosing structure,
    # signature or functor. Declarations nested inside expression-level `let`
    # bindings are implementation details, not top-level module declarations.
    struct SmlExtractor < QueryExtractor
      private SCOPE_BINDINGS = {"strbind", "sigbind", "fctbind", "strdesc"}

      def language : String
        "sml"
      end

      def extensions : Array(String)
        [".sml", ".sig", ".fun"]
      end

      def grammar_language : String
        "sml"
      end

      def queries : Hash(String, String)
        {
          "interface" => "(sigbind name: (sigid) @name)",
          "namespace" => <<-QUERY,
            (strbind name: (strid) @name)
            (fctbind name: (fctid) @name)
            (strdesc name: (strid) @name)
          QUERY
          "type" => <<-QUERY,
            (typbind name: (tycon) @name)
            (datbind name: (tycon) @name)
            (datarepl_dec name: (tycon) @name)
            (typedesc name: (tycon) @name)
            (datarepl_spec name: (tycon) @name)
            (datdesc name: (tycon) @name)
          QUERY
          "constructor" => <<-QUERY,
            (conbind name: (vid) @name)
            (condesc name: (vid) @name)
            (exbind name: (vid) @name)
            (exdesc name: (vid) @name)
          QUERY
          "function" => <<-QUERY,
            (valdesc name: (vid) @name)
            (valbind pat: (vid_pat (longvid (vid) @name)))
            (fmrule name: (vid) @name)
          QUERY
        }
      end

      def post_filter(kind : String, name : String, node : TreeSitter::Node?, source : String) : String?
        return nil unless node
        return nil unless structural_declaration?(node)

        qualify(node, source, name)
      end

      # Keep declarations that belong to a module or signature body. Local
      # helper functions inside `let`, `case`, `fn` and similar expressions
      # are scoped to an expression and cannot map to module declarations.
      private def structural_declaration?(node : TreeSitter::Node) : Bool
        current = node.parent
        while current
          return false if current.type.ends_with?("_exp")

          current = current.parent
        end
        true
      end

      private def qualify(node : TreeSitter::Node, source : String, name : String) : String
        scope = [] of String
        current = node.parent
        while current
          if SCOPE_BINDINGS.includes?(current.type)
            if owner = current.child_by_field_name("name")
              scope << owner.text(source) unless same_node?(owner, node)
            end
          end
          current = current.parent
        end
        scope.empty? ? name : "#{scope.reverse.join(".")}.#{name}"
      end

      private def same_node?(left : TreeSitter::Node, right : TreeSitter::Node) : Bool
        left.start_byte == right.start_byte && left.end_byte == right.end_byte && left.type == right.type
      end
    end
  end
end
