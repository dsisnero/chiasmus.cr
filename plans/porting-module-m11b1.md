# M11b1: standalone opaque extraction and parity-bundle cache

**Status: complete (2026-12-12).** Read [parity.md](parity.md) first.
This is the first audited delivery in [M11b](porting-module-m11b.md).

## Concrete deliverable

Extract a complete optional persistent cache capability, usable without any
Chiasmus graph or parser source. Move the existing SQLite cache store, shared
pool/lifecycle, neutral repository/path identity and opaque extraction payload
key logic once. Build the parity-bundle cache on that same backend. Hosted graph
and bundle callers keep their public APIs and share the same backend instance.

The SQLite schema/version, file locations, extraction hash/version, origin path,
payload bytes, size accounting, touched timestamps/LRU and shutdown/lease behavior
are compatibility contracts. There is no TTL: saved timestamps track reads for
LRU eviction. Keep this cache distinct from project ledger/evidence databases.

## Audited split

`BundleCache` depends on graph code only for opaque fetch/save, and provides real
input-byte fingerprints, artifact validation and an 8 MiB payload cap. The raw
SQLite store is independent of graphs. Repository/common-directory identity can
move without moving graph Git-status/blob algorithms or introducing subprocesses
in the standalone backend.

Parser/environment ownership, typed FileExtraction, graph codecs, named snapshot
workers/receipts and facts projections remain separate work. Parser extraction
needs dedicated coalescing/shutdown/lifetime characterization; it cannot be closed
by an empty forwarding facade or an unrelated cache move.

## Ordered checklist

1. Capture current schema, keys, origin, payload and byte sizes using the existing
   hosted APIs before moving them. Keep raw pre-move SQLite data for reopen and
   exact compatibility checks; normalize only volatile timestamps in goldens.
2. Move the store and neutral pool/key/path implementation once; preserve legacy
   imports, types, synchronous exception/scheduling semantics and graph workers.
3. Add buffered typed asynchronous operations for independent callers. Capture
   mutable input arrays/hashes before dispatch and require explicit root/repo
   inputs or resolve defaults at call time. Keep `require "porting"` stdlib-only.
4. Exercise bundle cold/warm/input changes, artifact failures, opaque content and
   origin, version/fingerprint misses, 8 MiB limit, shared LRU/segregation and
   shutdown. Preserve transaction rollback, independent writers, active leases
   and the queued-retry barriers from `53ca9a5`.
5. Add a minimal independent consumer with only declared SQLite/db shard sources
   and stdlib. Reject application, parser, undeclared and ledger dependencies.
   Prove pre-move row interoperability in both directions without changing keys.
6. Mechanically move affected curated Crystal refs; preserve every upstream ID,
   row status and divergence. Run full/core/native/cache, build, Python and strict
   parity gates, update the handoff and commit this feature atomically.

## Baseline and continuity

Baseline: lint 248 files; full 1,824 examples with zero failures/errors/pending;
strict refs 867, source 867, tests 1,603 using cached native v0.3.5, all pass.
No vendor, live ledger, parser/kind/identity, dependency manifest or compiler-floor
change. No global installation, skill adoption or release. Leave the user's
untracked issue notes untouched. M11b remains incomplete after this cache unit;
parser/lifecycle and extraction projections require their own audited deliveries.

## Implemented evidence and next step

[Cache decisions](design/porting-extraction-cache-m11b1.md) record explicit optional
`ExtractionCache`/`BundleCache` APIs, exact schema/row/key compatibility, shared
hosted pool and async directory/input capture. Crystal 1.21+ uses two dedicated
workers for SQLite lock waits. The 1.20.2 floor remains; its guarded cooperative
fallback was not run locally (installed compiler 1.22.3).

Final gates pass: lint 252 files; full 1,825 examples with zero failures/errors/
pending; 89 focused hosted examples; core standalone 97 examples plus isolated
consumer/two rejection tests; native standalone fixture/two rejection tests;
cache standalone legacy row/schema replay, transaction contention/caller progress,
writers/LRU/lease/close checks and two rejection tests; server no-codegen; 46
Python comparison/release checks; strict inventory/ref 867, source 867, tests
1,603 with cached native v0.3.5. Both captured row-image replay and an actual
pre-move database reopen preserve schema/key/hash/origin/payload/byte sizes.

Seven curated refs/names move to implementations with IDs/kinds/status/divergences
preserved. The release test follows the cache version's new owner and verifies
its hosted alias; schema values stay unchanged. No assertions were weakened.
Continue with [M11b2 parser lifecycle/configuration](porting-module-m11b2.md);
M11b and M11 remain incomplete.
