# M11b1 extraction and parity-bundle cache decisions

**Status:** implemented and verified, 2026-12-12.
[M11b1's checklist](../porting-module-m11b1.md) owns signoff. This extracts a
complete persistent cache capability; [M11b](../porting-module-m11b.md) remains
open for parser/lifecycle and typed extraction projections.

## Ownership and optional dependencies

The optional `porting/extraction_cache` backend owns opaque payload persistence,
the existing SQLite store/lease behavior, a pool of stores, repository/path
identity and extraction keys. `Porting::BundleCache` uses that backend for the
complete parity-bundle projection. Hosted `GraphCache` and `Parity::BundleCache`
share one backend instance and retain synchronous compatibility entrypoints.
The implementation moves once; graph and standalone users do not maintain
independent caches or copies of the key/pool algorithms.

Standalone dependencies are `sqlite3`, `db` and stdlib (including `wait_group`
and OpenSSL). There is no parser/grammar, graph model/codec, Chiasmus, Crig, MCP,
solver or project ledger/evidence dependency. `require "porting"` remains
stdlib-only. Explicit selection of the cache backend admits SQLite without
turning it into a core dependency.

Hosted defaults for environment-derived cache roots/budgets and current-directory
repository selection remain hosted compatibility policy. Independent asynchronous
callers supply explicit cache roots and repository keys, or capture derived
values before dispatch. No process changes its current directory to perform an
operation. Mutable input collections are captured before spawning work.

## Persistent compatibility

Keep the current `graph-cache.sqlite3` location and schema/version, opaque
extraction namespace, schema hash/version, content fingerprint, logical/source
path, stored origin, payload text bytes and size accounting. Store timestamps
are touched on reads for LRU eviction. There is no TTL or implicit expiration.
The parity-bundle schema keeps its required/optional artifact allowlist and 8 MiB
serialized payload cap. Input fingerprints bind ordered input paths and current
file bytes, retaining null/missing-file semantics.

Repository identity uses the existing Git common-directory/worktree resolution
and relative-path behavior. Its neutral filesystem helpers move once; graph
Git-status/blob hash logic stays hosted. Standalone cache operations introduce no
Git subprocesses or parser setup. A change of ownership is not a cache migration.

The actual pre-move database was populated using the existing hosted APIs. Its
schema 1 row image captures extraction and parity-bundle keys, SHA-256 values,
origin paths, raw payloads and byte sizes. Goldens normalize only volatile
runtime timestamps; an actual old database is retained for reopen evidence.
New and old entrypoints must interoperate in both directions.

## Concurrency and lifecycle

`ExtractionCache.fetch_async`, `save_async` and `close_async` return buffered
`Channel(ExtractionCache::Result(T))` values, with one outcome followed by closure.
`value!` preserves successful nil misses and nil save/close results, and re-raises
a captured exception for failures. `BundleCache` adds async load/save and input
fingerprinting on the same backend.

Independent calls capture the current working directory before dispatch. Relative
filesystem/cache roots use that captured directory while origin strings and
logical-key fallback spellings stay unchanged. Arrays/artifact hashes are copied
before dispatch. Pool lookup normalizes database paths to an absolute path so
relative/absolute callers share the same handle and directory changes cannot
redirect an already-captured asynchronous operation.

On Crystal 1.21+, one nongeneric two-worker execution context runs asynchronous
SQLite operations, keeping native lock waits out of the caller context. The
existing compiler floor remains 1.20.2: its guarded fallback uses cooperative
spawn and may block that execution context during SQLite contention. That fallback
was not run locally; the installed compiler is 1.22.3. Hosted synchronous operations
retain their scheduling.

Hosted synchronous methods preserve existing scheduling and exception semantics and use
the same lower-level implementation. SQLite transaction/lease behavior and store
pool synchronization must survive the move. Shared LRU and repository segregation
apply to hosted and independent clients alike.

Closing the shared hosted backend retains the existing no-reopen shutdown gate.
Active operation leases drain before handles close; later operations fail with
the existing closed-cache category. Test-only reset remains explicit. Graph
asynchronous file-cache workers, named snapshot coalescing/receipts/flush and graph
codecs remain hosted. The deterministic enqueue barriers from `53ca9a5` remain.

This cache is separate from optional project ledger and immutable evidence stores;
opening it cannot seed, migrate, complete or verify a project.

## Baseline and validation

Baseline passes lint 248 files, all 1,824 examples and strict inventory/ref 867,
source 867, tests 1,603 with cached v0.3.5 `chiasmus-tree-sitter`. The cold/warm and
fingerprint-change legacy capture passed before source edits.

The focused hosted suite passes 89 examples, including compatibility, rollback,
leases, repository/shutdown, async snapshot/receipt, integration, parity bundle,
discovery coordinator, unified extraction and facts CLI cache cases. Hosted and
independent writers cross-read Unicode/NUL artifacts and share shutdown state.

The optional `make test-porting-extraction-cache` checks a consumer compiled with
only the cache source subset, `sqlite3`/`db` shard sources and stdlib; two negative
tests reject undeclared imports and application/parser/project-ledger namespaces.
The consumer validates legacy row/schema images, cold/warm/miss behavior, input
mutation and relative-directory capture, invalid artifact sets/JSON, oversize
payloads, concurrent independent writers, LRU and closed/reopen results. It
compares persisted schema/key/hash/origin/payload/size exactly. Both the portable
row-image reconstruction and a copy of the actual pre-move database reopen.

A real independent `BEGIN IMMEDIATE` lock exposed caller-context blocking under
cooperative-only dispatch. The guarded parallel executor passes a bounded 25 ms
caller-progress check, releases the lock and completes the write; active-lease
close also retains its handle until the operation exits.

Lint 252 files, server no-codegen, core standalone 97 examples/consumer/two
negative checks, native isolated discovery/two negative checks and all three
strict parity gates pass. The 46 Python comparison/release checks pass after following the moved version
owner; the full suite passes 1,825 examples with zero failures/errors/pending.

Seven curated implementation refs/names move mechanically (two repository/path
methods and five raw-store references). The release manifest test follows the
new version owner and checks the hosted alias without changing the schema value.
No assertions were weakened.
Curated references move only where the implementation moves; upstream identity,
status and divergence policy remain unchanged. No vendor bump, live ledger,
parser/kind/identity policy, dependency manifest, compiler-floor or release change.
