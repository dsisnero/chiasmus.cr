require "./ir"
require "./types"
require "../../porting/reconciliation/port_dom"

module Chiasmus
  module Graph
    # PortDOM: a typed, language-neutral view of a code graph's API surface,
    # layered above `IR::SemanticGraph`. It models types, methods, and
    # properties (parameters, return types, visibility, base types) so parity
    # can compare structure above the call-graph level. P0 adds the schema and a
    # lossless round-trip; surface population from signatures is P1+.
    #
    # See `plans/port_dom.md` and `docs/parity-rule-data.md`.
    module PortDom
      alias Visibility = ::Porting::PortDom::Visibility
      alias ParamKind = ::Porting::PortDom::ParamKind
      alias SurfaceKind = ::Porting::PortDom::SurfaceKind
      alias TypeRef = ::Porting::PortDom::TypeRef
      alias Param = ::Porting::PortDom::Param
      alias MethodSurface = ::Porting::PortDom::MethodSurface
      alias PropertySurface = ::Porting::PortDom::PropertySurface
      alias TypeSurface = ::Porting::PortDom::TypeSurface

      record PortDom,
        graph : IR::SemanticGraph,
        types : Array(TypeSurface) = [] of TypeSurface,
        methods : Array(MethodSurface) = [] of MethodSurface,
        properties : Array(PropertySurface) = [] of PropertySurface do
        def symbols : Array(IR::SymbolNode)
          graph.symbols
        end

        def to_semantic_graph : IR::SemanticGraph
          graph
        end

        def to_code_graph : CodeGraph
          IR::Lowering.to_code_graph(graph)
        end
      end

      extend self

      # Lowers a `CodeGraph` into the semantic IR and classifies each symbol into
      # a surface record. Uses the O(n) `Lowering.from_code_graph` (not the full
      # refiner pipeline) so building surfaces over large graphs stays cheap.
      def build(graph : CodeGraph) : PortDom
        build(IR::Lowering.from_code_graph(graph))
      end

      def build(graph : IR::SemanticGraph) : PortDom
        types = [] of TypeSurface
        methods = [] of MethodSurface
        properties = [] of PropertySurface

        graph.symbols.each do |symbol|
          case symbol.kind
          when .class?, .interface?, .module?, .type?
            types << TypeSurface.new(symbol_id: symbol.id, kind: surface_kind(symbol.kind))
          when .method?, .function?
            params, return_type = parse_signature(symbol.signature)
            methods << MethodSurface.new(symbol_id: symbol.id, name: symbol.name, params: params, return_type: return_type)
          when .variable?
            properties << PropertySurface.new(symbol_id: symbol.id, name: symbol.name)
          end
        end

        PortDom.new(graph: graph, types: types, methods: methods, properties: properties)
      end

      # Parses the signature using the same rules as standalone Porting.
      def parse_signature(signature : String?) : Tuple(Array(Param), TypeRef?)
        ::Porting::PortDom.parse_signature(signature)
      end

      def surface_kind(kind : SymbolKind) : SurfaceKind
        case kind
        in .class?              then SurfaceKind::Class
        in .interface?          then SurfaceKind::Interface
        in .module?             then SurfaceKind::Module
        in .type?               then SurfaceKind::Alias
        in .method?, .function? then SurfaceKind::Unknown
        in .variable?           then SurfaceKind::Unknown
        end
      end
    end
  end
end
