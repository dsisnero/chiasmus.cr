# M2: shared test discovery extension contract

**Status:** complete, 2026-12-04; committed with implementation and checks.
Parent roadmap: [porting module extraction](porting-module.md).

## Portable API and hosted execution

`src/porting/discovery.cr`, loaded by `src/porting.cr`, defines the stdlib-only
`Porting::Discovery` API. `Context(T)` borrows a parser-owned root and carries
source, logical file path, language, grammar and copied options. An
`Augmenter(T)` supplies a versioned `Descriptor` and implements
`discover(context) : AugmentationResult`. Only the `Tests` surface exists now.

The registry snapshots membership and descriptors, rejects duplicate or blank
identities, and orders providers deterministically. Providers must keep per-file
state local and inspect the root synchronously during their call. They return
portable candidate occurrences, optional spans/owners/metadata and diagnostics;
they do not retain native nodes or assign legacy IDs. The coordinator attaches
provider provenance and returns a per-file `Report`:

| Status | Meaning |
| --- | --- |
| `ok` | Every selected provider completed, including a supported zero-match scan. |
| `unsupported` | No selected provider could run, including no registered provider. |
| `partial` | Findings are incomplete, or completed/partial findings coexist with limitations. |
| `failed` | No provider completed or returned partial findings, and at least one failed. |

Provider exceptions become failed diagnostics. All occurrences remain in the
report. The Chiasmus adapter projects legacy test rows separately, preserves
existing IDs, and reports collisions or unprojectable names as partial coverage.

`Chiasmus::Discovery::Pipeline.new(extractors, augmenters: providers,
options: options)` configures the native adapter. It runs the existing language
extractor once, wraps its existing test findings as a provider, and passes the
same live root to extensions. Existing custom Rust/Python extraction remains in
place. `discover_file`, asynchronous discovery and `discover_tree` accept a
`pipeline:` keyword. `Discovery.discover_tests` returns
`Channel(AsyncDiscoveryResult)` for a file or batch and selects test items while
retaining every capability report. Batch file work remains bounded.

The generic coordinator operates synchronously inside a file task. Native parser
creation, tree lifetime, ID projection, channels and caching remain Chiasmus
adapter responsibilities until M11. The independent consumer compiles without
application shards or a native parser and exercises the generic contract.

## Cache and CLI contracts

Shared graph/discovery extraction accepts `discovery_pipeline:`. It caches report
provenance and rebases logical file paths on relocated warm hits. Its fingerprint
includes provider versions, resolved options and extractor identity. Query
extractors include ordered query/predicate-query configuration; custom extractors
with other result-affecting state must override `cache_identity`. Provider
implementations must bump their descriptor version when behavior changes and
include resolved configuration in pipeline options. Incomplete results return
their diagnostics but are not persisted; unsupported capability reports can be
cached with successful declaration extraction.

Unified extraction versions advance to `6` / `6-rust-2`. The global cache schema
and release manifest cache contract remain unchanged. A cold-start fingerprint
uses initialized grammar search roots, and the write fingerprint is recomputed
after parsing if an injected parser initialized grammar lookup during its call.

`chiasmus-discover --surface tests --format json` exposes reports with JSON
`schema_version: 1`. Tests-only output exits 2 for any non-`ok` report or no file
reports. A supported zero-match scan exits 0. The default all-surface five-column
TSV output, parser choice and existing identities remain compatible.

## Scope and evidence

This is a local extension with no TypeScript inventory row changes. Existing
manifests, curated kind vocabulary, file scope and parser policies remain intact.
No RSpec provider, runtime framework dependency, project mutation API or new
storage backend is introduced. Downstream regex inventories stay active.

New characterization covers the portable boundary; descriptor/config snapshots;
occurrence preservation; sync/async/borrowed-tree equivalence; one extraction on
the identical root; bounded concurrent calls; query/provider failures; supported
empty versus unsupported discovery; duplicate legacy-ID projection; direct and
cached CLI parity; one cold parse and no warm parse; checkout relocation; provider
version/options/query invalidation; and retries after partial/failed results.
The same-class query-configuration regression was observed failing with a stale
cache hit before adding extractor identity and passes with the correction.

Baseline: lint 172 files; 1,658 examples with zero failures/errors/pending.
Final gates: lint 174 files; 1,683 examples with zero failures/errors/pending;
no-codegen server build; 10 standalone Porting specs, isolated consumer and both
dependency-boundary regressions; 11 release workflow contract tests. Focused
native discovery ran 134 examples, and the final cache/unified/CLI group ran 34.
A freshly compiled discovery binary passed unsupported Ruby JSON/exit-2 and
preserved native Rust TSV/ID smoke checks.

Strict inventory/ref validation passes for 867 items, source parity for 867,
and test parity for 1,603 using the installed skill and cached native v0.3.5
`chiasmus-tree-sitter` backend. No manifests were regenerated. The full suite
uses the normal system temporary directory and workspace compiler cache. The
first concurrent no-codegen attempt raced AppleDouble cleanup; the sequential
rerun passed without source changes or weakened assertions.

## Next

M3 implements a static RSpec provider using this contract and compares every
candidate ID against the pinned regex inventory. Parser migration remains a
separate review. M4 evaluates Prism/Arrow/Parquet behind format-neutral storage
contracts, including its Crystal version floor and transactional write strategy;
existing curated files remain authoritative until a validated migration.
