require "./dependencies"
require "./assessments"

module Porting::Planning
  # Deliver one read-only plan through a buffered channel. Planning uses only
  # the captured inputs, so independent calls can share them across fibers.
  def self.plan(inputs : Inputs) : Channel(Proposal)
    answer = Channel(Proposal).new(1)
    spawn deliver(inputs, answer)
    answer
  end

  private def self.deliver(inputs : Inputs, answer : Channel(Proposal)) : Nil
    answer.send(Planner.new(inputs).plan)
  ensure
    answer.close
  end

  private class Structure
    @by_source : Hash(String, Array(Reconciliation::Mapping))
    @by_alias : Hash(String, Array(Reconciliation::Mapping))
    @by_inventory : Hash(String, Array(Reconciliation::InventoryJoin::DivergenceRow))
    @surfaces : Hash(String, Array(Surface::SurfaceReport))
    @source_diagnostics : Hash(String?, Array(Reconciliation::Diagnostic))
    @target_diagnostics : Hash(String?, Array(Reconciliation::Diagnostic))

    private record Finding, mapping : Reconciliation::Mapping?, surface : Surface::SurfaceReport?,
      diagnostics : Array(Diagnostic)

    def initialize(report : Reconciliation::Report?, @identities : Identities)
      mappings = report.try(&.mappings) || [] of Reconciliation::Mapping
      @by_source = mappings.group_by(&.source_id)
      @by_alias = index_aliases(@identities, mappings)
      @by_inventory = report.try(&.divergences).try(&.group_by(&.source_id)) ||
                      {} of String => Array(Reconciliation::InventoryJoin::DivergenceRow)
      @surfaces = (report.try(&.surfaces) || [] of Surface::SurfaceReport).group_by(&.source_id)
      diagnostics = report.try(&.diagnostics) || [] of Reconciliation::Diagnostic
      @source_diagnostics = diagnostics.select(&.side.try(&.source?)).group_by(&.entity_id)
      @target_diagnostics = diagnostics.select(&.side.try(&.target?)).group_by(&.entity_id)
    end

    def for_row(row : Inventory::Row) : Finding
      mappings = mappings_for(row.id)
      mapping = mappings.first?
      unless mapping
        return Finding.new(nil, nil, [Diagnostic.new(DiagnosticCode::MissingMapping, "Reconciliation supplies no mapping for this ID", row.id)])
      end
      mapping_diagnostics = diagnostics_for(mapping)
      if mappings.size > 1 || mapping.status == "ambiguous" || mapping_diagnostics.any?(&.code.duplicate_entity_id?)
        return Finding.new(nil, nil, [Diagnostic.new(DiagnosticCode::AmbiguousMapping, "Structural correspondence is ambiguous", row.id)])
      end
      unless valid_mapping?(mapping)
        return Finding.new(nil, nil, [Diagnostic.new(DiagnosticCode::UnsupportedMapping, "Unrecognized or invalid structural mapping", row.id)])
      end

      surfaces = @surfaces[mapping.source_id]? || [] of Surface::SurfaceReport
      surface = surfaces.first? if surfaces.size == 1
      Finding.new(mapping, surface, surface_diagnostics(row, mapping, surfaces, surface, mapping_diagnostics))
    end

    private def surface_diagnostics(row : Inventory::Row, mapping : Reconciliation::Mapping,
                                    surfaces : Array(Surface::SurfaceReport), surface : Surface::SurfaceReport?,
                                    diagnostics : Array(Reconciliation::Diagnostic)) : Array(Diagnostic)
      if surfaces.size > 1 || diagnostics.any? { |item| unmodeled?(item.code) } || (surface && !valid_surface?(mapping, surface))
        [Diagnostic.new(DiagnosticCode::UnmodeledSurface, "Structural surface is conflicting or unmodeled", row.id)]
      elsif surface.nil? && mapping.source_kind.in?("method", "function")
        [Diagnostic.new(DiagnosticCode::MissingSurface, "Reconciliation supplies no callable surface", row.id)]
      else
        [] of Diagnostic
      end
    end

    private def diagnostics_for(mapping : Reconciliation::Mapping) : Array(Reconciliation::Diagnostic)
      source = @source_diagnostics[mapping.source_id]? || [] of Reconciliation::Diagnostic
      target = @target_diagnostics[mapping.target_id]? || [] of Reconciliation::Diagnostic
      source + target
    end

    private def unmodeled?(code : Reconciliation::DiagnosticCode) : Bool
      code.in?(Reconciliation::DiagnosticCode::DuplicateMethodID, Reconciliation::DiagnosticCode::UnknownSurfaceEntity,
        Reconciliation::DiagnosticCode::MissingMethodSurface, Reconciliation::DiagnosticCode::MissingSignature)
    end

    private def valid_mapping?(mapping : Reconciliation::Mapping) : Bool
      return false unless Reconciliation::STATUSES.includes?(mapping.status)

      if mapping.status == "matched"
        mapping.target_id.try { |id| !id.blank? } == true
      else
        mapping.target_id.nil?
      end
    end

    private def valid_surface?(mapping : Reconciliation::Mapping, surface : Surface::SurfaceReport) : Bool
      surface.target_id == mapping.target_id && surface.status.in?("surface_match", "surface_mismatch")
    end

    private def index_aliases(identities : Identities, mappings : Array(Reconciliation::Mapping)) : Hash(String, Array(Reconciliation::Mapping))
      index = Hash(String, Array(Reconciliation::Mapping)).new { |hash, id| hash[id] = [] of Reconciliation::Mapping }
      mappings.each do |mapping|
        if (id = identities.canonical_id?(mapping.source_id)) && id != mapping.source_id
          index[id] << mapping
        end
      end
      index
    end

    private def mappings_for(id : String) : Array(Reconciliation::Mapping)
      exact_or_alias = @by_source[id]? || @by_alias[id]?
      return exact_or_alias if exact_or_alias

      joined = @by_inventory[id]?.try do |rows|
        rows.flat_map do |row|
          matches = row.entity_id.try do |entity|
            @by_source[entity]? unless @identities.historical?(entity)
          end
          matches || [] of Reconciliation::Mapping
        end
      end
      joined || [] of Reconciliation::Mapping
    end
  end

  private class Planner
    def initialize(@inputs : Inputs)
      @identities = Identities.new(@inputs, @inputs.reconciliation)
      @dependencies = Dependencies.new(@inputs, @identities)
      @assessment_index = Assessments.new(@inputs)
      @structure = Structure.new(@inputs.reconciliation, @identities)
    end

    def plan : Proposal
      if @inputs.version != Inputs::VERSION
        return Proposal.new(@inputs, [] of Unit, [Diagnostic.new(DiagnosticCode::UnsupportedVersion,
          "Unsupported planning input version #{@inputs.version}")], [] of Array(String))
      end

      blockers = input_blockers
      diagnostics = blockers + @dependencies.diagnostics
      scope = resolve_scope(diagnostics)
      check_assessment_ids(diagnostics)
      satisfied = satisfied_ids
      cycles = @dependencies.cycles(scope, satisfied)
      cyclic_members = cycles.flat_map { |cycle| cycle.map { |id| {id, cycle} } }.to_h
      units = scope.compact_map do |id|
        @inputs.exact_row?(id).try do |row|
          next if row.decision.recorded_status.in?("skipped", "intentional_divergence")

          build_unit(row, satisfied, blockers, cyclic_members[id]?)
        end
      end
      units.sort_by! { |unit| order_key(unit) }
      Proposal.new(@inputs, units, diagnostics.uniq!(&.to_json).sort_by!(&.to_json), cycles)
    end

    private def input_blockers : Array(Diagnostic)
      issues = [] of Diagnostic
      unless effective_baseline?
        issues << Diagnostic.new(DiagnosticCode::MissingBaseline, "Inventory lacks an effective source baseline")
      end
      if report = @inputs.reconciliation
        unless report.status.in?(Reconciliation::ReportStatus::Analyzed, Reconciliation::ReportStatus::Partial)
          issues << Diagnostic.new(DiagnosticCode::UnusableReconciliation, "The reconciliation report has no usable structural analysis")
        end
      else
        issues << Diagnostic.new(DiagnosticCode::MissingReconciliation, "No reconciliation report was supplied")
      end
      if @dependencies.invalid_dependent?
        issues << Diagnostic.new(DiagnosticCode::UnresolvedDependent, "A required dependency has an unresolved dependent identity")
      end
      issues
    end

    private def resolve_scope(diagnostics : Array(Diagnostic)) : Array(String)
      @inputs.scope.compact_map do |id|
        resolved, diagnostic = @identities.resolve(id)
        diagnostics << diagnostic if diagnostic
        resolved
      end.uniq!.sort!
    end

    private def check_assessment_ids(diagnostics : Array(Diagnostic)) : Nil
      ids = @inputs.assessments.map(&.id).concat(@inputs.policies.keys).uniq!.sort!
      ids.each do |id|
        next if @inputs.exact_row?(id)

        diagnostic = @identities.resolve(id)[1]
        if diagnostic && !diagnostic.code.reviewed_alias?
          diagnostics << diagnostic
        else
          diagnostics << Diagnostic.new(DiagnosticCode::UnknownIdentity, "Assessment or policy must use an exact active ID", id)
        end
      end
    end

    private def effective_baseline? : Bool
      @inputs.baseline.try { |baseline| !baseline.source_revision.presence.nil? || !baseline.source_manifest_sha256.nil? } || false
    end

    private def satisfied_ids : Set(String)
      return Set(String).new unless effective_baseline?

      @inputs.rows.compact_map do |row|
        row.id if !@identities.conflicting_retirement(row.id) && @assessment_index.for_id(row.id).satisfied?
      end.to_set
    end

    private def build_unit(row : Inventory::Row, satisfied : Set(String), blockers : Array(Diagnostic), cycle : Array(String)?) : Unit
      id = row.id
      assessment = @assessment_index.for_id(id)
      structure = @structure.for_row(row)
      prerequisites = @dependencies.prerequisites(id)
      issues = blockers + structure.diagnostics + @dependencies.issues(id)
      assessment.issue.try { |issue| issues << issue }
      if conflict = @identities.conflicting_retirement(id)
        issues << conflict
      end
      unless satisfied.includes?(id)
        issues.concat(prerequisite_issues(id, prerequisites, satisfied, cycle))
      end
      state = unit_state(satisfied.includes?(id), issues)
      structural = @dependencies.structural_report(id, row.subject.kind)
      reasons = explanations(structural, assessment.assessment, structure.mapping, structure.surface, prerequisites, state)
      Unit.new(id, state, row.decision.recorded_status, structural.priority_score, assessment.assessment,
        structure.mapping, structure.surface, reasons, prerequisites, issues.uniq!(&.to_json).sort_by!(&.to_json))
    end

    private def unit_state(satisfied : Bool, issues : Array(Diagnostic)) : State
      return State::Satisfied if satisfied
      return State::Blocked unless issues.empty?

      State::Ready
    end

    private def prerequisite_issues(id : String, prerequisites : Array(String), satisfied : Set(String), cycle : Array(String)?) : Array(Diagnostic)
      issues = prerequisites.reject { |prerequisite| satisfied.includes?(prerequisite) }.map do |prerequisite|
        Diagnostic.new(DiagnosticCode::UnfinishedPrerequisite, "Required prerequisite has no satisfied current assessment", id, [prerequisite])
      end
      issues << Diagnostic.new(DiagnosticCode::DependencyCycle, "Unfinished required dependency cycle", id, cycle) if cycle
      issues
    end

    private def order_key(unit : Unit) : Tuple(Int32, Int32, Int32, String)
      {unit.state.value, -unmet_count(unit.assessment), -unit.priority_score, unit.id}
    end

    private def unmet_count(assessment : Completion::Assessment?) : Int32
      assessment.try(&.findings.reject(&.status.satisfied?).map(&.criterion).uniq!.size) || 0
    end

    private def explanations(structural : Heuristics::Report, assessment : Completion::Assessment?,
                             mapping : Reconciliation::Mapping?, surface : Surface::SurfaceReport?,
                             prerequisites : Array(String), state : State) : Array(String)
      reasons = ["#{unmet_count(assessment)} unmet assessed criteria"]
      reasons << "Current M8 assessment has satisfied criteria and evidence" if state.satisfied?
      reasons << "Structural mapping #{mapping.status} via #{mapping.basis}" if mapping
      reasons << "Structural surface #{surface.status}" if surface
      reasons << "#{prerequisites.size} required prerequisites" unless prerequisites.empty?
      reasons << "Structural priority #{structural.priority_score} from #{structural.caller_count} dependents and impact radius #{structural.impact_count}"
      reasons
    end
  end
end
