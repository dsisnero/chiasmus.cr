# A standalone-capable porting engine

**Status:** staged design, updated 2026-12-13. M1–M11 and M12a are implemented;
[the module roadmap](../porting-module.md) tracks the remaining proposed APIs.
Engine namespace: `Porting`, owned by Chiasmus. The separate `dsisnero/porting`
app depends on Chiasmus; the reverse dependency and engine duplication are forbidden.
The `porting` 0.1.0 engine export is an internal packaging/verification input.

[M6 transaction decisions](porting-transactions-m6.md) describe the implemented
ordinary update API and optional SQLite adapter.
[M7 verification decisions](porting-verification-m7.md) describe implemented
captured-input execution, receipt sidecars and freshness.
[M8 completion decisions](porting-completion-m8.md) describe implemented
read-only assessment, exact policy/evidence coverage and transactional completion.
`Verification::Verifier` and `Completion::Service` compose a project reader with
explicit configuration; the M11c command adapter composes these same services
through versioned project/request inputs.
[M9 refresh decisions](porting-refresh-m9.md) describe implemented byte-pinned
baseline proposals and explicit reviewed identity migration through opt-in SQLite v3.
[M10 planning decisions](porting-planning-m10.md) describe implemented shared
heuristics, explicit work constraints, evidence-aware readiness and freshness.
[M11a native discovery decisions](porting-native-discovery-m11a.md) describe the
implemented optional backend and shared compatibility entrypoints.
[M11b1 cache decisions](porting-extraction-cache-m11b1.md) describe the implemented
optional extraction/bundle store with shared hosted persistence and async use.
[M11b2 parser decisions](porting-parser-m11b2.md) describe shared lifecycle and
explicit offline grammar configuration. [M11b3 typed decisions](porting-typed-extraction-m11b3.md)
record configured four-language projections. [M11c command decisions](porting-cli-m11c.md)
record verified commands and committed canonical source adoption.
[M12a](../porting-module-m12a.md) exports the single canonical implementation with
actual Shards installation proof; M12b archive/release adoption is next.

## Boundary and dependency direction

Place the reusable library in `src/porting/` with `src/porting.cr` as its public
entrypoint. Chiasmus depends on this library through compatibility adapters.
The engine core does not import Chiasmus, Crig, MCP, embeddings or solver sessions.
Parser, storage, verification and report implementations sit behind explicit
interfaces; syntax-only test discovery does not need framework runtimes.

```mermaid
flowchart TD
  Skill["Crystal Forge skill wrappers"] --> CLI["Porting CLI / existing CLI adapters"]
  App["Chiasmus application adapter"] --> API["Porting::Project API"]
  CLI --> API
  API --> Core["Identity, ledger, mapping, evidence, completion"]
  API --> Backends["Discovery / storage / verification backends"]
  Backends --> TS["Tree-sitter + framework augmenters"]
```

During migration, a Chiasmus-hosted adapter can project existing graph values into
portable contracts and implement a backend interface. The core never imports
that adapter. It must ultimately be replaceable by standalone backends before
the shard extraction gate closes. Do not maintain a second semantic IR or copy
whole graph algorithms to manufacture dependency independence.

## Current ownership map

| Current implementation | Intended ownership and migration |
| --- | --- |
| `src/chiasmus/parity.cr` | M4 delegates inventory loading and aliases its legacy row to the portable core. Report/structural analysis, joins, completion policy and CLI remain to be separated. |
| `src/chiasmus/parity/{naming,rules,reconcile,surface,port_concepts}.cr` | M1 moved naming/rules; M5 moves matching, surfaces, inventory joins and reviewed-concept/report policy. Hosted adapters preserve graph/file entrypoints and output contracts. |
| `src/chiasmus/{complete,plan}.cr` | Porting completion and work-planning services; move CLI parsing/rendering to adapters. |
| `src/chiasmus/discovery{.cr,/}` and `language_registry.cr` | M2 supplies portable contracts and a hosted coordinator; M3 adds static RSpec. Standalone parser backends remain later work. Preserve existing language contracts. |
| `graph/{declaration_identity,file_extraction,span,port_dom,ir}.cr` | M4 aliases identities/span; M5 aliases neutral PortDOM leaves and signature parser. Native extraction, typed-file loading and graph/IR lowering remain hosted without a second semantic graph. |
| `graph/{extractor,cache,sqlite_cache_store,facts,facts_snapshot}.cr` and language walkers | Shared extraction/storage/projection boundary; reuse the existing SQLite payload store through a portable adapter and keep general Chiasmus graph consumers working. |
| `parity/bundle_cache.cr`, `utils/config.cr`, `utils/atomic_file.cr`, bounded work and directory scanning | Move porting configuration/contracts and introduce reusable adapters; separate app configuration and avoid importing the server utility umbrella. |
| `src/chiasmus_{discover,facts,parity,plan,complete}.cr` | Preserve executable names/options/exit codes initially as thin adapters. |
| Crystal Forge inventory generators/checkers, kind policy, migration and drift scripts | Move deterministic domain behavior into the engine in tested slices; leave bootstrap, installation and skill instructions in the canonical skill repo. |
| Toolchain resolver, archive manifests and grammar management | Preserve verified packaging during transition; make standalone toolchain capabilities explicit before changing resolver ownership or release locations. |
| MCP tools, LLM/formalization/solver flows, semantic search and app graph analyses | Remain Chiasmus concerns; use engine results through explicit adapters as needed. |

