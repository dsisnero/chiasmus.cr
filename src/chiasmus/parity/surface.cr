require "../graph/port_dom"
require "./reconcile"
require "./rules"
require "../../porting/reconciliation/surface"

module Chiasmus
  module Parity
    # Adapts extracted graphs for standalone surface comparison.
    module Surface
      alias SurfaceReport = ::Porting::Surface::SurfaceReport
      alias TypeNormalizer = ::Porting::Surface::TypeNormalizer

      STATUSES = ::Porting::Surface::STATUSES.to_a

      extend self

      def compare(
        source_graph : Graph::CodeGraph,
        target_graph : Graph::CodeGraph,
        mappings : Array(Reconcile::Mapping),
        rules : Rules::RuleSet = Rules::RuleSet.new,
      ) : Array(SurfaceReport)
        source_methods = Graph::PortDom.build(source_graph).methods
        target_methods = Graph::PortDom.build(target_graph).methods
        ::Porting::Surface.compare(source_methods, target_methods, mappings, rules)
      end
    end
  end
end
