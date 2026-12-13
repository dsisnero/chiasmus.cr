# M11b handoff: parser and cache backend extraction

**Status: complete for the declared backend capabilities (2026-12-12).** Read [parity.md](parity.md), [M11](porting-module-m11.md)
and [M11a decisions](design/porting-native-discovery-m11a.md) first.

## Concrete deliverable and first audit

Remove the remaining application dependency from reusable parser/lifecycle and
extraction/cache projections while preserving graph consumers. M11a supplies
standalone native declaration/test discovery. It does not supply standalone graph
facts, typed extraction, persistent graph cache or the command facade.

Before coding, audit these distinct dependency groups and split into meaningful
feature-sized deliveries if necessary. Update the live roadmap before the first
implementation and commit each completed delivery before starting another.

- Parser service/environment: waiter coalescing, grammar ownership, provider
  selection, configuration roots and setup failure/cancellation. The direct
  native backend's external grammar loader is already shared; do not replace it
  with a duplicate parser pipeline.
- Extraction projections: `FileExtraction`, language adapter registry and graph
  type/definition dependencies. Reuse native discovery with borrowed trees once;
  keep general graph/solver/LLM responsibilities hosted.
- Persistent cache: unified payload identity, typed/graph codec, repository path
  rebasing, schema/TTL, SQLite workers and async receipt/flush semantics. Evaluate
  the opaque bundle-cache seam independently before moving graph-specific data.

## Ordered checklist

1. Run baseline gates, read actual implementations and capture cold/warm/failure
   outputs and cache identities. Preserve original provider class identities,
   grammar versions, logical paths and query order introduced in M11a.
2. Define portable contracts around a complete usable backend capability, with
   explicit configuration and typed projections. Keep optional native/storage
   dependencies outside the stdlib-only core. No placeholder facade can close
   a dependency boundary.
3. Move shared implementations once and retain compatibility imports/types and
   byte-sensitive serialization. Native consumers must build without any
   Chiasmus source files or transitive application dependencies.
4. Characterize overlapping requests, shared grammar/parser setup, waiter failure,
   cancellation, cache invalidation and interrupted persistence as applicable.
   Retain the deterministic queued-retry barriers from prerequisite `53ca9a5`.
   Preserve independent writers, row/history/evidence and M6–M10 recovery tests.
5. Exercise independent minimal consumers with declared shard sources only;
   reject forbidden/undeclared imports. Keep the stdlib core, standalone native
   discovery, hosted one-parse/cache/CLI tests and compatibility fixtures green.
6. Mechanically move any affected curated Crystal refs, preserving upstream IDs,
   statuses and semantics. Run full, portable, native, build, Python and strict
   parity gates, refresh the current handoff and commit atomically.

## Boundaries

- No vendor bump, live ledger migration or parser/kind/identity change.
- Standalone command/configuration and canonical skill-wrapper adoption remain
  M11c. Publishing/extracting a shard remains M12.
- Do not modify installed skills, user-global tools or untracked issue notes to
  demonstrate a local dependency boundary.

## Audited delivery sequence

The first audit separates complete persistent opaque caching from parser/lifecycle
and typed extraction dependencies. M11b stays open until its remaining consumers
can operate without application sources.

| Delivery | Status | Outcome |
| --- | --- | --- |
| [M11b1](porting-module-m11b1.md) | Complete | Shared optional SQLite extraction/bundle cache with preserved payload identity, pool/LRU/lifecycle and independent typed asynchronous use. |
| [M11b2](porting-module-m11b2.md) | Complete | Parser/environment/lifecycle boundary, explicit configuration and waiter/shutdown semantics. Audit and split if needed. |
| [M11b3](porting-module-m11b3.md) | Complete | Typed extraction, graph/facts/cache projections needed by standalone consumers; keep general graph analysis hosted. Audit after parser/cache contracts are settled. |

M11b1 does not move named snapshot persistence or graph codecs. The raw SQLite
store has no TTL; its touched timestamps implement LRU. Project audit/evidence
storage remains a separate optional capability.

All three backend deliveries are complete. General graph analysis and named
snapshot/graph-codec responsibilities remain hosted; standalone typed capability
is explicit for Java, Go, Crystal and Rust. The next functional milestone is
[M11c command/configuration and skill adoption](porting-module-m11c.md).
