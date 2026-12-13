# M11b3 handoff: typed extraction and facts/cache projections

**Status: complete (2026-12-12).** Read [parity.md](parity.md), [M11b](porting-module-m11b.md)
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

## Audited delivery and baseline

Baseline passes lint 255 files, full 1,833 examples with zero failures/errors/
pending, strict inventory/ref 867, source 867 and test 1,603 with cached native
v0.3.5. Pre-change five-language facts and four typed JSONL outputs match cold/
warm bytes; captured typed counts are Java 4, Go 3, Crystal 3, Rust 4, Ruby 0.
Ten existing SQLite cache rows retain unified and graph-only payload images.

The complete delivery moves the four typed AST walkers and their JSON/relocation
model to optional `Porting::TypedExtraction`. The only graph dependency is the
legacy `graph.defines` fallback, replaced inside the shared layer by a neutral
definition DTO; the hosted wrapper projects existing definitions into that DTO.
Graph call/import/export/type-environment/IR orchestration stays hosted.

A configured buffered-channel service combines explicit parser registrations/
grammar paths, M11a discovery, typed declarations and M11b1 opaque caching with
ordered bounded file work and explicit partial/failure diagnostics. It exposes
typed JSONL, method surfaces/indexes and declaration facts; it does not claim
general call/graph/insight facts. Shared fact quoting/definition rendering moves
once, retaining hosted bytes.

Configured discovery compiles against the actual borrowed tree grammar (including
Rust/Python overrides); its pointer-keyed query cache is separate from the legacy
name-based path. Hosted provider signatures, query behavior and unified cache
versions remain unchanged. Persistent configured fingerprints bind registration,
actual grammar bytes, source, versions, providers/options and logical paths, not
native pointer addresses. Partial/failed extraction cannot become a cached success.
Known changes to admitted native library paths are rejected; retained handles
require a distinct path for replacement versions.

Independent consumers must compile without application/graph/project-ledger code,
exercise all four typed languages and unsupported/failed cases, prove actual-tree
query isolation, repeatable identities, cached invalidation and raw compatibility,
and extend `make verify-porting-repo` with real typed/surface/declaration-fact work.
After this delivery, standalone command/configuration and skill adoption (M11c)
remain the next functional milestone.

## Implemented evidence and next step

[Typed extraction decisions](design/porting-typed-extraction-m11b3.md) record the
shared model/walkers, explicit `Service`/`Input`/`CacheBinding`, declaration facts
and surface/index projections. All four configured typed adapters use the actual
borrowed grammar; default hosted discovery keeps its previous signatures/behavior.
Configured-only corrections repair Java package and Go selector queries; their
corrected bytes participate in configured cache identity.

Final checks pass: lint 262 files; full isolated suite 1,833 examples with zero
failures/errors/pending; 62 focused hosted examples; core standalone 97 and two
rejection tests; native/cache/parser/typed independent consumers with two rejection
tests each; server no-codegen; 46 Python checks; strict inventory/ref 867, source
867, test 1,603 with cached native v0.3.5. Nine old/cold/warm output files and ten
raw cache rows preserve exact key/hash/origin/payload/size bytes. The isolated
consumer covers all four languages, overloads, legacy fallback, relocation, input/
config/provider/grammar invalidation, poisoned global search, partial/failed cases,
semantic cache corruption, concurrency and abandoned channels.

`make verify-porting-repo` now checks actual `naming.cr`: 45 native items, 7 typed
declarations, 5 callable surfaces, 19 declaration-fact rows and 867 inventory rows;
syntax/tree, borrowed projection and cold/warm cache equality pass, with source
and ledger hashes unchanged. No assertions were weakened.

The atom-escaping implementation ref moves to its shared leaf without changing
upstream ID/kind/status. General call/graph/insight facts remain hosted; unsupported
typed languages report that capability explicitly rather than an empty success.
M11b's scoped backend deliveries are complete. Continue with
[M11c standalone command/configuration and skill adoption](porting-module-m11c.md).
