# M10 handoff: deterministic work planning

**Status: not started.** Read [parity.md](parity.md) first, then the
[module roadmap](porting-module.md), current completion/refresh decisions and
the existing hosted planner in `src/chiasmus/plan.cr`.

## Concrete deliverable

Move reusable port-work planning behind explicit portable inputs, dependency
constraints and stable tie-breaks. Plans are read-only proposals. Structural
scores explain priority; they cannot certify behavior or completion.

## Ordered checklist

1. Run baseline gates and inspect current planner APIs/CLI formats and nearest
   specs. Capture existing planning artifact bytes before moving code. Preserve
   hosted adapters and established CLI formats while extracting the reusable
   algorithm once; do not create a parallel graph or planner implementation.
2. Define immutable versioned planning inputs: active inventory/baseline,
   reconciled mappings/surfaces, dependency edges, explicit scope and current
   completion/evidence assessments. Missing or unsupported inputs remain
   diagnostics; recorded `ported` status and a spec reference are not verified
   completion. Retired identities are historical, not active work candidates.
3. Define deterministic work units and ordering. Document dependency direction,
   required prerequisites, unresolved/ambiguous IDs, cycles/SCC treatment and
   stable tie-breaks. Explicitly distinguish blocked work from ready work;
   unsupported required criteria cannot be ranked into apparent readiness.
4. Reuse current ranking/slicing/closure behavior where it is a compatibility
   contract. Keep structural centrality/heuristics secondary to unmet required
   criteria. Explain each priority and its underlying evidence/constraint.
5. Bind plans to exact input/baseline/policy fingerprints so edits, refresh or
   identity migration make an old plan detectably stale. Do not execute tests,
   write status, migrate IDs or reserve ledger revisions while planning.
6. Adapt Chiasmus graph/file/CLI callers to portable projections while keeping
   filesystem configuration, parser/cache lifetimes and publication hosted.
   Expose only implemented capabilities; general graph/LLM/solver behavior stays
   outside the portable module.
7. Characterize deterministic repeated/concurrent runs, input order changes,
   exact/alias/retired IDs, missing evidence, ambiguous/missing dependencies,
   cyclic graphs, empty scopes, stale plans and compatibility artifacts.
8. Run full, standalone, native storage, Python and strict parity gates; refresh
   the roadmap and commit the completed feature atomically.

## Boundaries

- No live ledger, upstream/vendor, parser, kind or identity migration. M9's
  reviewed transaction remains the only supported migration path.
- Preserve all M6–M9 recovery, evidence, completion and history assertions.
- CLI/skill adoption and extraction/release remain M11/M12. Do not install skills
  or publish a release as part of this phase.
- Keep optional native/application backends outside `require "porting"` and
  leave `issues/chiasmus-1.md` untouched and unstaged.