Proposed layout, introduced incrementally rather than as empty directories:

```text
src/porting.cr
src/porting/
  model/          # identity, baseline, spans, occurrences, mappings
  discovery/      # context, coordinator, capabilities, augmenters
  ledger/         # typed rows, store interface, TSV adapter, transactions
  reconciliation/ # rules, joins, typed surface checks
  verification/   # profiles, runners, evidence and freshness
  completion/     # policy evaluation and guarded transitions
  planning/       # drift, work dependencies and deterministic priorities
  adapters/       # tree-sitter, cache, filesystem, legacy formats
  cli/            # machine API and compatibility entrypoints
```

## Discovery and framework extension API

Use `discover_tests(context)` as a convenience facade over a small common
`DiscoveryAugmenter` contract: provider ID/version, language, surface and
`discover(context) -> AugmentationResult`. Initially the only surface is
`Tests`; RSpec is the first provider. Ruby can compose RSpec and Minitest
providers without changing language parsing or adding conditionals to the CLI.
Jest/Vitest, pytest/unittest and language-native test conventions can follow
when their own fixtures and policies are available.

The immutable context carries source text, logical path, language/grammar,
resolved options and access to the existing parsed tree/query helpers.
The owning parser/tree stays alive until all providers finish. Providers return
copied values/spans; they cannot retain AST handles or enqueue later AST access.
The coordinator is shared by direct discovery and graph/cache extraction.
Existing extractors that override `extract`, including Rust, cannot bypass it.

Providers emit candidates with source spans, display names, framework metadata,
owner/group context and extraction provenance. Shared identity code constructs
public IDs using an explicit projection policy. Keep distinct source occurrences;
report legacy ID collisions instead of silently losing separate examples.
Do not prefix group names, decode legacy names differently, or change kind/scope
silently. A reviewed alias/migration artifact resolves intentional differences.

Each result includes items, provider provenance, diagnostics and one of
`ok`, `partial`, `unsupported` or `failed`. Zero items under `ok` is distinct
from unsupported RSpec or a failed grammar query. Capabilities are advertised
per language/framework/surface. Required failed capabilities cannot become a
successful empty scan; optional provider omissions remain visible.

Provider eligibility and test-file scope come from explicit project configuration
and recorded detection rules. Syntax that merely resembles a test is not sufficient
to override that scope. Preserve capability diagnostics through the CLI and cache;
legacy TSV adapters must not turn a required failed provider into exit-zero output.

Static RSpec discovery recognizes reviewed DSL declarations from the Ruby AST.
No RSpec/pytest package or language runtime is required for static providers.
Shared-example definitions/references, interpolated descriptions and generated
cases retain their static provenance/limitations. Static declaration counts are
not runtime example counts. Optional runtime collection requires a separate
explicit runner capability and environment; scanning never implicitly executes
project code.

Registries are injected and read-only during a run. Providers are compiled Crystal
extensions initially; dynamic plugin loading is not required. Extraction stays
bounded and synchronous within each file task. Long-running file/process work
uses the existing bounded fiber/channel patterns; preserve the current
restriction on native parsing across parallel contexts until it is validated.

## Identity, baselines and determinism

Reuse the contracts in [unified extraction and identity](unified_extraction_and_port_identity.md):
occurrence IDs, existing versioned declaration IDs and reviewed port concept
mappings. Legacy inventory `source_id` remains an external key resolved through
explicit aliases. A mapping proposal, even when deterministic, is not reviewed
correspondence and cannot automatically inherit `ported` status.

