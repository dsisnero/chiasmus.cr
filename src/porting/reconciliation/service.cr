require "./inventory_join"
require "./surface"

module Porting::Reconciliation
  enum ReportStatus
    Analyzed
    Partial
    NoEvidence
    Failed
  end

  enum DiagnosticCode
    NoSourceDefinitions
    DuplicateEntityID
    DuplicateMethodID
    UnknownSurfaceEntity
    MissingMethodSurface
    MissingSignature
    InvalidNormalization
    AmbiguousInventoryBinding
    MissingInventoryIdentity
    InvalidEntity
  end

  record Diagnostic, code : DiagnosticCode, side : Rules::Normalizer::Side? = nil, entity_id : String? = nil, message : String? = nil do
    include JSON::Serializable
  end

  # Read-only structural findings. A mapping or ledger decision does not
  # establish reviewed correspondence, verified evidence, or completion.
  class Report
    getter status : ReportStatus
    @divergences : Array(InventoryJoin::DivergenceRow)?

    def initialize(@status : ReportStatus, mappings : Array(Mapping),
                   surfaces : Array(Surface::SurfaceReport), divergences : Array(InventoryJoin::DivergenceRow)?,
                   diagnostics : Array(Diagnostic))
      @mappings = mappings.dup
      @surfaces = surfaces.dup
      @divergences = divergences.try(&.dup)
      @diagnostics = diagnostics.dup
    end

    def mappings : Array(Mapping)
      @mappings.dup
    end

    def surfaces : Array(Surface::SurfaceReport)
      @surfaces.dup
    end

    def divergences : Array(InventoryJoin::DivergenceRow)?
      @divergences.try(&.dup)
    end

    def diagnostics : Array(Diagnostic)
      @diagnostics.dup
    end
  end

  # Analyze caller-supplied snapshots without reading or editing project files.
  # A supplied typed method list is authoritative, including an empty parameter
  # list. When that list is omitted, callable surfaces use entity signatures;
  # absent or blank signatures then produce unmodeled findings.
  def self.reconcile(
    source : Snapshot,
    target : Snapshot,
    rules : Rules::RuleSet,
    inventory : Inventory::Snapshot? = nil,
    source_methods : Array(PortDom::MethodSurface)? = nil,
    target_methods : Array(PortDom::MethodSurface)? = nil,
    inventory_owners : Hash(String, String) = {} of String => String,
  ) : Report
    resolved_rules = copy_rules(rules)
    owners = inventory_owners.dup
    diagnostics = [] of Diagnostic
    source_side = Rules::Normalizer::Side::Source
    target_side = Rules::Normalizer::Side::Target
    [{source, source_side}, {target, target_side}].each do |snapshot, side|
      snapshot.entities.each do |entity|
        if entity.id.blank? || entity.kind.blank? || entity.display_name.blank?
          diagnostics << Diagnostic.new(DiagnosticCode::InvalidEntity, side, entity.id,
            "A declaration needs a nonblank ID, kind and display name")
        end
      end
    end
    unless diagnostics.empty?
      return Report.new(ReportStatus::Failed, [] of Mapping, [] of Surface::SurfaceReport, nil, diagnostics)
    end
    source_surfaces, source_unmodeled = method_inputs(source, source_methods, source_side, diagnostics)
    target_surfaces, target_unmodeled = method_inputs(target, target_methods, target_side, diagnostics)

    begin
      maps = mappings(source, target, resolved_rules)
      divergences = inventory.try { |snapshot| InventoryJoin.divergences(snapshot, maps, resolved_rules, target, owners) }
      divergences.try do |rows|
        rows.each do |row|
          if row.map_status == "ambiguous" && row.entity_id.nil?
            diagnostics << Diagnostic.new(DiagnosticCode::AmbiguousInventoryBinding, source_side, row.source_id,
              "Multiple source declarations match the inventory row; provide an exact ID, reviewed alias or owner")
          elsif row.map_status == "unresolved_identity"
            diagnostics << Diagnostic.new(DiagnosticCode::MissingInventoryIdentity, source_side, row.source_id,
              "No exact declaration ID, reviewed alias or explicit subject name identifies the inventory row")
          end
        end
      end
    rescue error : IndexError
      # Legacy prefix normalization can raise for unsupported input spellings.
      diagnostics << Diagnostic.new(DiagnosticCode::InvalidNormalization, message: error.message)
      return Report.new(ReportStatus::Failed, [] of Mapping, [] of Surface::SurfaceReport, nil, diagnostics)
    end
    surfaces = Surface.compare(source_surfaces, target_surfaces, maps, resolved_rules).map do |finding|
      target_unknown = finding.target_id.try { |id| target_unmodeled.includes?(id) }
      if source_unmodeled.includes?(finding.source_id) || target_unknown
        finding.copy_with(
          status: "surface_unmodeled",
          arity_match: false,
          return_type_match: false,
          details: "missing or conflicting method surface evidence",
        )
      else
        finding
      end
    end
    report(maps, surfaces, divergences, diagnostics)
  end

  # Compatibility entry point for legacy graph/ledger-based reports.
  def self.reconcile_legacy(
    source : Snapshot,
    target : Snapshot,
    rules : Rules::RuleSet,
    source_methods : Array(PortDom::MethodSurface),
    target_methods : Array(PortDom::MethodSurface),
    inventory : Array(Inventory::LegacyRow)? = nil,
  ) : Report
    maps = mappings(source, target, rules)
    surfaces = Surface.compare(source_methods, target_methods, maps, rules)
    divergences = inventory.try { |rows| InventoryJoin.divergences(rows, maps, rules) }
    report(maps, surfaces, divergences, [] of Diagnostic)
  end

  private def self.method_inputs(
    snapshot : Snapshot,
    methods : Array(PortDom::MethodSurface)?,
    side : Rules::Normalizer::Side,
    diagnostics : Array(Diagnostic),
  ) : Tuple(Array(PortDom::MethodSurface), Set(String))
    entities = snapshot.entities
    unmodeled = duplicate_entity_ids(entities, side, diagnostics)
    if methods
      callable_ids = entities.select { |entity| member_kind?(entity.kind) }.map(&.id).to_set
      methods = methods.map { |method| method.copy_with(params: method.params.dup) }
      Surface.duplicate_ids(methods).each do |id|
        diagnostics << Diagnostic.new(DiagnosticCode::DuplicateMethodID, side, id)
        unmodeled << id
      end
      methods.each do |method|
        id = method.symbol_id
        if !callable_ids.includes?(id) && unmodeled.add?(id)
          diagnostics << Diagnostic.new(DiagnosticCode::UnknownSurfaceEntity, side, id)
        end
      end
      supplied_ids = methods.map(&.symbol_id).to_set
      entities.each do |entity|
        id = entity.id
        next unless callable_ids.includes?(id)
        next if supplied_ids.includes?(id)
        next unless unmodeled.add?(id)

        diagnostics << Diagnostic.new(DiagnosticCode::MissingMethodSurface, side, id)
        methods << PortDom::MethodSurface.new(id, entity.name)
      end
    else
      methods = entities.compact_map do |entity|
        next unless member_kind?(entity.kind)

        signature = entity.signature
        if (!signature || signature.blank?) && unmodeled.add?(entity.id)
          diagnostics << Diagnostic.new(DiagnosticCode::MissingSignature, side, entity.id)
        end
        params, return_type = PortDom.parse_signature(signature)
        PortDom::MethodSurface.new(entity.id, entity.name, params, return_type)
      end
    end
    {methods, unmodeled}
  end

  private def self.duplicate_entity_ids(entities : Array(Entity), side : Rules::Normalizer::Side, diagnostics : Array(Diagnostic)) : Set(String)
    ids = Set(String).new
    duplicates = Set(String).new
    entities.each do |entity|
      next if ids.add?(entity.id)
      next unless duplicates.add?(entity.id)

      diagnostics << Diagnostic.new(DiagnosticCode::DuplicateEntityID, side, entity.id)
    end
    duplicates
  end

  private def self.copy_rules(rules : Rules::RuleSet) : Rules::RuleSet
    rules.source = copy_side(rules.source)
    rules.target = copy_side(rules.target)
    rules.renames = rules.renames.dup
    rules.consolidate = rules.consolidate.dup
    rules.owner_aliases = rules.owner_aliases.dup
    rules
  end

  private def self.copy_side(side : Rules::Side) : Rules::Side
    side.strip_namespace = side.strip_namespace.dup
    side.strip_prefix = side.strip_prefix.dup
    side.type_map = side.type_map.dup
    side
  end

  private def self.report(
    maps : Array(Mapping),
    surfaces : Array(Surface::SurfaceReport),
    divergences : Array(InventoryJoin::DivergenceRow)?,
    diagnostics : Array(Diagnostic),
  ) : Report
    status = if maps.empty?
               diagnostics << Diagnostic.new(DiagnosticCode::NoSourceDefinitions)
               ReportStatus::NoEvidence
             elsif diagnostics.empty?
               ReportStatus::Analyzed
             else
               ReportStatus::Partial
             end
    Report.new(status, maps, surfaces, divergences, diagnostics)
  end
end
