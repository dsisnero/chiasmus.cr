# M11b3 configured typed extraction and declaration facts

**Status:** implemented and verified, 2026-12-12.
[M11b3's checklist](../porting-module-m11b3.md) owns signoff. The goal is a usable
standalone typed-file adapter for the following command/skill layer.

## Audited ownership

The existing Java, Go, Crystal and Rust AST walkers, typed declaration/parameter
values, JSON field order and relocation behavior move once to optional
`Porting::TypedExtraction`. The sole graph dependency was the legacy
`graph.defines` fallback. A neutral definition value removes that dependency;
the hosted `Graph::FileExtraction` compatibility wrapper projects its existing
definitions and forwards to the shared implementation.

General graph call/import/export/type-environment/IR work, graph codec and
insights stay hosted. Standalone declaration facts are explicitly a declaration
projection, not a claim of complete graph/call/insight analysis. Shared Prolog atom
quoting and defines/qualified-name/signature rendering move once so hosted facts
keep their existing bytes. Typed JSONL and method surfaces/index joins must be
usable by portable reconciliation without Chiasmus sources.

## Configured extraction

The configured service composes the explicit M11b2 parser, M11a discovery and
M11b1 opaque cache. Requests snapshot file/configuration identity and produce
ordered bounded file results through buffered channels. Parser/tree lifetime is
per file and borrowed discovery does not reparse. Native work retains the
existing cooperative-fiber execution policy.

Configured discovery must compile queries against the actual tree grammar,
including language-specific Rust/Python extraction paths. The configured query
cache keys actual grammar identity plus query text; the legacy name-based path
and its counters/signatures remain separate and unchanged. Provider context names
the configured grammar symbol, not an inferred logical alias.

Persistent cache fingerprints bind source bytes, registrations, actual grammar
bytes, parser/typed schema versions, native query/provider identities/options and
logical/discovery paths. Native pointer addresses are runtime query keys only.
Failed/partial results and query errors cannot become successful cached output.
Known changes to admitted native libraries are rejected: the pinned loader retains
handles, so replacing versions requires a distinct library path. Untracked loaders
outside the configured service remain a runtime ownership boundary, not something
a content hash can retroactively prove.

## Compatibility and validation plan

Before changes, five-language declaration facts and four typed JSONL sidecars
match cold/warm byte-for-byte. Fixture counts: Java 4, Go 3, Crystal 3, Rust 4;
Ruby 0 typed rows through the legacy graph path. Ten raw SQLite rows capture five
unified and five graph-only entries. These preserve legacy keys, payloads and
versions; standalone configured payloads must have an explicit compatible schema
or a separate namespace and never guess at old graph payloads.

Baseline gates pass lint 255 files, full 1,833 examples and strict inventory/ref
867, source 867, test 1,603 with cached native v0.3.5. Final evidence must include
all four typed languages, signatures/overloads/identity and relocated paths,
configuration/grammar/provider/source invalidation, mixed failed batches,
concurrent/repeated calls, poisoned global grammar search and independent minimal
consumers with rejected application dependencies. `make verify-porting-repo`
will exercise real typed declarations, surfaces, declaration facts and cold/warm
configured caching in addition to its existing ledger/tree checks.

No live ledger migration, vendor/parser/kind/identity policy change, dependency
manifest/compiler-floor change, global install or release is part of this phase.

## Implemented API and intentional configured differences

`TypedExtraction.extract` borrows a tree and runs the shared walker. Neutral
`Definition` fallback values preserve legacy declaration output through the hosted
wrapper; old nested walker require paths forward to that wrapper. `Result` writes
unchanged sidecar JSONL, declaration facts and callable surfaces keyed by occurrence
IDs. A caller can supply an exact reconciliation symbol ID to `method_surface`;
overloads are retained and duplicate legacy aliases stay ambiguous in `TypedIndex`.

`Service.extract_async(Input)` and `extract_files_async` return buffered closing
channels. Inputs capture physical paths before dispatch; optional content/logical/
discovery paths remain explicit. `CacheBinding` selects an existing cache, root,
repo key and byte budget. Per-file failures retain input order; source/syntax/
grammar/query/provider failures have explicit diagnostics. Runtime cache locks
coalesce same-path work within the service without unbounded native fan-out.

The configured query path shares processing helpers with hosted queries and uses
actual grammar pointers for compilation. Two preexisting impossible patterns were
silently suppressed by hosted discovery: Java package's nonexistent `name` field
and Go selector child ordering. Only configured query maps correct them; configured
signatures include those corrected bytes. Hosted maps/provider IDs/cache versions
and output remain unchanged. Genuine configured query errors stay partial/failed
and cannot be saved as successful payloads.

Configured opaque payloads use a separate typed namespace/version. Restore checks
status, parser mode, reports/providers and declaration/item file/language consistency.
Malformed or semantically inconsistent rows cannot replay as successful; extraction
can recover freshly with cache diagnostics. Known admitted grammar paths and real
paths are process-guarded and checked before cached return/after parsing. Different
services using the configured path share that guard. Native handles retained by
other untracked loaders remain outside it; use immutable distinct paths for library
versions. Ordinary source/config/query/provider changes produce different keys.

## Final evidence

Lint 262 files; full isolated suite 1,833 examples; focused hosted 62; core 97;
all native/cache/parser/typed consumers and two rejection tests each; server
no-codegen; Python 46; strict inventory/ref 867, source 867, tests 1,603, all pass.
The raw legacy replay preserves nine files and ten cache rows byte-for-byte. The
four-language independent consumer validates projections, overloads, neutral
fallback, poisoned global lookup, configured query/grammar/provider/options changes,
semantic corruption, ordered mixed failures and concurrent/abandoned requests.

The first parallel final spec selection collided at Crystal's shared temporary
executable and reported only 97 examples. It was discarded. A separate compiler
cache rerun executed all 1,833 examples with zero failures/errors/pending; the
resume guide now requires distinct caches for concurrent spec selections.

Real-repo smoke yields 45 native items, 7 typed declarations, 5 callable surfaces,
19 declaration-fact rows and 867 inventory rows, with syntax/tree and cold/warm
checks and unchanged source/ledger hashes. The shared atom-escaping implementation
ref is the only upstream-ledger reference move; IDs/kinds/status remain unchanged.
No assertions were weakened. [M11c](../porting-module-m11c.md) follows.