A baseline records source revision/content manifest, target scope, parser mode,
kind vocabulary, includes/excludes, schema and tool/grammar/provider versions.
Identity and cache inputs include relevant configuration. Deterministic ordering,
path normalization and tie-breaking are specified and tested across checkout
roots and concurrent runs. Timestamps belong to audit receipts, not identity.
Changed inputs invalidate only results whose recorded input dependencies changed.

Use a versioned `ProjectConfig` for source/target roots, baseline binding, parser,
kind/scope policies, enabled providers, verification profiles and storage paths.
The initial Chiasmus adapter translates the current repo parity configuration.
Standalone callers supply an explicit configuration path; changing the existing
configuration location/format is a separate migration. Avoid two independently
writable sources of policy.

Existing curated TSVs remain authoritative until their explicit migration.
New stores are not required to use a delimited format. Preserve supported
statuses, notes, evidence, exact aliases and declared kind/scope metadata across
storage formats. Verification/operation records use versioned schemas. A baseline refresh
produces an explicit changeset: additions start unaudited, removals retain
retirement evidence, and only exact surviving or explicitly mapped IDs carry
decisions forward. Parser/kind/scope changes are migrations, not routine refreshes.

## Storage formats and Prism evaluation

[M4's implemented contract](../porting-module-m4.md) uses canonical `id`,
`subject`, recorded `decision` and structured references rather than legacy
column names. Baseline, scope and provenance are explicit; evidence references
do not establish verification. [The measured storage decision](porting-storage-m4.md)
selects JSON read/interchange support, keeps Prism optional and proposes a SQLite
M6 write prototype. Existing curated data is unchanged.

The 2026-12-04 user preference is to choose a suitable representation rather than
assuming CSV/TSV. [Prism](https://github.com/dsisnero/prism) is the candidate
dataframe/query adapter. Its README and manifest at inspected local revision
`290e6f3` describe Arrow RecordBatch storage, typed schemas, Parquet/IPC interchange
and lazy predicate/projection pushdown. That version requires Crystal 1.22.2+,
above this application's advertised 1.20.2 minimum. Adoption needs an explicit
dependency-floor decision or a separately required adapter; it is not an M2 core
dependency.

Keep `LedgerStore`, discovery reports and evidence APIs independent of Prism
types and delimiters. Prism can implement typed joins, filtering, drift analysis
and coverage aggregation. Evaluate Parquet for immutable discovery/evidence
snapshots and versioned ledger generations, with schema/baseline/provider
metadata and stable identifiers retained. Existing TSV is an import/export
compatibility concern, not a required new storage engine.

M4 must record the format decision using real fixtures: schema/null/unknown
round-trips, duplicate/colliding IDs, nested evidence/metadata, deterministic
ordering, scan/filter/join behavior and deployment compatibility. Preserve
arbitrary legacy metadata losslessly rather than coercing it into guessed types.
Pin the reviewed dependency revisions when the adapter is adopted.

Dataframe operations and Parquet files do not by themselves establish the
`update_id` transaction contract. For Parquet-backed state, design and test
immutable generation writes, expected-revision checks, atomic manifest publication,
locking/journaling, retries and crash recovery. Compare that with a transactional
row store plus Parquet materialized snapshots before selecting an authoritative
backend. Migration requires a verified old/new row-and-evidence comparison; no
existing ledger is silently replaced during discovery work.

## Public commands and transaction semantics

`Porting::Project` is the common facade for library, CLI and later MCP callers.
I/O-heavy operations return `Channel(Outcome(T))`; pure policy evaluation stays
synchronous. Outcomes expose typed failures and actionable criteria. Core services
do not consult ambient environment or process working directory; adapters resolve
those into immutable configuration at project open.

| Command | Contract |
| --- | --- |
| `capabilities` | Describe available providers, versions, surfaces and static/runtime support without executing project code. |
| `discover(request)` / `discover_tests(request)` | Produce scoped, provenance-bearing snapshots and capability diagnostics. |
| `reconcile(snapshot_pair, rules)` | Produce explicit matches/proposals/ambiguities, typed surface findings and input fingerprints. |
| `update_id(id, patch, expected_revision:, operation_id:)` | Validate and atomically update the existing ledger row. Typed patches update refs/notes and allowed workflow states; they cannot rename the ID, change the baseline or bypass completion policy. |
| `migrate_id(old_id, new_id, migration, ...)` | Explicit identity operation with both baselines, reviewed basis and alias/history retention. Never a fuzzy-name guess inside `update_id`. |
| `verify(id, profile:)` | Run explicit configured checks in a bounded runner and produce evidence receipts. No commands run merely from reading/discovering a project. |
| `check(id, profile:)` | Read-only assessment returning satisfied/unmet criteria and evidence freshness; does not trust stored status alone. |
| `complete(id, evidence:, expected_revision:, operation_id:)` | Revalidate the current policy and evidence, then commit `ported` plus its receipt as one recoverable transaction. Failure leaves the ledger unchanged. |
| `refresh(baseline_request)` / `plan(snapshot)` | Produce deterministic candidate rebases and dependency-ordered work; neither silently applies status or identity changes. |

An `UpdatePatch` has a closed set of fields; `status=ported` is accepted only
through completion. Recording a divergence or skip uses an explicit decision
operation with rationale, not a fabricated completion receipt. Existing statuses
remain readable and are not automatically rewritten during migration.

Writes use expected-revision checks, project-scoped in-process/interprocess
coordination, atomic replacement and a recoverable transaction journal. A stale
revision returns a conflict. A repeated operation ID with the same request
returns the prior receipt; reusing it for different input fails. Evidence hashes
and relevant source/target inputs are rechecked before commit so verification
cannot silently race an edit. Define recovery and committed-receipt visibility
before shipping mutation APIs; a process-local mutex alone is insufficient.

Support an inspectable changeset/`--dry-run` for each mutation. Normal explicit
commands need no interactive approval prompt. The CLI exposes versioned JSON
requests/results and meaningful exit codes; existing TSV/Prolog views remain
compatibility projections. A receipt records operation, prior/new revision,
baseline/policy fingerprints, affected IDs and evidence/result digests.

## Completion is an executable policy

Current `Parity::Completion.evaluate` is a reachable-subset structural check.
It infers `tested` from a spec/test path in curated refs; it does not execute the
referenced tests. Preserve this as a characterized legacy reporting policy,
not as the evidence model for new verified transitions.

New project-wide status defaults to the full declared manifest scope; individual
checks address an explicit ID. Reachable-only reporting requires an identified
scope/policy. A request for a missing or excluded ID cannot succeed vacuously.
Empty required manifests/scans and unsupported required checks return no
evidence/unsupported, not completion.

A completion profile defines the evidence required for that item: baseline/source
existence, valid target refs, reviewed mapping, applicable surface constraints,
linked executed tests and any required oracle comparison or review attestation.
Test links have explicit granularity (case/file/suite); a filename or successful
zero-test run does not count as execution evidence. Runner receipts record actual
selection, collected/executed/skipped counts, outcomes, commands, relevant
non-secret environment/tool inputs and source/target/test/config fingerprints.
Verification uses immutable input snapshots, including explicitly captured
uncommitted content when needed. Unknown dependency closures conservatively
fingerprint the declared workspace inputs. Receipts certify a specific snapshot;
subsequent edits make their derived verification state stale.

Evidence is rejected after relevant edits, baseline changes or provider/policy
changes. Optional unsupported analysis cannot satisfy a required criterion.
Imported legacy claims remain distinguishable from freshly verified claims.
Passing the profile establishes its declared checks, not universal behavioral
equivalence. Design decisions and intentional divergences retain explicit review
evidence; AI suggestions cannot substitute for the policy's required evidence.

## Extraction and rollout

Move existing code in characterized slices, updating local Crystal symbol refs
without changing upstream source/test manifests or weakening assertions.
Port-specific configuration leaves `Utils::Config`; app configuration stays.
Storage/query/grammar backends remain replaceable. Serializers version unknown,
missing and empty values distinctly. Existing general graph consumers use one
adapter or shared neutral primitives rather than duplicated extraction logic.

Before extraction, prove that `require "./src/porting"` compiles from a minimal
standalone consumer and runs discovery, ledger mutation, evidence and completion
without application modules. Standalone CI uses its own manifest/dependencies;
MCP, LLM providers, embeddings and Prolog/Z3 runtimes are absent. Prolog text
projection remains usable without a Prolog runtime. Optional solver-backed
verification is an explicitly selected backend.

Crystal Forge wrappers switch to the released machine API incrementally after
contract equivalence is proven. Keep bootstrap/install/resolver behavior stable
until independent archives and capabilities exist. Then release the shard/toolchain
and update Chiasmus consumers with a compatibility window for existing binary
names, manifests and legacy identities.

Until a policy is ported, the canonical skill implementation remains its single
authority; the engine can consume its versioned outputs through an adapter.
Each transfer includes cross-implementation fixtures and turns the old entrypoint
into a client. Do not copy scripts into the new module or keep competing regex,
kind-filter, reference-validation or ledger-transition implementations.
