require "./models"
require "./heuristics"

module Porting::Planning
  # A local planning index. Names can explain ambiguity, but only exact IDs
  # and reviewed, nonretired aliases can resolve.
  private class Identities
    @retirements : Hash(String, Array(Migration::RetiredIdentity))

    def initialize(@inputs : Inputs, report : Reconciliation::Report?)
      @retirements = @inputs.retirements.group_by(&.id)
      @named_ids = Hash(String, Set(String)).new { |hash, name| hash[name] = Set(String).new }
      report.try(&.mappings).try &.each do |mapping|
        if id = canonical_id?(mapping.source_id)
          @named_ids[mapping.source_name] << id
        end
      end
    end

    def canonical_id?(id : String) : String?
      return id if @inputs.exact_row?(id)
      return if @retirements.has_key?(id)

      @inputs.resolved_row?(id).try(&.id)
    end

    def resolve(id : String) : Tuple(String?, Diagnostic?)
      if @inputs.exact_row?(id)
        return {id, conflicting_retirement(id)}
      end
      if retirements = @retirements[id]?
        replacements = retirements.compact_map(&.replacement_id).uniq!.sort!
        return {nil, Diagnostic.new(DiagnosticCode::RetiredIdentity, "Historical identity cannot select active work", id, replacements)}
      end
      if resolved = @inputs.resolved_row?(id)
        return {resolved.id, Diagnostic.new(DiagnosticCode::ReviewedAlias, "Resolved a reviewed alias", id, [resolved.id])}
      end
      candidates = @named_ids[id]?.try(&.to_a.sort!)
      if candidates && candidates.size > 1
        return {nil, Diagnostic.new(DiagnosticCode::AmbiguousIdentity, "Name matches multiple active exact IDs", id, candidates)}
      end
      {nil, Diagnostic.new(DiagnosticCode::UnknownIdentity, "No exact active ID or reviewed alias", id)}
    end

    def historical?(id : String) : Bool
      @retirements.has_key?(id) && @inputs.exact_row?(id).nil?
    end

    def conflicting_retirement(id : String) : Diagnostic?
      if @retirements.has_key?(id)
        Diagnostic.new(DiagnosticCode::ConflictingRetirement, "The retirement list conflicts with an exact active ID", id)
      end
    end
  end

  private class Dependencies
    getter? invalid_dependent = false
    getter diagnostics = [] of Diagnostic
    getter forward : Hash(String, Set(String))
    getter reverse : Hash(String, Set(String))

    def initialize(inputs : Inputs, identities : Identities)
      @issues = Hash(String, Array(Diagnostic)).new { |hash, id| hash[id] = [] of Diagnostic }
      pairs = inputs.dependencies.compact_map { |edge| resolve(edge, identities) }
      @forward = Heuristics.adjacency(pairs, forward: true)
      @reverse = Heuristics.adjacency(pairs, forward: false)
    end

    def prerequisites(id : String) : Array(String)
      @forward[id]?.try(&.to_a.sort!) || [] of String
    end

    def issues(id : String) : Array(Diagnostic)
      @issues[id]?.try(&.dup) || [] of Diagnostic
    end

    # Two iterative DFS passes identify SCCs without recursion proportional to
    # the chain length. Remove satisfied vertices first, then restrict work to
    # the prerequisite closure of the requested scope.
    def cycles(scope : Array(String), satisfied : Set(String)) : Array(Array(String))
      graph = unsatisfied_graph(satisfied)
      reachable = Heuristics.reachable_from_roots(graph, scope.reject { |id| satisfied.includes?(id) })
      reverse_graph = reversed_subgraph(graph, reachable)
      components(finish_order(graph, reachable), reverse_graph).select do |component|
        component.size > 1 || graph[component.first]?.try(&.includes?(component.first))
      end.sort!
    end

    def structural_report(id : String, kind : String) : Heuristics::Report
      prerequisites = @forward[id]? || Set(String).new
      dependents = @reverse[id]? || Set(String).new
      metrics = Heuristics::Metrics.new(id, "", kind, true, false, false,
        dependents.size, prerequisites.size, Heuristics.reverse_reach_count(@reverse, id), (prerequisites | dependents).size)
      Heuristics.report(metrics)
    end

    private def resolve(edge : Dependency, identities : Identities) : Tuple(String, String)?
      dependent, dependent_info = identities.resolve(edge.dependent_id)
      @diagnostics << dependent_info if dependent_info
      unless dependent
        @invalid_dependent = true
        return
      end
      prerequisite, prerequisite_info = identities.resolve(edge.prerequisite_id)
      @diagnostics << prerequisite_info if prerequisite_info
      if prerequisite_info && !prerequisite_info.code.reviewed_alias?
        @issues[dependent] << prerequisite_info
      end
      {dependent, prerequisite} if prerequisite
    end

    private def unsatisfied_graph(satisfied : Set(String)) : Hash(String, Set(String))
      graph = {} of String => Set(String)
      @forward.each do |dependent, prerequisites|
        next if satisfied.includes?(dependent)

        graph[dependent] = prerequisites - satisfied
      end
      graph
    end

    private def reversed_subgraph(graph : Hash(String, Set(String)), vertices : Set(String)) : Hash(String, Set(String))
      pairs = vertices.flat_map do |dependent|
        graph[dependent]?.try(&.map { |prerequisite| {dependent, prerequisite} }) || [] of Tuple(String, String)
      end
      Heuristics.adjacency(pairs, forward: false)
    end

    private def finish_order(graph : Hash(String, Set(String)), vertices : Set(String)) : Array(String)
      seen = Set(String).new
      finished = [] of String
      vertices.each do |vertex|
        next if seen.includes?(vertex)

        stack = [{vertex, false}]
        until stack.empty?
          id, expanded = stack.pop
          if expanded
            finished << id
          elsif seen.add?(id)
            stack << {id, true}
            graph[id]?.try(&.each { |child| stack << {child, false} })
          end
        end
      end
      finished
    end

    private def components(order : Array(String), graph : Hash(String, Set(String))) : Array(Array(String))
      indexed = Set(String).new
      components = [] of Array(String)
      order.reverse_each do |vertex|
        next unless indexed.add?(vertex)

        members = [vertex]
        stack = [vertex]
        until stack.empty?
          graph[stack.pop]?.try(&.each do |id|
            next unless indexed.add?(id)

            members << id
            stack << id
          end)
        end
        components << members.sort!
      end
      components
    end
  end
end
