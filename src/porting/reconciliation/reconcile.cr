require "json"
require "set"
require "./rules"
require "./port_dom"

module Porting
  # Applies reconciliation rules to ordered declarations and owner evidence.
  module Reconciliation
    # The fields needed to compare one declaration across languages. The ID is
    # an opaque key supplied by the producer; spelling and kind are explicit.
    record Entity,
      id : String,
      name : String,
      kind : String,
      file : String,
      qualified_name : String? = nil,
      signature : String? = nil do
      def display_name : String
        qualified_name || name
      end
    end

    # Name-based parent/child evidence for declarations without a qualified owner.
    record Containment, parent : String, child : String

    # An ordered, read-only input. Separate occurrences may share an ID.
    class Snapshot
      def initialize(entities : Array(Entity), contains : Array(Containment) = [] of Containment)
        @entities = entities.dup
        @contains = contains.dup
      end

      def entities : Array(Entity)
        @entities.dup
      end

      def contains : Array(Containment)
        @contains.dup
      end
    end

    # One source declaration's match, ambiguity or unmapped status in input order.
    record Mapping,
      source_id : String,
      source_name : String,
      source_kind : String,
      canonical : String,
      target_id : String? = nil,
      target_name : String? = nil,
      target_kind : String? = nil,
      status : String = "unmapped_source",
      basis : String = "direct",
      source_owner : String? = nil,
      target_owner : String? = nil do
      include JSON::Serializable
    end

    # `matched`     — exactly one compatible target for the canonical key
    # `ambiguous`   — more than one compatible target (needs a rename rule)
    # `unmapped_source` — no compatible target
    STATUSES = {"matched", "ambiguous", "unmapped_source"}

    # Kinds that may legitimately correspond to one another across languages.
    COMPATIBLE_KINDS = {
      function:  {"function", "method"},
      method:    {"method", "function"},
      class:     {"class", "module", "struct", "interface", "type", "namespace"},
      interface: {"interface", "module", "class", "type", "namespace"},
      type:      {"type", "class", "module", "struct", "alias", "interface", "namespace"},
      module:    {"module", "class", "namespace", "type"},
      namespace: {"namespace", "module", "class", "type"},
      alias:     {"alias", "type", "class", "struct"},
      variable:  {"variable", "const", "constant"},
    }

    extend self

    def mappings(source : Snapshot, target : Snapshot, rules : Rules::RuleSet) : Array(Mapping)
      normalizer = Rules::Normalizer.new(rules)
      index = Hash(String, Array(Entity)).new { |hash, key| hash[key] = [] of Entity }
      target.entities.each do |entity|
        index[normalizer.canonical(Rules::Normalizer::Side::Target, entity.display_name)] << entity
      end

      source_contains = build_owner_index(source)
      target_contains = build_owner_index(target)

      source.entities.map do |entity|
        name = entity.display_name
        canonical, basis = normalizer.canonical_with_basis(Rules::Normalizer::Side::Source, name)
        source_owner = owner_key(normalizer, rules.source, owner_of(entity, source_contains))
        target_owner = nil

        candidates, basis = resolve_candidates(index, canonical, entity, source_owner, basis, normalizer, rules, target_contains)

        status, match = classify(candidates)
        if match
          target_owner = owner_key(normalizer, rules.target, owner_of(match, target_contains))
          basis = "owner" if status == "matched" && source_owner && target_owner == source_owner
        end

        Mapping.new(
          source_id: entity.id,
          source_name: name,
          source_kind: entity.kind,
          canonical: canonical,
          target_id: match.try(&.id),
          target_name: match.try(&.display_name),
          target_kind: match.try(&.kind),
          status: status,
          basis: basis,
          source_owner: source_owner,
          target_owner: target_owner,
        )
      end
    end

    def compatible?(source_kind : String, target_kind : String) : Bool
      return true if source_kind == target_kind

      COMPATIBLE_KINDS[source_kind]?.try(&.includes?(target_kind)) || false
    end

    # Kinds eligible for the inherited/interface fallback. Restricted to
    # callables: they carry a signature for the arity guardrail, whereas
    # variables/consts have none and would collide on leaf name alone.
    def member_kind?(kind : String) : Bool
      kind.in?("method", "function")
    end

    # For the inherited fallback, require *both* sides to expose a signature
    # with the same arity. This keeps the fallback conservative (name + arity
    # only) and stops coincidental same-name matches.
    private def narrow_by_signature(candidates : Array(Entity), source : Entity) : Array(Entity)
      arity = param_count(source.signature)
      return [] of Entity unless arity

      candidates.select { |candidate| param_count(candidate.signature) == arity }
    end

    private def param_count(signature : String?) : Int32?
      return nil unless signature

      params, _ = PortDom.parse_signature(signature)
      params.size
    end

    # Applies kind compatibility, owner-aware filtering, the inherited-member
    # fallback, and the kind-aware tie-break, returning the surviving
    # candidates and the (possibly updated) basis.
    private def resolve_candidates(
      index : Hash(String, Array(Entity)),
      canonical : String,
      source : Entity,
      source_owner : String?,
      basis : String,
      normalizer : Rules::Normalizer,
      rules : Rules::RuleSet,
      target_contains : Hash(String, Set(String)),
    ) : Tuple(Array(Entity), String)
      source_kind = source.kind
      candidates = index[canonical]? || [] of Entity
      # Consolidation rules are explicit author intent and may intentionally
      # cross kinds (operator classes -> a dispatch method), so they bypass the
      # kind-compatibility filter.
      candidates = candidates.select { |candidate| compatible?(source_kind, candidate.kind) } unless basis == "consolidated"

      if rules.match_owner? && source_owner
        candidates = filter_by_owner(candidates, source_owner, normalizer, rules, target_contains)
      end

      if candidates.empty? && rules.match_inherited? && source_owner && member_kind?(source_kind)
        if relaxed = inherited_candidates(index, canonical, source, normalizer, rules, target_contains)
          candidates = relaxed
          basis = "member"
        end
      end

      candidates = narrow_by_exact_kind(candidates, source_kind) if candidates.size > 1 && basis != "member"
      {candidates, basis}
    end

    # Owner-aware matching: a known, conflicting owner is a non-match; an
    # unknown owner stays eligible, so missing owner data degrades to name-only
    # matching rather than dropping real matches.
    private def filter_by_owner(
      candidates : Array(Entity),
      source_owner : String,
      normalizer : Rules::Normalizer,
      rules : Rules::RuleSet,
      target_contains : Hash(String, Set(String)),
    ) : Array(Entity)
      candidates.select do |candidate|
        candidate_owner = owner_key(normalizer, rules.target, owner_of(candidate, target_contains))
        candidate_owner.nil? || candidate_owner == source_owner
      end
    end

    # Inherited/interface members: a base-type member corresponds to a target
    # member under a different (concrete) owner. Only returns candidates when
    # the canonical member is spread across *multiple* distinct target owners
    # (the interface signature) and arity agrees; a name under a single
    # unrelated owner is a coincidence, not an inherited member.
    private def inherited_candidates(
      index : Hash(String, Array(Entity)),
      canonical : String,
      source : Entity,
      normalizer : Rules::Normalizer,
      rules : Rules::RuleSet,
      target_contains : Hash(String, Set(String)),
    ) : Array(Entity)?
      relaxed = (index[canonical]? || [] of Entity).select { |candidate| compatible?(source.kind, candidate.kind) }
      relaxed = narrow_by_signature(relaxed, source)
      distinct_owners = relaxed.compact_map do |candidate|
        owner_key(normalizer, rules.target, owner_of(candidate, target_contains))
      end
      distinct_owners.uniq.size >= 2 ? relaxed : nil
    end

    private def narrow_by_exact_kind(candidates : Array(Entity), source_kind : String) : Array(Entity)
      exact_kind = candidates.select { |candidate| candidate.kind == source_kind }
      exact_kind.size == 1 ? exact_kind : candidates
    end

    # Resolved owner (package / module) key for every definition, keyed by
    # its opaque ID.
    def owners(snapshot : Snapshot, rules : Rules::RuleSet, side : Rules::Normalizer::Side) : Hash(String, String)
      normalizer = Rules::Normalizer.new(rules)
      contains = build_owner_index(snapshot)
      config = side.source? ? rules.source : rules.target
      result = {} of String => String
      snapshot.entities.each do |entity|
        key = owner_key(normalizer, config, owner_of(entity, contains))
        result[entity.id] = key if key
      end
      result
    end

    # Resolves a symbol's owner (package / module) for owner-aware matching:
    # the qualified-name owner part, the `contains` parent, or the enclosing
    # directory name (Java package leaf) as a final fallback.
    private def owner_of(
      entity : Entity,
      contains_index : Hash(String, Set(String)),
    ) : String?
      if qualified = entity.qualified_name
        if owner = owner_part(qualified)
          return owner
        end
      end

      parent = unique_parent(contains_index, entity.display_name)
      return parent if parent

      # Top-level class with no namespace in the facts: fall back to the
      # enclosing directory name, which carries the package / module leaf.
      File.dirname(entity.file).split('/').reject(&.empty?).last?
    rescue
      nil
    end

    private def owner_key(
      normalizer : Rules::Normalizer,
      config : Rules::Side,
      owner : String?,
    ) : String?
      return nil unless owner
      leaf = owner.split(/::|\./).reject(&.empty?).last?
      return nil unless leaf
      normalizer.resolve_alias(normalizer.key(normalizer.normalize(config, leaf)))
    end

    private def owner_part(qualified : String) : String?
      segments = qualified.split(/::|\./).reject(&.empty?)
      return nil if segments.size < 2
      segments[0...-1].join(".")
    end

    private def build_owner_index(snapshot : Snapshot) : Hash(String, Set(String))
      index = Hash(String, Set(String)).new { |hash, key| hash[key] = Set(String).new }
      snapshot.contains.each do |containment|
        index[containment.child] << containment.parent
        index[simple_name(containment.child)] << containment.parent
      end
      index
    end

    private def unique_parent(index : Hash(String, Set(String)), child : String) : String?
      parents = index[child]?
      return nil unless parents && parents.size == 1
      parents.first
    end

    private def simple_name(name : String) : String
      name.split(/::|\./).reject(&.empty?).last? || name
    end

    private def classify(candidates : Array(Entity)) : Tuple(String, Entity?)
      case candidates.size
      when 0 then {"unmapped_source", nil}
      when 1 then {"matched", candidates.first}
      else        {"ambiguous", nil}
      end
    end
  end
end
