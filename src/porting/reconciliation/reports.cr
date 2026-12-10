require "./service"
require "./port_concepts"

# Byte-compatible projections for existing reconciliation commands.
module Porting::Reconciliation::Reports
  extend self

  # The caller chooses where to write each compatibility artifact.
  def render_bundle(
    source : Snapshot,
    target : Snapshot,
    report : Report,
    rules : Rules::RuleSet,
    rules_path : String?,
    source_typed : PortConcepts::TypedIndex,
    target_typed : PortConcepts::TypedIndex,
    & : String, Proc(IO, Nil) ->
  ) : Nil
    mappings = report.mappings
    surfaces = report.surfaces
    divergences = report.divergences
    yield "maps.tsv", ->(output : IO) { render_maps(output, mappings, rules_path) }
    yield "surfaces.tsv", ->(output : IO) { render_surfaces(output, surfaces) }
    yield "maps.pl", ->(output : IO) { render_maps_prolog(output, source, target, mappings, divergences, rules, surfaces) }
    yield "port-concepts.jsonl", ->(output : IO) { PortConcepts.render(output, mappings, source, target, rules, source_typed, target_typed) }
    if rows = divergences
      yield "divergences.tsv", ->(output : IO) { render_divergences(output, rows) }
    end
  end

  def render_maps(output : IO, mappings : Array(Mapping), rules_path : String?) : Nil
    counts = Hash(String, Int32).new(0)
    mappings.each { |mapping| counts[mapping.status] += 1 }

    evidence = mappings.empty? ? " evidence=no_source_definitions" : ""
    output.puts "# rules=#{rules_path || "-"}"
    output.puts "# total=#{mappings.size} matched=#{counts["matched"]} ambiguous=#{counts["ambiguous"]} unmapped=#{counts["unmapped_source"]}#{evidence}"
    output.puts "source_id\tsource_name\tsource_kind\tsource_owner\tcanonical\ttarget_id\ttarget_name\ttarget_kind\ttarget_owner\tstatus\tbasis"
    mappings.each do |mapping|
      output.puts [
        mapping.source_id,
        mapping.source_name,
        mapping.source_kind,
        mapping.source_owner || "-",
        mapping.canonical,
        mapping.target_id || "-",
        mapping.target_name || "-",
        mapping.target_kind || "-",
        mapping.target_owner || "-",
        mapping.status,
        mapping.basis,
      ].join('\t')
    end
  end

  def render_divergences(output : IO, rows : Array(InventoryJoin::DivergenceRow)) : Nil
    falsely_missing = rows.count { |row| row.divergence == "falsely_missing" }
    falsely_ported = rows.count { |row| row.divergence == "falsely_ported" }

    output.puts "# falsely_missing=#{falsely_missing} falsely_ported=#{falsely_ported} total=#{rows.size}"
    output.puts "source_id\tkind\tinventory_status\tmap_status\tdivergence\ttarget_name\ttarget_id\ttarget_file\ttarget_owner\tbasis"
    rows.each do |row|
      output.puts [
        row.source_id,
        row.kind,
        row.inventory_status,
        row.map_status,
        row.divergence,
        row.target_name,
        row.target_id || "-",
        row.target_file || "-",
        row.target_owner || "-",
        row.basis,
      ].join('\t')
    end
  end

  def render_surfaces(output : IO, reports : Array(Surface::SurfaceReport)) : Nil
    counts = Hash(String, Int32).new(0)
    reports.each { |report| counts[report.status] += 1 }

    output.puts "# surface_match=#{counts["surface_match"]} surface_mismatch=#{counts["surface_mismatch"]} surface_unmodeled=#{counts["surface_unmodeled"]} total=#{reports.size}"
    output.puts "source_id\ttarget_id\tstatus\tsource_arity\ttarget_arity\tsource_return\ttarget_return\treturn_match\tdetails"
    reports.each do |report|
      output.puts [
        report.source_id,
        report.target_id || "-",
        report.status,
        report.source_arity.to_s,
        report.target_arity.to_s,
        report.source_return || "-",
        report.target_return || "-",
        report.return_type_match.to_s,
        report.details,
      ].join('\t')
    end
  end

  # Legacy structural-query policy, preserved for existing Prolog consumers.
  MAPS_QUERY_RULES = <<-PROLOG
  % --- chiasmus parity query rules -------------------------------------------
  maps_to_matched(Id) :- maps_to(Id, Target), Target \\= none.
  inventory_matched(Id) :- inventory_entity(Id, Entity), map_status(Entity, matched).
  inventory_unmapped(Id) :- inventory_entity(Id, Entity), map_status(Entity, unmapped_source),
      \\+ inventory_matched(Id).
  falsely_missing(Id) :- inventory_item(Id, _, missing, _, _), inventory_matched(Id).
  falsely_ported(Id) :- inventory_item(Id, _, ported, _, _),
      ( \\+ inventory_entity(Id, _) ; inventory_unmapped(Id) ).
  unmapped_source(Id) :- source_entity(Id), \\+ maps_to(Id, _).
  renamed_but_present(S, T) :- maps_to(S, T), T \\= none,
      entity(S, _, NS, _, _), entity(T, _, NT, _, _), NS \\= NT.
  surface_drift(Entity) :- surface_status(Entity, surface_mismatch).
  surface_ok(Id) :- \\+ (inventory_entity(Id, Entity), surface_drift(Entity)).
  % Structural completion gate, foldable with chiasmus-complete.
  complete(Id) :- inventory_item(Id, _, ported, _, _), inventory_matched(Id), surface_ok(Id).
  incomplete(Id) :- inventory_item(Id, _, Status, _, _),
      Status \\= skipped, Status \\= intentional_divergence, \\+ complete(Id).
  % --- end query rules -------------------------------------------------------
  PROLOG

  def render_maps_prolog(
    output : IO,
    source : Snapshot,
    target : Snapshot,
    mappings : Array(Mapping),
    divergences : Array(InventoryJoin::DivergenceRow)?,
    rules : Rules::RuleSet,
    surfaces : Array(Surface::SurfaceReport),
  ) : Nil
    normalizer = Rules::Normalizer.new(rules)
    source_lang = rules.source_language.empty? ? "source" : rules.source_language
    target_lang = rules.target_language.empty? ? "target" : rules.target_language

    output.puts "% maps-prolog generated by chiasmus-parity"
    output.puts "% source_language=#{source_lang} target_language=#{target_lang}"
    output.puts

    source_owners = Reconciliation.owners(source, rules, Rules::Normalizer::Side::Source)
    target_owners = Reconciliation.owners(target, rules, Rules::Normalizer::Side::Target)

    source_entities = source.entities
    target_entities = target.entities

    source_entities.each do |entity|
      id = entity.id
      output.puts "entity(#{atom(id)}, #{atom(entity.kind)}, #{atom(entity.display_name)}, #{atom(source_owners[id]? || "none")}, #{source_lang})."
    end
    target_entities.each do |entity|
      id = entity.id
      output.puts "entity(#{atom(id)}, #{atom(entity.kind)}, #{atom(entity.display_name)}, #{atom(target_owners[id]? || "none")}, #{target_lang})."
    end

    source_entities.each do |entity|
      id = entity.id
      output.puts "normalized(#{atom(id)}, #{atom(normalizer.canonical(Rules::Normalizer::Side::Source, entity.display_name))})."
    end
    target_entities.each do |entity|
      id = entity.id
      output.puts "normalized(#{atom(id)}, #{atom(normalizer.canonical(Rules::Normalizer::Side::Target, entity.display_name))})."
    end

    source_entities.each { |entity| output.puts "source_entity(#{atom(entity.id)})." }
    target_entities.each { |entity| output.puts "target_entity(#{atom(entity.id)})." }

    mappings.each do |mapping|
      target_id = mapping.target_id
      output.puts "maps_to(#{atom(mapping.source_id)}, #{target_id ? atom(target_id) : "none"})."
    end
    mappings.each do |mapping|
      output.puts "map_status(#{atom(mapping.source_id)}, #{atom(mapping.status)})."
    end

    surfaces.each do |report|
      output.puts "surface_status(#{atom(report.source_id)}, #{atom(report.status)})."
    end

    rules.renames.each { |rename| output.puts "rename(#{atom(rename.source)}, #{atom(rename.target)})." }
    rules.consolidate.each { |rule| output.puts "consolidate(#{atom(rule.source)}, #{atom(rule.target)})." }
    rules.owner_aliases.each { |alias_rule| output.puts "owner_alias(#{atom(alias_rule.source)}, #{atom(alias_rule.target)})." }

    emit_members(output, source)
    emit_members(output, target)

    if rows = divergences
      rows.each do |row|
        output.puts "inventory_item(#{atom(row.source_id)}, #{atom(row.kind)}, #{atom(row.inventory_status)}, -, -)."
      end
      rows.each do |row|
        entity_id = row.entity_id
        output.puts "inventory_entity(#{atom(row.source_id)}, #{atom(entity_id)})." if entity_id
      end
      rows.each do |row|
        output.puts "divergence(#{atom(row.source_id)}, #{atom(row.divergence)}, #{atom(row.target_name)})." unless row.divergence == "-"
      end
    end

    output.puts
    output.puts MAPS_QUERY_RULES
  end

  private def emit_members(output : IO, snapshot : Snapshot) : Nil
    snapshot.contains.each do |fact|
      output.puts "member(#{atom(fact.parent)}, #{atom(fact.child)}, member)."
    end
  end

  private def atom(value : String) : String
    return value if value.matches?(/^[a-z][a-z0-9_]*$/)

    "'#{value.gsub("'", "''")}'"
  end
end
