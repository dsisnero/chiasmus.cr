require "./rules"
require "../graph/types"
require "../../porting/reconciliation/reconcile"

module Chiasmus
  module Parity
    # Adapts the Chiasmus graph to portable reconciliation inputs.
    module Reconcile
      alias Mapping = ::Porting::Reconciliation::Mapping

      # Legacy collection types are projections of the immutable policy vocabulary.
      STATUSES         = ::Porting::Reconciliation::STATUSES.to_a
      COMPATIBLE_KINDS = ::Porting::Reconciliation::COMPATIBLE_KINDS.to_h.transform_keys(&.to_s).transform_values(&.to_a)

      extend self

      def mappings(source : Graph::CodeGraph, target : Graph::CodeGraph, rules : Rules::RuleSet) : Array(Mapping)
        Porting::Reconciliation.mappings(snapshot(source), snapshot(target), rules)
      end

      def owners(graph : Graph::CodeGraph, rules : Rules::RuleSet, side : Rules::Normalizer::Side) : Hash(String, String)
        Porting::Reconciliation.owners(snapshot(graph), rules, side)
      end

      def display_name(fact : Graph::DefinesFact) : String
        fact.qualified_name || fact.name
      end

      def entity_id(fact : Graph::DefinesFact) : String
        "#{fact.file}::#{fact.kind.to_prolog_atom}::#{display_name(fact)}"
      end

      def compatible?(source_kind : String, target_kind : String) : Bool
        Porting::Reconciliation.compatible?(source_kind, target_kind)
      end

      def member_kind?(kind : String) : Bool
        Porting::Reconciliation.member_kind?(kind)
      end

      # Carries only matching inputs and their existing Chiasmus fact IDs.
      def snapshot(graph : Graph::CodeGraph) : Porting::Reconciliation::Snapshot
        entities = graph.defines.map do |fact|
          Porting::Reconciliation::Entity.new(
            id: entity_id(fact),
            name: fact.name,
            kind: fact.kind.to_prolog_atom,
            file: fact.file,
            qualified_name: fact.qualified_name,
            signature: fact.signature,
          )
        end

        contains = graph.contains.map do |fact|
          Porting::Reconciliation::Containment.new(fact.parent, fact.child)
        end

        Porting::Reconciliation::Snapshot.new(entities, contains)
      end
    end
  end
end
