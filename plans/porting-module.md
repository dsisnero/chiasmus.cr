# Porting module extraction and deterministic workflow

## Where we are

**Status (2026-12-13):** M1–M11 and M12a are complete.
Naming/rules, generic discovery, identity and inventory reads have a standalone
entrypoint. [M1](porting-module-m1.md), [M2](porting-module-m2.md) and
[M3](porting-module-m3.md) record the boundary, shared execution, static RSpec
provider and pinned regex comparison. [M4](porting-module-m4.md) adds canonical
JSON inventory reads, lossless legacy adapters and a measured storage decision.
[M5](porting-module-m5.md) adds portable matching, surfaces, inventory joins and
reports with unchanged legacy bundle bytes.
[M6](porting-module-m6.md) adds typed transactional updates through a separately
required SQLite adapter, with revision conflicts, idempotent receipts and tested
process-crash recovery. The curated TSV remains authoritative.
[M7](porting-module-m7.md) adds captured-input verification, strict executed
collection, freshness and a separate immutable receipt store. Ordinary edits
and recorded legacy claims remain distinct from verification evidence.
[M8](porting-module-m8.md) adds read-only assessment and atomic evidence-checked
completion through explicit schema-v2 opt-in. The completion certificate binds
the exact resulting ledger image and rechecks current external evidence.
[M9](porting-module-m9.md) adds explicit reviewed baseline/identity migration.
[M10](porting-module-m10.md) adds shared heuristics and immutable evidence-aware
planning inputs, dependency/cycle diagnostics and advisory freshness.

**Current focus:** [M12b archive/release adoption](porting-module-m12b.md).
The standalone `Porting` library/CLI is usable; Chiasmus adapters remain compatible.
The source package is `porting` 0.1.0; remote publication ownership remains open.

**Current implementation:** [M11a optional native discovery](porting-module-m11a.md)
and [M11b1 standalone persistent cache](porting-module-m11b1.md) are complete.
[M11b2 parser lifecycle/configuration](porting-module-m11b2.md) is complete.
[M11b3 typed extraction/facts](porting-module-m11b3.md) is complete.
[M11c standalone command/source-wrapper adoption](porting-module-m11c.md) is complete;
[M11](porting-module-m11.md) is closed. [M12a](porting-module-m12a.md) adds real Shards
installs and deterministic source export; local API and CLI repo smokes pass.
Read [the design](design/porting-module.md) before
touching source. A directory move that still requires the Chiasmus application
does not close the boundary phase.

