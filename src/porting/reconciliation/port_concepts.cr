require "json"
require "../identity"
require "./reconcile"

# The compatibility projection for reviewed cross-language correspondences.
module Porting::Reconciliation::PortConcepts
  VERSION = 1

  # An exact alias resolves only when seen once, even when repeated rows
  # would supply the same declaration ID.
  class TypedIndex
    @aliases = {} of String => String?
    @mutex = Mutex.new

    def add(aliases : Enumerable(String), declaration_id : String?) : Nil
      @mutex.synchronize do
        aliases.each do |legacy_alias|
          @aliases[legacy_alias] = @aliases.has_key?(legacy_alias) ? nil : declaration_id
        end
      end
    end

    def declaration_id(legacy_id : String?) : String?
      return unless legacy_id

      @mutex.synchronize { @aliases[legacy_id]? }
    end
  end

  extend self

  def render(output : IO, mappings : Array(Mapping), source : Snapshot, target : Snapshot, rules : Rules::RuleSet, source_typed : TypedIndex = TypedIndex.new, target_typed : TypedIndex = TypedIndex.new) : Nil
    normalizer = Rules::Normalizer.new(rules)
    source_counts = semantic_counts(source)
    target_counts = semantic_counts(target)
    source_index = fact_index(source)
    target_index = fact_index(target)
    target_uses = Hash(String, Int32).new(0)
    mappings.each do |mapping|
      if mapping.status == "matched" && (target_id = mapping.target_id)
        target_uses[target_id] += 1
      end
    end

    mappings.each do |mapping|
      concept_id = concept_id_for(mapping, source_index, target_index, rules, normalizer, source_counts, target_counts, target_uses)

      output.puts({
        schema_version:        VERSION,
        source_id:             mapping.source_id,
        source_name:           mapping.source_name,
        source_kind:           mapping.source_kind,
        target_id:             mapping.target_id,
        target_name:           mapping.target_name,
        target_kind:           mapping.target_kind,
        source_declaration_id: source_typed.declaration_id(mapping.source_id),
        target_declaration_id: target_typed.declaration_id(mapping.target_id),
        port_concept_id:       concept_id,
        status:                mapping.status,
        basis:                 mapping.basis,
        provenance:            concept_id ? "explicit_rename_rule" : "none",
      }.to_json)
    end
  end

  private def concept_id_for(
    mapping : Mapping,
    source_index : Hash(String, Entity),
    target_index : Hash(String, Entity),
    rules : Rules::RuleSet,
    normalizer : Rules::Normalizer,
    source_counts : Hash(String, Int32),
    target_counts : Hash(String, Int32),
    target_uses : Hash(String, Int32),
  ) : String?
    return nil unless mapping.status == "matched" && mapping.basis != "consolidated"
    return nil unless reviewed_rename?(mapping, rules, normalizer)
    return nil unless target_id = mapping.target_id
    return nil unless target_uses[target_id] == 1
    return nil unless source_fact = source_index[mapping.source_id]?
    return nil unless target_fact = target_index[target_id]?
    return nil unless source_counts[semantic_key(source_fact)] == 1 && target_counts[semantic_key(target_fact)] == 1

    stable_id(rules, source_fact, target_fact)
  end

  private def reviewed_rename?(mapping : Mapping, rules : Rules::RuleSet, normalizer : Rules::Normalizer) : Bool
    return false unless target_name = mapping.target_name

    normalized_source = normalizer.normalize(rules.source, mapping.source_name)
    normalized_target = normalizer.canonical(Rules::Normalizer::Side::Target, target_name)
    rules.renames.any? { |rule| rule.source == normalized_source && normalizer.key(rule.target) == normalized_target }
  end

  private def semantic_counts(graph : Snapshot) : Hash(String, Int32)
    counts = Hash(String, Int32).new(0)
    graph.entities.each { |fact| counts[semantic_key(fact)] += 1 }
    counts
  end

  private def fact_index(graph : Snapshot) : Hash(String, Entity)
    index = {} of String => Entity
    graph.entities.each { |fact| index[fact.id] = fact }
    index
  end

  private def semantic_key(fact : Entity) : String
    Porting::PortConceptIdentity.semantic_key(semantic_input(fact))
  end

  private def semantic_input(fact : Entity) : Porting::PortConceptIdentityInput
    Porting::PortConceptIdentityInput.new(fact.kind, fact.display_name, fact.signature)
  end

  private def stable_id(rules : Rules::RuleSet, source : Entity, target : Entity) : String
    Porting::PortConceptIdentity.concept_id(rules.source_language, semantic_input(source), rules.target_language, semantic_input(target))
  end
end
