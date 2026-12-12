# M11b3 handoff: typed extraction and facts/cache projections

**Status: not started.** Read [parity.md](parity.md), [M11b](porting-module-m11b.md)
and the completed native discovery, persistent cache and parser decisions first.

## Deliverable and required audit

Provide the typed extraction/facts projections needed by standalone porting
consumers without Chiasmus graph/application imports. Reuse the existing native
walkers and extraction pipeline once. General graph analyses, solvers, LLMs,
semantic search and MCP remain hosted.

Before coding, map direct/transitive dependencies of `graph/file_extraction.cr`,
`extractor.cr`, adapter registry/walkers, typed declaration/surface projections,
IR/types/codec and facts serialization. Select a complete usable capability and
split feature-sized deliveries if needed; update the live roadmap before edits.
A new forwarding facade that still imports Chiasmus cannot close this boundary.

## Ordered checklist

1. Run baseline gates and capture exact typed/facts output and cold/warm cache
   behavior before moving shared code. Keep public identities, signatures, scope,
   owner/overload handling and discovery/provider/parser cache fingerprints.
2. Use explicit M11b2 parser registrations/grammar paths and M11b1 cache inputs.
   Preserve M11a's one-parse borrowed-root coordinator. Do not duplicate parser,
   language walker, reconciliation or cache implementations for standalone use.
3. Define neutral typed contracts and projections around actual consumer data.
   Keep graph-specific analyses hosted and document any required compatibility
   adapter. Move serializers and characterization fixtures with their data.
4. Preserve per-file bounded concurrency, parser/tree lifetime, cancellation and
   partial/failure diagnostics. Retain repaired parser waiter/cache generations
   and snapshot retry ordering; do not silently discard failed files or evidence.
5. Exercise independent minimal consumers with declared optional shard sources,
   cold/warm invalidation, configured grammar/provider changes, source/target scope,
   concurrent requests, multiple checkout roots and failures. Reject application
   imports and preserve stdlib-only core plus native/parser/cache boundary gates.
6. Mechanically update affected Crystal implementation refs without rewriting
   upstream IDs/status/divergences or switching parser/kind policy.
7. Run full, portable, optional backend, server build, Python and strict parity
   gates; refresh the handoff and commit each completed feature atomically.

## Boundaries

Standalone CLI/project configuration and canonical skill adoption remain M11c;
shard extraction/release remains M12. No vendor bump, live ledger migration,
identity/parser/kind migration, global installation or untracked note changes.