The previous operational prerequisite is complete: [v0.3.5](https://github.com/dsisnero/chiasmus.cr/releases/tag/v0.3.5)
published after Linux, macOS and Windows archive smoke checks passed. Its Ruby
facts fix does not add RSpec discovery. Keep downstream regex inventories active.

## Outcome

Crystal Forge should call a deterministic library/CLI for discovery, inventory
maintenance, mapping, verification, completion and work planning. An agent can
write code and propose changes; the engine validates inputs, applies explicit
commands and records evidence. None of these operations requires an LLM.

Examples of the intended public facade:

```crystal
project.discover_tests(request) # static AST discovery, with capability status
project.update_id(id, patch, expected_revision: revision, operation_id: request_id)
project.verify(id, profile: profile)
project.check(id, profile: profile)
project.complete(id, evidence: evidence, expected_revision: revision,
  operation_id: request_id)
```

M6 implements project reads, `update_id`, dry runs and receipt/history lookup;
M7 composes a project reader through `Verification::Verifier` for verification
and freshness. M8 adds `Completion::Service` for check/dry-run/complete/receipts.
The unified facade and other methods remain proposed. Long-running operations return
`Channel(Outcome(T))`; callers receive a typed result. Updating a row is distinct
from renaming its ID. Completion is an evidence-checked state transition, with
specific rejection reasons, rather than an unchecked status assignment.

## Scope

| Area | Direction |
| --- | --- |
| Discovery, framework providers and source/test manifests | Move into the porting module through one shared extraction coordinator. |
| Identity, ledgers, rule data, reconciliation and typed surfaces | Move existing implementations behind the new API, preserving external identities. |
| Completion and port work planning | Separate compatibility reports from the new verified command workflow. |
| Facts, typed declarations, snapshots and cache | Define portable contracts and adapters; untangle shared graph dependencies before moving implementations. |
| Crystal Forge Ruby/Python/shell tools | Gradually become thin clients of the engine; keep install/bootstrap and skill guidance in Crystal Forge. |
| Chiasmus MCP, LLMs, solvers, search and general graph analyses | Remain application responsibilities; consume porting APIs through adapters where needed. |

Existing identity and extraction work is reused. See the implementation checkpoint
in [unified extraction and identity](design/unified_extraction_and_port_identity.md);
this plan changes ownership and delivery order, not the meaning of existing IDs.

## Ordered implementation phases

Each unchecked row is a separate feature/commit. Preserve existing contracts
before introducing stronger behavior. Later phases may be split into smaller
feature commits if their dependency audit shows the stated outcome is too broad.

| Phase | Deliverable | Prerequisites and exit evidence |
| --- | --- | --- |
| M1 [x] | Library boundary and portable leaf contracts | Add `src/porting.cr`, domain records and a real existing leaf such as naming/rules. Compile a consumer requiring only `porting`; enforce no Chiasmus application imports. Capture existing CLI, identity, mapping and completion fixtures. |
| M2 [x] | Shared discovery extension contract | Portable contexts, augmenter registry, explicit result states and `discover_tests`; native/shared-cache/CLI adapters use one coordinator with parser lifetime, one-parse, cache invalidation and identity characterization. [Evidence](porting-module-m2.md). |
| M3 [x] | RSpec static provider | Reviewed AST forms, occurrences/spans, explicit scope and dynamic diagnostics; native/CLI/cache/package smoke plus pinned 453-row comparison (452 exact matches, one regex helper, zero new IDs). [Evidence](porting-module-m3.md). No parser migration. |
| M4 [x] | Identity and inventory read/storage API | Portable v1 identity and exact scope/alias policy; immutable inventory reads, canonical JSON schema and lossless legacy archive adapter. [Evidence](porting-module-m4.md) and [storage decision](design/porting-storage-m4.md) record measured JSON/SQLite/Prism results, numeric/dependency limits and the M6 transaction prototype. No migration. |
| M5 [x] | Reconciliation service | Portable matching, inventory joins, surface records/parser/comparisons and bundle projections; strict diagnostic service plus legacy graph adapters. [Evidence](porting-module-m5.md) records exact owner/overload policy, reviewed concepts and 14 unchanged TSV/Prolog/JSONL artifacts. |
| M6 [x] | Transactional `update_id` | Typed row patches, project-wide revisions, optional SQLite transactions, preserved raw imports and atomic history/receipts. [Evidence](porting-module-m6.md) and [decisions](design/porting-transactions-m6.md) cover overlapping fibers, independent writers, conflicts, retries, failed writes and interrupted commits on local/external storage. Ordinary patches cannot certify completion. |
| M7 [x] | Verification and evidence | Explicit profiles, captured input snapshots, bounded optional process runner, strict selected-test collection, immutable SQLite sidecar receipts and freshness. [Evidence](porting-module-m7.md) and [decisions](design/porting-verification-m7.md) record platform/trust limits, cancellation, process cleanup and restart. No completion transition. |
| M8 [x] | `check` and `complete(id)` | Exact per-ID policies, structured findings, final evidence/input guards, atomic completion and certified post-image assessment. [Evidence](porting-module-m8.md) and [decisions](design/porting-completion-m8.md) record explicit v2 opt-in/upgrade, shared command identity, rollback/crash tests and protected legacy claims. |
| M9 [x] | Baseline refresh and explicit identity migration | Depends on M4/M6. Reproducible drift reports, additions/removals, alias migration and candidate rebases. Preserve decisions only for exact surviving or explicitly reviewed mapped identities; retain retirement evidence. |
| M10 [x] | Deterministic work planning | Depends on M5/M8/M9. Move port-specific planning behind explicit inputs, dependency constraints and stable tie-breaks. Structural graph scores remain explainable priorities; they cannot certify completion. |
| M11 [x] | Standalone backends and CLI/skill adoption | Remove the temporary dependency on Chiasmus-hosted graph/cache adapters. Move neutral extraction primitives once, expose standalone CLI commands and migrate canonical skill wrappers with equivalence tests. Keep old Chiasmus commands available during a documented transition. |
| M12 [ ] | [Extract and release a shard](porting-module-m12.md) | Standalone consumer/CI builds and runs without Chiasmus, Crig, MCP, Z3 or SWI-Prolog. Publish compatible schemas/capabilities and verified archives, then point Chiasmus and Crystal Forge at the released dependency. |

M1/M2 precede new RSpec work so the first provider exercises the intended boundary.
Only the `Tests` augmentation surface is implemented initially. Additional
surfaces require a concrete consumer and contract fixtures, not empty hook sets.
Runtime framework collection is a separate optional capability.

## Migration and evidence rules

- Storage is format-neutral; new projects need not use CSV/TSV. Evaluate
  `dsisnero/prism` with Arrow/Parquet in M4. Existing curated files remain
  authoritative until an explicit, validated migration; keep compatible
  import/export, identities and evidence. Typed APIs do not expose a mandatory
  dataframe or file format.
- Preserve parser mode, kind vocabulary, file scope, existing IDs and public
  output formats. A namespace/file move never authorizes a parser/identity change.
- Mechanically update affected Crystal symbol refs when implementation files
  move, and run strict ref validation. Do not regenerate or replace upstream
  source/test manifests merely because local code moved.
- Preserve all existing curated statuses while introducing derived verification
  state. A fresh scan may report stale evidence; it does not silently rewrite
  human decisions or treat old claims as newly verified.
- Keep legacy read-only completion behavior under characterization. The new
  verified command API applies the stronger evidence contract explicitly.
- Reject absent required capabilities, failed scans and stale evidence. An empty
  result is successful only when the requested capability ran successfully and
  its scope is known.
- Move implementations and their characterization specs together. Avoid parallel
  copies in Chiasmus, the new module and installed skill scripts.

## Validation and extraction gate

For each implementation feature, follow [AGENTS.md](../AGENTS.md): failing
characterization first, appropriate focused checks, `make lint`, `make test`,
affected inventory refs and an atomic commit. This roadmap is a local extension;
planning alone changes no TypeScript inventory rows.

Required architecture checks accumulate with the implementation:

1. The library entrypoint and independent fixture consumer compile without
   requiring the Chiasmus application; inspect direct and transitive dependencies.
2. Native, cached and CLI discovery share provider selection, diagnostic semantics
   and parser ownership. Provider/config changes invalidate affected caches.
3. Run identical fixtures under different checkout roots, repeated runs and
   concurrent callers. Normalize only explicitly volatile receipt fields.
4. Test evidence freshness after source, target, test, configuration, command and
   relevant tool/provider version changes. Test zero collected tests separately
   from passing tests.
5. Exercise transaction conflicts, repeat operation IDs, interrupted writes,
   recovery and failed completion with no ledger mutation.
6. Keep TSV/Prolog/JSONL compatibility fixtures and all prior assertions.
7. Before shard extraction, build from its own minimal manifest in clean CI,
   run standalone CLI/provider/ledger scenarios, and verify Linux/macOS/Windows
   release archives and legacy Chiasmus forwarding commands.

## Planning checkpoint

M1–M10 establish the standalone boundary, discovery, inventory reads,
reconciliation, transactional updates, executed verification and guarded
completion, baseline refresh, reviewed identity migration and deterministic
planning. M11a/M11b add native discovery, caching, isolated parsing and typed
projections; M11c adds verified local commands and committed canonical source adoption. M12a source packaging is complete; M12b remains open. Existing code gates at release
commit `ff7e0ca` passed on 2026-12-03: lint 169 files, tests
1,653 examples with zero failures/errors/pending, and no-codegen server build.
Release contract tests passed (11 workflow, 10 manifest, 16 smoke); the published
v0.3.5 archive matrix passed all three platforms. Those results describe the
release implementation. [M1's checkpoint](porting-module-m1.md) records its
independent boundary and compatibility evidence. [M2's checkpoint](porting-module-m2.md)
records the generic contract; [M3's checkpoint](porting-module-m3.md) records the
exact downstream comparison. [M4's checkpoint](porting-module-m4.md) records the
schema and compatibility guarantees. [M5's checkpoint](porting-module-m5.md)
records current 1,753-example gates and the strict/legacy reconciliation contracts.
[M6's checkpoint](porting-module-m6.md) records 1,764-example gates, the optional
SQLite adapter and recovery evidence. [M7's checkpoint](porting-module-m7.md)
records 1,778-example gates, captured verification, cancellation and durable
receipt restart. [M8's checkpoint](porting-module-m8.md) records 1,789-example
gates, explicit completion capability and commit-boundary recovery.
[M9's checkpoint](porting-module-m9.md) records byte-pinned proposals, explicit
schema-v3 publication, retirement history and reviewed alias migration.
[M10's checkpoint](porting-module-m10.md) records 1,821-example gates, 13 unchanged
planner artifacts and explicit evidence/dependency planning contracts.
[M11a's checkpoint](porting-module-m11a.md) records 1,824-example gates, the
isolated native consumer and unchanged cache/provider/CLI contracts.
[M11b1's checkpoint](porting-module-m11b1.md) records 1,825-example gates and
standalone cache/row-byte/lifecycle compatibility. [M11b2](porting-module-m11b2.md)
records parser gates; [M11b3](porting-module-m11b3.md) records 1,833-example gates,
four-language typed adapters and real-repo projections. [M11c](porting-module-m11c.md)
records five CLI variants, 1,833 full-suite gates and wrapper commit `89597f1`.
[M12a](porting-module-m12a.md) records 123 installed-package specs; M12b is next.
