# M11a standalone native discovery decisions

**Status:** implemented and verified, 2026-12-11.
[M11a's checklist](../porting-module-m11a.md) owns signoff; the
[M11 handoff](../porting-module-m11.md) owns remaining backend and adoption work.

## Audited boundary

`require "porting/native_discovery"` explicitly selects the optional native
backend. It imports portable discovery/identity/span values and native
`tree_sitter`, grammar loader/registry and directory-walk dependencies. It does
not import the Chiasmus application, graph/facts/cache layers, Crig, MCP, solvers
or project SQLite storage. `require "porting"` remains stdlib-only.

The implementation moves once into `Porting::NativeDiscovery`: all 19 registered
language extractors, query/predicate extraction, static RSpec provider, native
coordinator, extractor registry, bounded file/directory pipeline, existing regex
fallback and borrowed-tree discovery. Neutral directory walking and bounded
execution helpers move into `porting/support` with hosted compatibility aliases.
Native `Porting::Span.from_node` lives in the optional backend; graph Span remains
an alias to the same portable value.

Chiasmus discovery retains public types and explicit typed forwarding methods.
The default pipeline belongs to the backend and both entrypoints return that
same instance. Extending the module would resolve class-variable state on the
compatibility receiver in Crystal, so forwarding is explicit. Existing nested
require paths forward to the compatibility facade rather than duplicating code.

## Preserved behavior and cache inputs

Public declaration/test IDs, kind vocabulary, provider IDs, versions, order,
logical paths, spans and parser/failure semantics remain unchanged. Static RSpec
retains its existing forms, limitations and occurrence metadata. Regex fallback
continues to expose parser mode and capability diagnostics; this move does not
establish a downstream parser migration.

Built-in extractor class names were part of the provider/cache signature. The
backend preserves the former `Chiasmus::Discovery::<type>` identities for the
explicit known built-in types. Third-party extractor classes retain their actual
class names or explicit overrides. Query ordering and configured provider/options
remain signature inputs. No cache schema, namespace or invalidation policy changes.

The pre-change capture records native Ruby/RSpec items/reports, forced TypeScript
regex, missing/unsupported grammar behavior and all 19 default provider-signature
hashes. Cold and warm CLI captures and a retained pre-move SQLite cache check
compatibility beyond independent core imports.

## Lifetime, concurrency and dependencies

Each native file task owns its parser/tree while the coordinator and providers
borrow the root synchronously. The existing graph extraction path continues to
parse once and pass the borrowed root to the same discovery implementation.
Native parsing stays on bounded fibers; this feature does not move it into
parallel execution contexts. Shared query caches and pipeline initialization
retain synchronization. Directory walking keeps hidden-entry, symlink and depth
semantics, including ignoring `.gitignore` rules as before.

The grammar loader remains the existing external shard implementation. Discovery
can register an explicit grammar directory. No download, global installation or
implicit parser upgrade is part of this feature. A native capability cannot be
claimed when its grammar is unavailable. Parser-service waiter coalescing,
environment/config ownership, graph codecs, persistent cache stores, typed facts
and CLI/skill adoption remain M11b/M11c work.

## Validation and continuity

The initial M11 baseline exposed an unordered async-cache spec. Prerequisite
commit `53ca9a5` adds enqueue barriers while retaining both waiters and exact
two-write/latest-content assertions. All 1,821 baseline examples, lint 219 and
server no-codegen pass after that separate repair. Installed skill verification
and strict inventory/ref 867, source 867 and tests 1,603 pass using cached native
v0.3.5 `chiasmus-tree-sitter`.

The standalone native verifier copies only the required Porting source subset and
declared shard sources into a fresh temporary project, clears caller search-path
options and supplies only stdlib plus those sources. It compiles namespace guards,
uses two distinct checkout roots and overlaps native discovery, directory scans,
regex and unsupported inputs. Results and all provider signatures must match the
pre-move capture exactly. Native grammar requirements remain explicit.

Focused hosted/native/cache/CLI/static-RSpec checks pass 164 examples, including
three facade/type/singleton/custom-extractor identity examples. The optional
`make test-porting-native` gate passes two negative boundary checks and the
isolated native fixture. It uses an explicit checkout grammar directory (or
`PORTING_DISCOVERY_GRAMMAR_DIR` override), temporary XDG state and two checkout
roots. The minimal source closure includes only four Porting roots, the native
backend/support trees and declared shard sources (`tree_sitter`,
`tree-sitter-manager`, `dir-walk`, `clip`); runtime manager imports exclude its CLI.

Seven freshly compiled CLI cases preserve stdout/stderr/exit status: native Ruby
JSON, uncached/cold/warm Ruby TSV, forced TypeScript regex and unsupported capability
reporting. The pre-move SQLite payload/hash remains usable without rewriting an
injected ignored sentinel field. The independent native fixture preserves all
19 signatures and native/regex/failure output bytes. No assertions were weakened.

Lint passes 248 files after moving the evaluator's existing complexity exclusion
to its new path. Core standalone passes the isolated stdlib consumer, two negative
dependency checks and 97 portable examples. Server no-codegen, 46 Python tests,
strict inventory/ref 867, source 867 and tests 1,603 all pass. The full suite
passes 1,824 examples with zero failures/errors/pending. [M11b](../porting-module-m11b.md) follows; M11 remains open. The curated
`extractFromTree` row moves only its Crystal symbol path and explanatory note;
its upstream identity and status remain unchanged. No vendor, live ledger,
parser/kind policy, dependency manifest, compiler-floor or release change.
