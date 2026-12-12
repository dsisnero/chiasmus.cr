# M11b2 parser lifecycle and explicit native configuration

**Status:** implemented and verified, 2026-12-12.
[M11b2's checklist](../porting-module-m11b2.md) owns signoff. The lifecycle
prerequisite is committed separately before moving shared implementation.

## Lifecycle prerequisite

The pre-change barrier probe reproduces both reset races: clear/shutdown leave
old language waiters without a result, and an old resolver can deliver to a fresh
request with the same language key and populate the new cache. Existing TypeScript
upstream has no clear/shutdown API; this is a local concurrent-service repair.

The repaired service detaches pending requests under its state mutex and sends a
typed cancellation result to every still-open language waiter. Loader completion
must own the exact admitted waiter-array identity before it can delete the request
or publish its language. A closed caller channel cannot interrupt sibling delivery.
Cancellation does not kill the external loader or unload a native grammar.

Reset replaces the grammar-cache object. Each admitted parse runner retains its
original cache; it may finish for its original caller but cannot publish into the
replacement. Supported-language work similarly captures cache ownership and only
publishes the supported-list cache if that ownership remains current. Reset
linearizes under the service mutex; a completed request detached before reset
can still deliver its own result, never a result to a later request.

Parse, support and supported-list result channels are buffered so abandonment
does not strand the producer. Async parser/language setup exceptions are returned
as typed failure results. Direct init and synchronous parse keep their existing
exception behavior and serialized initialization. Shutdown still permits later
reinitialization, as before; it does not introduce a permanent closed state.

Six new deterministic cases cover cancelled/coalesced waiters, stale success and
failure, retry after timeout, closed siblings, setup failure/retry, and late parse/
supported-cache publication. They explicitly wait for producer termination before
receiving buffered parse/support results.

## Optional parser boundary

The `porting/parser` capability owns shared parser/service values,
lifecycle and per-instance explicit language registrations. The standalone path
uses prebuilt grammars with explicit directories and no implicit environment,
XDG configuration, download, manager initialization or global directory search.
The pinned lower-level native loader is reused; there is no parallel parser
pipeline or external shard patch.

Hosted resolver/environment/gateway policy stays hosted: S-expression logical
aliases, external registry then graph adapters, existing XDG setup and managed
installation/fallback. Small hosted subclasses choose those former constructor
defaults; exact aliases would make a no-argument standalone service depend on
application defaults. Native artifact/outcome/builder/runner values are shared aliases.

Explicit registration and directory collections are defensive snapshots. Support
queries for a configured logical name use its declared grammar; direct language
loading retains its grammar-name argument. Hosted support resolution remains
identity-based for compatibility. Native library filenames and symbols must use
the declared grammar symbol in the pinned loader's conventional layout.

Per-parse parsers/trees retain the existing borrowed-root lifetime. Native library
handles remain retained by the pinned loader; clearing service caches does not
unload them. Selecting replacement grammar bytes may require a distinct library
path. Typed extraction/persistent parser configuration fingerprints remain a
separate M11b3 integration concern; hosted cache keys must remain byte-compatible.

## Baseline and evidence

Baseline passes lint 252 files, all 1,825 examples and strict inventory/ref 867,
source 867, tests 1,603 using cached native v0.3.5. Pre-change captures include the
full extension list, logical/grammar resolution, Ruby tree/borrowed discovery and
exact unsupported/missing/timeout errors. Research pointers were checked against
pinned source; unavailable external wiki indexes did not determine behavior.

The lifecycle-focused run passes 24 examples (six new). Repair gates pass lint
252 files, full 1,831 examples with zero failures/errors/pending, server no-codegen
and strict inventory/ref 867. Prerequisite repair is committed as `f03e408`; the standalone extraction is complete. No vendor, dependency/compiler-floor,
parser/kind/identity scheme, live ledger or release change is part of this work.

The independent consumer compiles only parser sources and `tree_sitter`,
`tree-sitter-manager`, `dir-walk` shard sources. It poisons global grammar search
with a valid grammar while a second explicit configuration remains empty, proving
no fallback. It covers native trees, logical-to-grammar aliases, copied inputs,
invalid/duplicate registrations, cache/list snapshots, reset/retry, timeout, detach
and late-result ownership. Temporary XDG directories stay absent. Two negative
tests reject undeclared imports and Chiasmus namespaces.

Final gates: lint 255 files; full 1,833 examples; focused hosted 52; core standalone
97; native/cache/parser consumers and two rejection tests each; server no-codegen;
Python 46; strict inventory/ref 867, source 867, tests 1,603, all passing. Two
implementation refs/names move to the shared service without changing statuses.
`.gitignore` now exempts parser source/fixture directories from its compiled
parser-binary rule. No assertions were weakened.

## Real repository verification and remaining integration

`make verify-porting-repo` runs `scripts/verify_porting_repo.cr`. It parses actual
`src/porting/naming.cr`, rejects syntax errors/incomplete trees, borrows that tree
for 45 discovered declarations, reads 867 curated inventory rows and verifies
cold/warm caching in a temporary directory outside the checkout. It checks the
ledger hash and tree retained by the caller. The temporary store is closed and
removed; no source or ledger is changed.

This smoke uses matching installed Crystal grammars. M11a's query compiler still
loads/caches its grammar separately by name; this feature does not inject arbitrary
per-profile grammar versions into discovery queries. Configured typed/facts
integration and corresponding query/provider fingerprints remain
[M11b3](../porting-module-m11b3.md), followed by CLI/skill adoption in M11c.
