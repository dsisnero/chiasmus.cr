require "set"

# Structural porting heuristics shared by hosted compatibility reports and work
# planning. Callers supply graph measurements and select any workflow bonuses.
module Porting::Planning::Heuristics
  extend self

  record Report,
    name : String,
    file : String,
    kind : String,
    reachable_from_entry : Bool,
    dead_code : Bool,
    caller_count : Int32,
    callee_count : Int32,
    impact_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64,
    community_id : Int32?,
    community_size : Int32,
    contains_count : Int32,
    priority_score : Int32,
    safety_score : Int32,
    reasons : Array(String),
    recommendation : String,
    owner_name : String? = nil

  record Slice,
    slice_id : String,
    slice_kind : String,
    members : Array(Report),
    priority_score : Int32,
    parallel_safe : Bool,
    reasons : Array(String)

  # Scalar facts for one declaration. The hosted adapter owns graph analysis,
  # kind interpretation and parity-row lookup.
  record Metrics,
    name : String,
    file : String,
    kind : String,
    reachable_from_entry : Bool,
    declarative_surface : Bool,
    exported : Bool,
    caller_count : Int32,
    callee_count : Int32,
    impact_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64 = 0.0,
    community_id : Int32? = nil,
    community_size : Int32 = 1,
    contains_count : Int32 = 0,
    owner_name : String? = nil

  def rank(reports : Array(Report), top_n : Int32? = nil) : Array(Report)
    ranked = ordered_reports_by_priority(reports)
    top_n ? ranked.first(top_n) : ranked
  end

  def safe(reports : Array(Report), top_n : Int32? = nil) : Array(Report)
    ranked = reports.sort do |left, right|
      cmp = right.safety_score <=> left.safety_score
      cmp == 0 ? left.name <=> right.name : cmp
    end
    top_n ? ranked.first(top_n) : ranked
  end

  def slice(reports : Array(Report), top_n : Int32? = nil) : Array(Slice)
    ordered = order_slices_by_priority!(build_slices(reports))
    top_n ? ordered.first(top_n) : ordered
  end

  def report(metrics : Metrics, *, inventory_status : String? = nil, structural_status : String? = nil,
             parity_inventory_status : String? = nil) : Report
    reachable = metrics.reachable_from_entry
    exported = metrics.exported
    caller_count = metrics.caller_count
    callee_count = metrics.callee_count
    impact_count = metrics.impact_count
    hub_degree = metrics.hub_degree
    bridge_score = metrics.bridge_score
    community_size = metrics.community_size
    contains_count = metrics.contains_count
    dead_code = !reachable && caller_count == 0 && !metrics.declarative_surface
    priority = priority_score_for(reachable, exported, impact_count, caller_count, hub_degree, bridge_score, contains_count, community_size)
    priority -= private_leaf_helper_priority_penalty(reachable, exported, caller_count, callee_count, contains_count, impact_count)
    priority += inventory_priority_bonus(inventory_status, reachable, exported)
    priority += parity_priority_bonus(structural_status, parity_inventory_status, reachable, exported)
    safety = safety_score_for(reachable, dead_code, impact_count, caller_count, hub_degree, bridge_score, community_size, callee_count)
    reasons = report_reasons(reachable, exported, impact_count, hub_degree, bridge_score, dead_code, community_size)
    recommendation = recommendation_for(dead_code, reachable, callee_count, hub_degree, bridge_score, contains_count, safety)
    Report.new(
      name: metrics.name,
      file: metrics.file,
      kind: metrics.kind,
      owner_name: metrics.owner_name,
      reachable_from_entry: reachable,
      dead_code: dead_code,
      caller_count: caller_count,
      callee_count: callee_count,
      impact_count: impact_count,
      hub_degree: hub_degree,
      bridge_score: bridge_score,
      community_id: metrics.community_id,
      community_size: community_size,
      contains_count: contains_count,
      priority_score: priority,
      safety_score: safety,
      reasons: reasons,
      recommendation: recommendation,
    )
  end

  class FeatureGroupIndex
    def initialize(@reports : Array(Report))
    end

    def groups : Hash(String, Array(Report))
      groups = Hash(String, Array(Report)).new { |hash, key| hash[key] = [] of Report }
      feature_reports = @reports.select { |report| report.recommendation == "feature" }
      owner_counts_by_file = Hash(Tuple(String, String), Int32).new(0)
      owner_files = Hash(String, Set(String)).new { |hash, key| hash[key] = Set(String).new }

      feature_reports.each do |report|
        owner = report.owner_name
        next if owner.nil? || owner.blank?

        owner_counts_by_file[{owner, report.file}] += 1
        owner_files[owner] << report.file
      end

      feature_reports.each do |report|
        owner = report.owner_name
        key = if owner && !owner.blank? && owner_counts_by_file[{owner, report.file}] > 1
                if owner_files[owner].size > 1
                  "owner:#{owner}@#{report.file}"
                else
                  "owner:#{owner}"
                end
              elsif report.community_id
                "community:#{report.community_id}"
              else
                "file:#{report.file}"
              end

        groups[key] << report
      end

      groups
    end
  end

  private def build_slices(reports : Array(Report)) : Array(Slice)
    slices = [] of Slice
    append_foundational_slices(slices, reports)
    append_cleanup_slice(slices, reports)
    append_safe_parallel_slice(slices, reports)
    append_feature_slices(slices, reports)
    slices
  end

  private def append_foundational_slices(slices : Array(Slice), reports : Array(Report)) : Nil
    ordered_reports_by_priority(reports.select(&.recommendation.==("foundational"))).each do |report|
      slices << Slice.new(
        slice_id: "foundational:#{report.name}",
        slice_kind: "foundational",
        members: [report],
        priority_score: report.priority_score,
        parallel_safe: false,
        reasons: ["central integration point", *report.reasons],
      )
    end
  end

  private def append_cleanup_slice(slices : Array(Slice), reports : Array(Report)) : Nil
    cleanup = ordered_reports_by_name(reports.select(&.recommendation.==("cleanup")))
    return if cleanup.empty?

    grouped = cleanup.group_by(&.file)
    if grouped.size == 1
      slices << Slice.new(
        slice_id: "cleanup:dead-code",
        slice_kind: "cleanup",
        members: cleanup,
        priority_score: cleanup.sum(&.safety_score),
        parallel_safe: true,
        reasons: ["dead or unreachable code can be deferred or cleaned up"],
      )
      return
    end

    grouped.keys.sort!.each do |file|
      members = ordered_reports_by_name(grouped[file])
      slices << Slice.new(
        slice_id: "cleanup:file:#{file}",
        slice_kind: "cleanup",
        members: members,
        priority_score: members.sum(&.safety_score),
        parallel_safe: true,
        reasons: ["dead or unreachable code can be deferred or cleaned up within #{file}"],
      )
    end
  end

  private def append_safe_parallel_slice(slices : Array(Slice), reports : Array(Report)) : Nil
    safe_parallel = ordered_reports_by_name(reports.select { |report| report.recommendation == "safe_parallel" })
    return if safe_parallel.empty?

    grouped = safe_parallel.group_by(&.file)
    if grouped.size == 1
      slices << Slice.new(
        slice_id: "safe-parallel:batch-1",
        slice_kind: "safe_parallel",
        members: safe_parallel,
        priority_score: safe_parallel.sum(&.safety_score),
        parallel_safe: true,
        reasons: ["low-blast-radius work suitable for parallel execution"],
      )
      return
    end

    grouped.keys.sort!.each do |file|
      members = ordered_reports_by_name(grouped[file])
      slices << Slice.new(
        slice_id: "safe-parallel:file:#{file}",
        slice_kind: "safe_parallel",
        members: members,
        priority_score: members.sum(&.safety_score),
        parallel_safe: true,
        reasons: ["low-blast-radius work suitable for parallel execution within #{file}"],
      )
    end
  end

  private def append_feature_slices(slices : Array(Slice), reports : Array(Report)) : Nil
    FeatureGroupIndex.new(reports).groups.each do |key, members|
      ordered = ordered_reports_by_name(members)
      slices << Slice.new(
        slice_id: key,
        slice_kind: "feature",
        members: ordered,
        priority_score: ordered.sum(&.priority_score),
        parallel_safe: false,
        reasons: ["cohesive reachable workset grouped for branch-sized progress"],
      )
    end
  end

  private def ordered_reports_by_priority(reports : Array(Report)) : Array(Report)
    ordered = reports.dup
    ordered.sort! do |left, right|
      cmp = right.priority_score <=> left.priority_score
      cmp == 0 ? left.name <=> right.name : cmp
    end
    ordered
  end

  private def ordered_reports_by_name(reports : Array(Report)) : Array(Report)
    ordered = reports.dup
    ordered.sort_by!(&.name)
    ordered
  end

  private def order_slices_by_priority!(slices : Array(Slice)) : Array(Slice)
    slices.sort! do |left, right|
      cmp = right.priority_score <=> left.priority_score
      cmp == 0 ? left.slice_id <=> right.slice_id : cmp
    end
    slices
  end

  private def priority_score_for(
    reachable_from_entry : Bool,
    exported : Bool,
    impact_count : Int32,
    caller_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64,
    contains_count : Int32,
    community_size : Int32,
  ) : Int32
    score = 0
    score += 100 if reachable_from_entry
    score += 30 if exported
    score += impact_count * 10
    score += caller_count * 5
    score += hub_degree * 4
    score += (bridge_score * 100).round.to_i
    score += contains_count * 2
    score += 10 if community_size > 1
    score
  end

  private def private_leaf_helper_priority_penalty(
    reachable_from_entry : Bool,
    exported : Bool,
    caller_count : Int32,
    callee_count : Int32,
    contains_count : Int32,
    impact_count : Int32,
  ) : Int32
    return 0 unless reachable_from_entry
    return 0 if exported
    return 0 if caller_count == 0
    return 0 unless callee_count == 0
    return 0 unless contains_count == 0

    60 + caller_count * 10 + impact_count * 5
  end

  private def inventory_priority_bonus(
    inventory_status : String?,
    reachable_from_entry : Bool,
    exported : Bool,
  ) : Int32
    return 0 unless inventory_status
    return 0 if inventory_status.empty?

    case inventory_status
    when "missing"
      return 0 unless reachable_from_entry
      exported ? 120 : 80
    when "partial", "in_progress"
      return 0 unless reachable_from_entry
      exported ? 70 : 45
    when "ported"
      reachable_from_entry ? -20 : 0
    when "intentional_divergence", "skipped"
      -40
    else
      0
    end
  end

  private def parity_priority_bonus(
    structural_status : String?,
    parity_inventory_status : String?,
    reachable_from_entry : Bool,
    exported : Bool,
  ) : Int32
    case structural_status
    when "structural_drift"
      return 0 unless reachable_from_entry
      exported ? 90 : 60
    when "structural_match"
      parity_inventory_status == "ported" ? -10 : 0
    else
      0
    end
  end

  private def safety_score_for(
    reachable_from_entry : Bool,
    dead_code : Bool,
    impact_count : Int32,
    caller_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64,
    community_size : Int32,
    callee_count : Int32,
  ) : Int32
    score = 0
    score += 100 unless reachable_from_entry
    score += 40 if dead_code
    score += Math.max(0, 40 - impact_count * 10)
    score += Math.max(0, 20 - caller_count * 5)
    score += 10 if hub_degree == 0
    score += 10 if bridge_score == 0.0
    score += 10 if community_size <= 1
    score += 10 if callee_count == 0
    score
  end

  private def report_reasons(
    reachable_from_entry : Bool,
    exported : Bool,
    impact_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64,
    dead_code : Bool,
    community_size : Int32,
  ) : Array(String)
    reasons = [] of String
    if reachable_from_entry
      reasons << "reachable from entry point"
    else
      reasons << "not reachable from entry points"
    end
    reasons << "exported surface" if exported
    reasons << "impact radius #{impact_count}" if impact_count > 0
    reasons << "hub degree #{hub_degree}" if hub_degree > 0
    reasons << "bridge score #{bridge_score.round(2)}" if bridge_score > 0.0
    reasons << "dead code candidate" if dead_code
    reasons << "isolated community" if community_size <= 1
    reasons
  end

  private def recommendation_for(
    dead_code : Bool,
    reachable_from_entry : Bool,
    callee_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64,
    contains_count : Int32,
    safety_score : Int32,
  ) : String
    return "cleanup" if dead_code
    return "foundational" if foundational?(reachable_from_entry, callee_count, hub_degree, bridge_score, contains_count)
    return "safe_parallel" if safety_score >= 120

    "feature"
  end

  def adjacency(calls : Enumerable(Tuple(String, String)), *, forward : Bool) : Hash(String, Set(String))
    graph = Hash(String, Set(String)).new { |hash, key| hash[key] = Set(String).new }
    calls.each do |caller, callee|
      key = forward ? caller : callee
      value = forward ? callee : caller
      graph[key] << value
      graph[value] = Set(String).new unless graph.has_key?(value)
    end
    graph
  end

  def reachable_from_roots(adjacency : Hash(String, Set(String)), roots : Enumerable(String)) : Set(String)
    reachable = Set(String).new
    stack = roots.to_a.dup
    until stack.empty?
      current = stack.pop
      next unless reachable.add?(current)

      adjacency[current]?.try { |neighbors| stack.concat(neighbors) }
    end
    reachable
  end

  def reverse_reach_count(reverse : Hash(String, Set(String)), target : String) : Int32
    roots = reverse[target]? || Set(String).new
    reachable_from_roots(reverse, roots).size
  end

  private def foundational?(
    reachable_from_entry : Bool,
    callee_count : Int32,
    hub_degree : Int32,
    bridge_score : Float64,
    contains_count : Int32,
  ) : Bool
    return false unless reachable_from_entry
    return false if callee_count == 0

    hub_degree >= 2 || bridge_score >= 0.25 || contains_count > 0
  end
end
