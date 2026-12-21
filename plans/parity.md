# Chiasmus Crystal Parity Plan

## Where we are

**Ruby inventory fixes (2026-12-16):** configured Ruby discovery captures modules
and assigned constants with lexical ownership and keeps RSpec source occurrences (v2).
Legacy APIs remain unchanged; these extensions have no TypeScript ledger rows.
Release v0.3.7 repairs isolated grammar-fixture lookup and Windows archive naming
found in the v0.3.6 gates; existing tags are retained. See
[Ruby semantics](../docs/PORTING-CLI.md#ruby-source-inventories) and [RSpec evidence](rspec-source-inventory.md).

**C# prebuilt grammar loading (2026-12-20):** explicit prebuilt grammar paths now
load the `tree_sitter_c_sharp` symbol from `libtree-sitter-csharp` in both the
standalone and hosted parser gateways. Spec:
`spec/porting/csharp_grammar_spec.cr`.

**SML discovery (2026-12-20):** `SmlExtractor` adds discovery-only Standard ML
and SML/NJ support for `.sml`, `.sig` and `.fun` sources through the
`tree-sitter-sml` grammar. It emits signatures, structures/functors, types,
constructors/exceptions and values/functions with lexical module qualification
while excluding expression-local `let` declarations. No TypeScript ledger rows
changed; there is no typed SML adapter. Spec:
`spec/porting/native_discovery_sml_spec.cr`.

**Current focus:** M12b archive verification and the new `dsisnero/porting` app are in progress.
User direction: the sibling app depends on Chiasmus; Chiasmus must not depend on it.
The engine remains single-owned in this repository. M12a source packaging is complete.
[M12a evidence](porting-module-m12a.md) records the package/export/installation/CI delivery;
[M12b](porting-module-m12b.md) owns the candidate, actual platform gates and app publication.
M11c is complete at `b993a7f`.
[M11c evidence](porting-module-m11c.md) and [command decisions](design/porting-cli-m11c.md)
record the actual CLI/config workflow and committed Crystal Forge change `89597f1`.
Follow [M12 independent shard/release packaging](porting-module-m12.md).
M11b3 configured typed extraction/facts is complete at `a62ba2c`.
[M11b3 evidence](porting-module-m11b3.md) and [typed decisions](design/porting-typed-extraction-m11b3.md)
record the four-language adapter, actual-tree queries, projections and cache guards.
M11 is complete for local CLI and canonical source adoption. No public package is claimed.
M11b2 is complete at `ac65fd9`.
[M11b2 evidence](porting-module-m11b2.md) and [parser decisions](design/porting-parser-m11b2.md)
record explicit offline grammar configuration, the shared service and compatibility.
Prerequisite lifecycle repair is `f03e408`; the
[M11b3 handoff](porting-module-m11b3.md) records the typed delivery.
Run `make verify-porting-cli-repo` for the actual command smoke;
`make verify-porting-repo` checks the library API. Both are read-only.
M11b1 is complete at `bffa3e3`.
[M11b1 evidence](porting-module-m11b1.md) and [cache decisions](design/porting-extraction-cache-m11b1.md)
record shared persistence, isolated row-byte compatibility and asynchronous calls.
The [M11b2 handoff](porting-module-m11b2.md) records the parser delivery.
The native/typed backends and standalone command are available locally.
M11a is complete at `72875a4`.
[M11a evidence](porting-module-m11a.md) and [native decisions](design/porting-native-discovery-m11a.md)
record the shared backend, compatibility facade and isolated native consumer.
The [M11b handoff](porting-module-m11b.md) records the completed backend sequence.
[M11](porting-module-m11.md) is complete; installed skills and published caches are untouched.
M10 is complete at `1e44b01`. Prerequisite cache-test ordering was repaired in
`53ca9a5` without weakening either waiter or the exact latest/two-write assertions.
M9 is complete at `00d01e1`.
[M9 evidence](porting-module-m9.md) and [refresh decisions](design/porting-refresh-m9.md)
record byte-pinned proposals, reviewed schema-v3 publication and retirement history.
The [porting module roadmap](porting-module.md) owns this phase. M8 is complete at `892bd0a`.
[M8 evidence](porting-module-m8.md) and
[completion decisions](design/porting-completion-m8.md) record exact policy
assessment, explicit schema-v2 opt-in, final guards and certified post-images.
M7 is complete at `63843bc`.
[M7 evidence](porting-module-m7.md) and
[verification decisions](design/porting-verification-m7.md) record captured inputs,
bounded execution, strict collection, freshness and immutable sidecar receipts.
M6 is complete at `dccd5d0`.
[M6 evidence](porting-module-m6.md)
and [transaction decisions](design/porting-transactions-m6.md) record the API,
project-wide revisions, raw import preservation and process-crash recovery.
[M5 evidence](porting-module-m5.md) records portable reconciliation, surfaces,
joins and reports; all 14 CLI baseline artifacts remain byte-compatible.
[M4](porting-module-m4.md) (`3bc693e`) established canonical inventory reads and
[the storage decision](design/porting-storage-m4.md). [M3](porting-module-m3.md)
added static RSpec; [M2](porting-module-m2.md) and [M1](porting-module-m1.md) established the boundary.
Next is M12 packaging; local commands are usable and verified. Writes and guarded
completion target explicitly seeded/enabled stores; the curated TSV remains
authoritative. Structural matches and recorded status are not verified evidence.
Keep downstream regex inventories active until a reviewed parser migration.

**Baseline gates (2026-12-13, M12b):** `make lint` passes (270 files); `make test` passes
(1,833 examples, 0 failures/errors/pending); no-codegen server build passes.
`make test-porting` passes the isolated consumer, dependency rejection tests and
97 standalone specs; the optional native gate passes two rejection tests and
an isolated consumer with exact native/regex/failure outputs and 19 signatures.
The optional cache gate passes two rejection tests, legacy schema/raw-row replay,
input/directory capture, concurrent writers, lease/shutdown and contention checks.
The optional parser gate passes two rejection tests, isolated configurations and
reset/timeout/ownership checks. The typed gate passes two rejection tests and
four-language JSONL/facts/surfaces/cache/isolation checks. Real-repo smoke finds
45 native items, 7 typed declarations, 5 surfaces, 19 declaration-fact rows and
867 ledger rows, proves cold/warm caching and leaves source/ledger unchanged.
All 13 planner artifacts and seven pre/post discovery CLI cases remain byte-identical. Twenty-six SQLite adapter specs pass on normal local temporary
storage and the external SSD, including independent writers, pre/post-COMMIT
process aborts, receipt restart, guarded completion and reviewed baseline migration. The native process backend
runs on macOS; its Linux branch passes a semantic compile. Strict inventory/ref validation passes (867 items), plus
source parity 867 and test parity 1,603 with `chiasmus-tree-sitter` (cached v0.3.5).
Python comparison/release tests (46) and existing bundle/cache fixtures pass.
Package export/workflow contracts add 14 passing tests (60 combined), plus actionlint.
Real Shards path and cold/offline local-Git installs pass; installed optional
profiles pass backend/CLI fixtures and all 123 standalone/storage specs. Local
optional installs use explicit path overrides; CI resolves pinned profiles online.
The platform/floor matrix is authored and validated, not remotely executed.
The independent CLI gate passes five build variants, two rejection probes, strict
scopes/Ruby RSpec, typed cache replay and the actual fixture workflow. Both repo
smokes pass. Crystal Forge `89597f1` passes 44 Python tests, existing Ruby suites
(24 runs/191 assertions) and the actual CLI workflow through a separate complete
manifest-verified local bundle; no immutable release cache was replaced.
The full suite uses normal system temporary storage; it requires localhost
fixture binding outside the sandbox. No assertions were weakened.
No TypeScript inventory rows, parser choice, dependency manifest or identity scheme changed.
Configured-only Ruby selector ordering is corrected; legacy queries remain unchanged.
[v0.3.5](https://github.com/dsisnero/chiasmus.cr/releases/tag/v0.3.5) is published
([archive workflow](https://github.com/dsisnero/chiasmus.cr/actions/runs/47183619418)).
It fixes Ruby facts; the new RSpec provider is local and awaits release. Existing pinned
or offline v0.3.4 caches need an explicit toolchain update.
**Next up** (take the first unchecked item):

1. [x] Implement M5: portable reconciliation and compatible reports;
   see [the checkpoint](porting-module-m5.md). No migration.
2. [x] Implement M6: typed `update_id` patches, revision checks, recoverable
   commits and idempotent receipts. Ordinary patches cannot certify completion.
3. [x] Implement M7: explicit verification
   profiles, bounded execution, immutable evidence receipts and freshness.
4. [x] Implement M8: read-only assessment,
   explicit completion policy and recoverable evidence-checked `ported` writes.
5. [x] Implement M9: reproducible refresh proposals and explicit reviewed
   identity migration, preserving history. See [the checkpoint](porting-module-m9.md).
6. [x] Implement M10: deterministic work planning; see [the checkpoint](porting-module-m10.md).
7. [x] Implement [M11a optional native discovery](porting-module-m11a.md).
8. [x] Implement [M11b1 standalone persistent cache](porting-module-m11b1.md).
9. [x] Implement [M11b2 parser lifecycle/configuration](porting-module-m11b2.md).
10. [x] Implement [M11b3 typed extraction/facts](porting-module-m11b3.md).
11. [x] Implement [M11c standalone commands and source-wrapper adoption](porting-module-m11c.md).
12. [ ] Finish [M12b archive/release adoption](porting-module-m12b.md);
    [M12a source packaging](porting-module-m12a.md) is complete.
13. [ ] Port upstream's lazy embedding-dimension discovery (`tryDimension` in
   `vendor/chiasmus/src/search/engine.ts`). The Crystal engine reads
   `model.ndims` up front, so any Ollama embedding model outside crig's known map
   (`all-minilm`, `nomic-embed-text`) resolves to 0 and fails the cache check.

**Gotchas:**

- `vendor/chiasmus` is a git submodule, so the git pointer is authoritative,
  not a locally modified checkout: check `git ls-tree HEAD vendor/chiasmus`.
- This checkout is on an exFAT-style volume that produces `._*` AppleDouble
  sidecars. `make format`, `make lint`, and `make test` strip them first;
  recovery commands live in `docs/resuming.md`.
- `AGENTS.md` points parity checks at the current installed skill scripts.
  On 2026-12-01 all three TypeScript gates passed using cached Chiasmus `v0.3.4`.
  The canonical Crystal Forge Ruby kind fix shipped in `v1.13.1` (`57c8615`).
  Skill and binary toolchain versions are distinct; published caches are immutable.
- `bin/chiasmus` is a local artifact, not a supported release binary: after a
  SWI-Prolog upgrade it fails to load (`libswipl.10.dylib` vs an installed
  `swi-prolog 11`). Run `make build` before using it for end-to-end checks.
- The skill library at `~/.config/chiasmus/skill_templates.json` is user state:
  a locally crafted template changes `chiasmus_skills` counts. Specs that count
  templates construct the server with an isolated `chiasmus_home` (P85).
- `plans/inventory/*.metadata.json` is machine-local (absolute discovery paths)
  and gitignored; only the TSVs are tracked.

## Current inventory and implementation status

P85 reconciled the TypeScript source ledger at `e3e8aa5` (upstream `0.1.40`):
867 source declarations and 1,603 tests. The curated ledger and generated
manifests remain in [inventory/](inventory/). Crig and crolog substitutions remain
intentional divergences recorded per row. Discovery, facts, reconciliation and
completion CLIs are local extensions and do not add TypeScript inventory rows.

## Completed tooling repair (P86)

The lrama.cr report identifies empty Ruby definition facts from cached v0.3.4,
a downstream curated Ruby filter dropping native `interface` declarations, and
vacuous completion on zero applicable items. Preserve the downstream regex
vocabulary, scope, and IDs; parser migration requires separate review.

Implementation detail and verification are recorded in
[the completed Ruby tooling repair](ruby-tooling-repair.md). The active
[module roadmap](porting-module.md) owns the next porting/discovery work;
embedding-dimension discovery remains a separate Chiasmus backlog item.

## Porting module separation (M1–M10 complete)

[Roadmap and phase gates](porting-module.md) cover discovery/framework providers,
identity, ledgers, reconciliation, verification, completion, planning, skill
adoption and eventual shard extraction. [Design and ownership map](design/porting-module.md)
define the one-way dependency boundary and proposed `update_id` / `complete`
semantics. [M1](porting-module-m1.md) moves the first reusable leaf and preserves
legacy API/output contracts. [M2](porting-module-m2.md) adds shared test discovery
contracts and strict tests-only reports. [M3](porting-module-m3.md) adds static RSpec;
inventory rows and parser choices are unchanged. [M4](porting-module-m4.md) adds
identity/read APIs and the canonical schema with legacy compatibility.
[M5](porting-module-m5.md) adds reconciliation services and report projections.
[M6](porting-module-m6.md) adds transactional updates through an optional SQLite
adapter; [M7](porting-module-m7.md) adds execution, receipts and freshness.
[M8](porting-module-m8.md) adds assessment and guarded completion;
[M9](porting-module-m9.md) adds reviewed refresh/migration;
[M10](porting-module-m10.md) adds deterministic planning;
[M11a](porting-module-m11a.md) adds the optional native backend;
[M11b1](porting-module-m11b1.md) adds standalone caching;
[M11b2](porting-module-m11b2.md) adds isolated parsing and
[M11b3](porting-module-m11b3.md) adds configured typed adapters;
[M11c](porting-module-m11c.md) adds commands and canonical source-wrapper adoption.
[M12a](porting-module-m12a.md) adds independent source packaging/installations;
M12b release adoption is next. No live ledger migration occurred.

## Completed phases and reference material

[Preserved phase history, inventory checkpoints, feature matrices, and grammar
coverage](parity-history.md) contains the completed P0–P85 evidence and older
inventory snapshots. It is historical; use this handoff and the curated ledger
for current state. No completed phase was rewritten during the split.
