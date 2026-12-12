require "../inventory"
require "./reconcile"

module Porting::Reconciliation::InventoryJoin
  extend self

  record DivergenceRow,
    source_id : String,
    kind : String,
    inventory_status : String,
    map_status : String,
    divergence : String,
    target_name : String,
    entity_id : String? = nil,
    target_id : String? = nil,
    target_file : String? = nil,
    target_owner : String? = nil,
    basis : String = "-" do
    include JSON::Serializable
  end

  # Match exact declaration IDs and reviewed aliases before comparing names.
  # An optional owner is keyed by the canonical inventory ID. Reference roles
  # such as implementation and test are retained in the inventory itself.
  def divergences(
    inventory : Inventory::Snapshot,
    mappings : Array(Mapping),
    rules : Rules::RuleSet,
    target : Snapshot,
    source_owners : Hash(String, String) = {} of String => String,
  ) : Array(DivergenceRow)
    join = Join.new(mappings, rules)
    exact = candidate_index
    aliased = candidate_index
    mappings.each do |mapping|
      if row = inventory.resolve?(mapping.source_id)
        index = row.id == mapping.source_id ? exact : aliased
        index[row.id] << mapping
      end
    end
    target_paths = target.entities.to_h { |entity| {entity.id, entity.file} }

    inventory.map do |row|
      candidates = exact[row.id]? || aliased[row.id]?
      identity_bound = !candidates.nil?
      if !identity_bound && row.subject.name.nil?
        next DivergenceRow.new(row.id, row.subject.kind, row.decision.recorded_status, "unresolved_identity", "-", "-")
      end
      unless candidates
        candidates = join.candidates(row.subject.name, strict_owner: true) do
          source_owners[row.id]?.try { |name| join.owner_key(name, resolve_alias: true) }
        end
      end
      join.divergence(row.id, row.subject.kind, row.decision.recorded_status, candidates, strict_fallback: !identity_bound) do |id|
        target_paths[id]?
      end
    end
  end

  # Preserve the legacy inventory's historical ID and target path projection.
  def divergences(inventory : Array(Inventory::LegacyRow), mappings : Array(Mapping), rules : Rules::RuleSet) : Array(DivergenceRow)
    join = Join.new(mappings, rules)
    inventory.map do |row|
      candidates = join.candidates(row.source_name) do
        owner = row.source_file.try { |file| File.dirname(file).split('/').reject(&.empty?).last? }
        owner.try { |name| join.owner_key(name) }
      end
      join.divergence(row.source_id, row.kind, row.status, candidates) do |id|
        id.split("::").first
      end
    end
  end

  def kind_compatible?(inventory_kind : String, fact_kind : String) : Bool
    return true if inventory_kind == fact_kind

    case inventory_kind
    when "const"     then ["variable", "const", "constant"].includes?(fact_kind)
    when "enum"      then ["class", "type", "interface", "module"].includes?(fact_kind)
    when "class"     then ["class", "module", "struct", "interface"].includes?(fact_kind)
    when "interface" then ["interface", "module", "class"].includes?(fact_kind)
    when "method"    then ["method", "function"].includes?(fact_kind)
    else                  false
    end
  end

  private def candidate_index : Hash(String, Array(Mapping))
    Hash(String, Array(Mapping)).new { |hash, key| hash[key] = [] of Mapping }
  end

  private class Join
    def initialize(mappings : Array(Mapping), @rules : Rules::RuleSet)
      @normalizer = Rules::Normalizer.new(@rules)
      @by_name = Hash(String, Array(Mapping)).new { |hash, key| hash[key] = [] of Mapping }
      @by_canonical = Hash(String, Array(Mapping)).new { |hash, key| hash[key] = [] of Mapping }
      mappings.each do |mapping|
        @by_name[mapping.source_name] << mapping
        @by_canonical[mapping.canonical] << mapping
      end
    end

    def owner_key(name : String, resolve_alias : Bool = false) : String
      key = @normalizer.key(@normalizer.normalize(@rules.source, name))
      resolve_alias ? @normalizer.resolve_alias(key) : key
    end

    def candidates(name : String?, strict_owner : Bool = false, & : -> String?) : Array(Mapping)
      return [] of Mapping unless name
      if exact = @by_name[name]?
        return exact unless strict_owner

        owner = yield
        return exact.select { |mapping| owner.nil? || mapping.source_owner.nil? || mapping.source_owner == owner }
      end

      canonical = @normalizer.canonical(Rules::Normalizer::Side::Source, name)
      owner = yield
      (@by_canonical[canonical]? || [] of Mapping).select do |mapping|
        owner.nil? || mapping.source_owner.nil? || mapping.source_owner == owner
      end
    end

    def divergence(id : String, kind : String, status : String, candidates : Array(Mapping), strict_fallback : Bool = false, &target_path : String -> String?) : DivergenceRow
      compatible = candidates.select { |mapping| InventoryJoin.kind_compatible?(kind, mapping.source_kind) }
      if strict_fallback && compatible.size > 1
        return DivergenceRow.new(id, kind, status, "ambiguous", "-", "-")
      end
      matched = compatible.find(&.status.==("matched"))
      map_status = best_status(compatible, matched)
      linked = matched || compatible.first?
      target_id = linked.try(&.target_id)
      DivergenceRow.new(
        source_id: id,
        kind: kind,
        inventory_status: status,
        map_status: map_status,
        divergence: divergence_for(status, map_status),
        target_name: matched.try(&.target_name) || "-",
        entity_id: linked.try(&.source_id),
        target_id: target_id,
        target_file: target_id.try { |value| target_path.call(value) },
        target_owner: linked.try(&.target_owner),
        basis: linked.try(&.basis) || "-",
      )
    end

    private def best_status(candidates : Array(Mapping), matched : Mapping?) : String
      return "no_facts" if candidates.empty?
      return "matched" if matched
      return "ambiguous" if candidates.any?(&.status.==("ambiguous"))

      "unmapped"
    end

    private def divergence_for(inventory_status : String, map_status : String) : String
      if inventory_status == "missing" && map_status == "matched"
        "falsely_missing"
      elsif inventory_status == "ported" && map_status.in?("unmapped", "no_facts")
        "falsely_ported"
      else
        "-"
      end
    end
  end
end
