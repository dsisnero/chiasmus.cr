require "set"
require "./port_dom"
require "./reconcile"
require "./rules"

module Porting
  # Compares typed method surfaces from reconciled source and target inputs.
  module Surface
    # Surface comparison result for one mapping.
    record SurfaceReport,
      source_id : String,
      target_id : String?,
      status : String,
      arity_match : Bool,
      source_arity : Int32,
      target_arity : Int32,
      return_type_match : Bool,
      source_return : String?,
      target_return : String?,
      details : String do
      include JSON::Serializable
    end

    STATUSES = {"surface_match", "surface_mismatch", "surface_unmodeled"}

    private record MethodShape, arity : Int32, return_name : String?

    extend self

    # Produces reports in mapping order, skipping source IDs without a surface.
    # The last occurrence of a surface ID supplies its arity and return type.
    def compare(
      source_methods : Array(PortDom::MethodSurface),
      target_methods : Array(PortDom::MethodSurface),
      mappings : Array(Reconciliation::Mapping),
      rules : Rules::RuleSet = Rules::RuleSet.new,
    ) : Array(SurfaceReport)
      source_index = index_methods(source_methods)
      target_index = index_methods(target_methods)
      source_types = TypeNormalizer.new(rules.source.type_map)
      target_types = TypeNormalizer.new(rules.target.type_map)

      mappings.compact_map do |mapping|
        source = source_index[mapping.source_id]?
        next nil unless source

        target = mapping.target_id.try { |id| target_index[id]? }
        report_for(mapping, source, target, source_types, target_types)
      end
    end

    # Duplicate symbol IDs, in lexical order, for callers that require unique
    # surface records before treating comparison results as usable evidence.
    def duplicate_ids(methods : Array(PortDom::MethodSurface)) : Array(String)
      seen = Set(String).new
      duplicates = Set(String).new
      methods.each do |surface|
        duplicates << surface.symbol_id unless seen.add?(surface.symbol_id)
      end
      duplicates.to_a.sort!
    end

    private def index_methods(methods : Array(PortDom::MethodSurface)) : Hash(String, MethodShape)
      methods.to_h do |surface|
        {surface.symbol_id, MethodShape.new(surface.params.size, surface.return_type.try(&.name))}
      end
    end

    private def report_for(
      mapping : Reconciliation::Mapping,
      source : MethodShape,
      target : MethodShape?,
      source_types : TypeNormalizer,
      target_types : TypeNormalizer,
    ) : SurfaceReport
      unless target
        return SurfaceReport.new(
          source_id: mapping.source_id,
          target_id: mapping.target_id,
          status: "surface_unmodeled",
          arity_match: false,
          source_arity: source.arity,
          target_arity: 0,
          return_type_match: false,
          source_return: source.return_name,
          target_return: nil,
          details: "no target method surface",
        )
      end

      arity_match = source.arity == target.arity
      source_return = source.return_name
      target_return = target.return_name

      # Only judge return types when both sides expose one; otherwise arity is
      # the only reliable signal.
      judged = !(source_return.nil? || target_return.nil?)
      return_type_match = if judged
                            source_types.canonical(source_return) == target_types.canonical(target_return)
                          else
                            true
                          end

      # Status is arity-based: cross-language return-type names still differ
      # (class spellings, generics), so a normalized return-type flag is
      # reported for review but does not by itself fail the surface.
      status = arity_match ? "surface_match" : "surface_mismatch"
      details = "arity #{source.arity}->#{target.arity}"
      details += " return #{source_return}->#{target_return}" if judged && !return_type_match

      SurfaceReport.new(
        source_id: mapping.source_id,
        target_id: mapping.target_id,
        status: status,
        arity_match: arity_match,
        source_arity: source.arity,
        target_arity: target.arity,
        return_type_match: return_type_match,
        source_return: source_return,
        target_return: target_return,
        details: details,
      )
    end

    # Normalizes type names to a canonical token via a side's `type_map`,
    # falling back to a lowercase name when unmapped.
    class TypeNormalizer
      def initialize(type_map : Hash(String, String))
        @lookup = {} of String => String
        type_map.each { |name, canonical| @lookup[name.downcase] = canonical.downcase }
      end

      def canonical(type : String?) : String?
        return nil unless type

        name = type.strip
        return nil if name.empty?

        @lookup[name.downcase]? || name.downcase
      end
    end
  end
end
