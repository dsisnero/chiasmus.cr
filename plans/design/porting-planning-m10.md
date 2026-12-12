# M10 deterministic work planning decisions

**Status:** implemented and verified, 2026-12-11. [M10's checklist](../porting-module-m10.md)
owns signoff. This is a local extension; upstream, curated inventories, parser
choices and identity schemes remain unchanged.

## Ownership and compatibility

The portable module owns reusable scoring, ordering, grouping and dependency
traversal. Chiasmus projects graph analysis into portable values and retains
facts loading, semantic graph resolution, graph/community analysis, configuration,
CLI parsing, rendering and file publication. There is one implementation of the
extracted heuristic algorithms. Optional native backends remain outside
`require "porting"`.

Before refactoring, thirteen exact CLI artifacts were captured: rank, safe,
slice, track and refresh in JSON and TSV; audit in JSON and Markdown; seed in
Markdown. These are compatibility contracts. Legacy statuses and heuristic
reports remain recorded claims and structural suggestions.

## Explicit workflow inputs

The new workflow takes a versioned, immutable input snapshot. It binds the active
inventory, effective baseline, selected scope, required dependency edges,
reconciliation findings, completion policies and supplied assessments. Identity
resolution uses explicit exact IDs and reviewed inventory aliases. Retired IDs
are historical and cannot become active work through a name match.

Fingerprints cover all meaningful inputs, including inventory changes, policies,
evidence and assessment findings. Unordered collections use canonical ordering;
caller mutation after construction must not change the captured plan. Freshness
compares a new input snapshot to the plan's bound fingerprint. Planning does not
run verification or mutate a ledger, baseline, alias, receipt or revision.

## Readiness and ordering

Ready-for-work means the selected task can proceed under the declared constraints.
It does not certify completion. Current supported assessment findings may identify
actionable missing implementation or proof work. Missing/stale assessments,
unsupported required capabilities, unresolved dependencies and unfinished
prerequisites remain explicit blockers. Structural scores cannot remove them.

Only current exact assessments with required satisfied findings and bound
evidence can fulfill completion prerequisites within the supplied snapshot.
These are caller-supplied assessment inputs, not newly executed verification.
The caller remains responsible for obtaining fresh M8 assessments from the
configured service; the planner cannot independently observe external files.

`Planning::Dependency(dependent_id, prerequisite_id)` points from the work item
to the prerequisite it requires. Scope is an explicit set of inventory IDs and
does not expand when prerequisites are discovered. Out-of-scope active IDs may
fulfill prerequisites through their own current exact assessments. Unresolved
prerequisite IDs block the dependent; an unresolved dependent blocks planning
globally because the constraint cannot be safely assigned to a work item.

Residual dependency cycles are strongly connected components after removing
satisfied vertices, restricted to the selected scope's prerequisite closure.
Self-edges count as cycles. Cycle members receive explicit blockers; upstream
consumers remain blocked by their unfinished prerequisites. Iterative traversals
avoid recursion proportional to dependency-chain length.

Units order by state (ready, blocked, satisfied), descending count of unmet
assessment criteria, descending structural priority, then exact ID. The legacy
heuristic score remains explainable through dependent counts and impact radius.
Recorded `ported` status, a spec reference or a matched structural surface cannot
fulfill a prerequisite on their own.

## API and trust boundary

`Planning::Inputs.new(project, scope:, dependencies:, reconciliation:,
assessments:, policies:, retirements:, version:)` captures the caller's explicit
snapshot. Policy digests use exact active IDs independently of each assessment's
claimed digest. Assessment revisions and required criterion coverage are checked;
proof findings require exact check/selection information. A conflicting retirement
assertion blocks an active ID rather than hiding its row. Reviewed nonretired
aliases can select work; known retired names remain diagnostic historical IDs.

`Planning.plan(inputs)` returns a buffered closing `Channel(Proposal)`. Each run
owns its indexes. `Proposal` exposes ordered units, ready/blocked projections,
diagnostics and cycles; `fresh?(new_inputs)` compares the captured fingerprint.
The planner has no filesystem or process runner and no storage mutation API.

Hard planning blockers include unsatisfied identity/transition/baseline findings,
and source/target `NoEvidence` indicating that the policy configures no applicable
file or reference. Supported missing implementation or executed proof evidence
on an explicitly configured check remains actionable. Missing or unmodeled
callable surfaces, ambiguous mappings, unsupported structural states and relevant
partial-reconciliation diagnostics block unfinished work. Original reconciliation
diagnostics remain on the proposal. A current satisfied M8 assessment can fulfill
a prerequisite even when structural diagnostics exist: structure does not override
the independently supplied evidence assessment.

## Validation

Baseline: lint 213 files; full suite 1,806 examples; strict inventory/ref 867,
source 867 and tests 1,603 with cached v0.3.5 `chiasmus-tree-sitter`, all passing.
Focused implementation checks pass 47 examples: 14 portable planning examples,
32 existing hosted planner examples and one compatibility example comparing all
13 captured artifacts. Tests cover input-order invariance, true parallel execution,
channel closure, caller-array isolation, exact/alias/retired identities, conflicting
retirement assertions, unknown dependencies, SCCs/self-cycles, unsupported inputs,
stale policies/revisions, malformed proofs and actual M8 policy output.

Lint passes 219 files, server no-codegen and strict inventory/ref 867 pass.
Standalone checks pass 97 examples, an isolated stdlib-only consumer with JSON
roundtrip, and two negative dependency checks. Forty-six Python comparison/release
tests pass. The full suite passes 1,821 examples with zero failures/errors/pending.

The seed Markdown golden intentionally preserves the legacy output's trailing
blank line; it is the sole `git diff --check` whitespace exception.

No native store/schema, live ledger, upstream row, vendor pin, parser mode, kind
vocabulary, identity scheme, dependency or compiler-floor change.
[M11 standalone backends and adoption](../porting-module-m11.md) follows.
