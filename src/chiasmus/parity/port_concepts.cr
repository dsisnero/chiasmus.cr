require "../../porting/reconciliation/port_concepts"
require "./reconcile"
require "../graph/file_extraction"

module Chiasmus
  module Parity
    # A compatibility sidecar for reviewed cross-language correspondences.
    # Legacy fact IDs contain paths, so they are retained as references rather
    # than used as the stable concept key. Typed declaration IDs join only by
    # exact legacy aliases, never by a name-only fallback.
    module PortConcepts
      alias Portable = ::Porting::Reconciliation::PortConcepts

      VERSION = Portable::VERSION

      class TypedIndex < Portable::TypedIndex
        def self.load(path : String?, language : String) : self
          index = new
          return index unless path

          File.each_line(path) do |line|
            next if line.strip.empty?

            Graph::FileExtraction::Result.from_json(line).declarations.each do |declaration|
              next unless language.empty? || declaration.language == language

              index.add(declaration)
            end
          end
          index
        end

        def add(declaration : Graph::FileExtraction::Declaration) : Nil
          add(declaration.legacy_aliases, declaration.declaration_id)
        end
      end

      extend self

      def render(output : IO, mappings : Array(Reconcile::Mapping), source : Graph::CodeGraph, target : Graph::CodeGraph, rules : Rules::RuleSet, source_typed : TypedIndex = TypedIndex.new, target_typed : TypedIndex = TypedIndex.new) : Nil
        Portable.render(output, mappings, Reconcile.snapshot(source), Reconcile.snapshot(target), rules, source_typed, target_typed)
      end
    end
  end
end
