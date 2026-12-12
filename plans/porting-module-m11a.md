# M11a: optional standalone native discovery backend

**Status: complete (2026-12-11).** Read [parity.md](parity.md) first.
This is the first bounded feature in [M11](porting-module-m11.md).

## Deliverable and audit

Move the complete existing discovery engine into an optional
`Porting::NativeDiscovery` backend: native/query extraction, all 19 registered
language extractors, static RSpec, registry/coordinator, bounded file pipeline,
regex compatibility and native span projection. Chiasmus retains compatibility
entrypoints forwarding to that one implementation. Keep `require "porting"`
stdlib-only; native consumers opt in explicitly.

The audit found discovery depends on `tree_sitter`, `tree-sitter-manager`, shared
bounded work/execution contexts and directory walking. Neutral helpers can move
once with aliases for hosted users. The optional dependency closure includes
`dir-walk` and the manager's `clip`; it does not require Chiasmus, Crig, MCP,
SQLite, Z3 or SWI-Prolog.

Graph extraction, parser service/environment/configuration, graph/typed facts,
cache serialization/storage, general graph analyses and CLI configuration are
separate concerns. They remain hosted in this feature. The shared-cache graph
path must keep borrowed-tree discovery with one parse and existing cache keys.
The parser service's waiter coalescing stays unchanged; direct discovery already
uses the external grammar loader's caching and lifecycle behavior.

## Ordered checklist

1. Capture pre-change discovery items/reports and all built-in provider/cache
   signatures, including static RSpec spans, forced regex and unavailable parser
   behavior. Preserve exact provider IDs, vocabulary, ordering and logical paths.
2. Move neutral primitives once and retain existing public imports/types/methods.
   Built-in extractor class names are cache inputs: preserve their legacy values
   explicitly while retaining actual class identities for third-party extractors.
3. Add an independent minimal native consumer using only copied Porting sources
   and declared optional shards. Reject transitive application dependencies and
   undeclared dependencies even if the checkout contains them.
4. Characterize native/static-framework discovery, regex and unsupported/failed
   capabilities, borrowed-root lifetime, repeated/concurrent calls, overlapping
   directories and unchanged signatures/output bytes. Preserve existing cache,
   native and CLI tests plus stdlib-only boundary checks.
5. Mechanically move the curated `extractFromTree` Crystal reference to the
   implementation symbol. Do not alter row status, identity or parser policy.
6. Run full, standalone, minimal native, server build, Python and strict parity
   gates; update all handoffs and commit this completed feature atomically.

## Baseline and continuity

Before M11a: lint 219 files and installed skill verification/strict inventory
867, source 867, tests 1,603 pass with cached native v0.3.5. The first full
baseline exposed an unordered retry-coalescing spec (`async_cache_spec.cr:258`):
its spawned writers could enqueue in reverse order. A separate maintenance fix
adds dispatcher enqueue barriers without weakening the exact two-write/latest
assertions or either waiter. The repaired suite passes all 1,821 examples, lint
219 and server no-codegen; focused cache specs pass seven examples.

Next: M11b parser/cache backend extraction, then M11c standalone command and
canonical skill adoption. Those require their own dependency audits and may be
split further before implementation. M11 and M12 remain incomplete. No global
installation, release, vendor bump or live ledger migration is authorized here.
Leave `issues/chiasmus-1.md` untouched and unstaged.

## Final evidence

[Native backend decisions](design/porting-native-discovery-m11a.md) record the
implemented APIs, dependencies and compatibility rules. `make lint` passes 248
files; `make test` passes 1,824 examples with zero failures/errors/pending. Core
standalone passes 97 examples, isolated stdlib consumer and two dependency checks.
`make test-porting-native` passes two rejection tests plus isolated native
execution across two checkout roots, native/RSpec, regex and failed capability
cases, matching all 19 provider signatures. Focused hosted discovery/cache/CLI/
RSpec checks pass 164 examples. Server no-codegen and 46 Python tests pass.
Installed skill verification and strict inventory/ref 867, source 867, tests
1,603 pass with cached native v0.3.5. No assertions were weakened.

Seven freshly compiled pre/post CLI cases match stdout/stderr/exit status;
existing cache reuse preserves the old payload sentinel/hash without rewriting.
Chiasmus and standalone callers share the exact default pipeline and types;
third-party class cache identities remain actual class names. Only the curated
`extractFromTree` Crystal ref/note and the pre-existing evaluator lint exclusion
move mechanically. No production ledger, vendor, parser/kind/identity policy,
dependency manifest, compiler floor or release change.

Continue with [M11b parser/cache extraction](porting-module-m11b.md); M11 and M12
remain incomplete.
