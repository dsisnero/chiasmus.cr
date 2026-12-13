# M11c command and adoption decisions

**Status: implemented and verified (2026-12-12).** The
[M11c checkpoint](../porting-module-m11c.md) owns completion and final evidence.

## Adapter boundary

`src/chiasmus_porting.cr` invokes `Porting::CLI` without importing the hosted
Chiasmus namespace. It is a new operational interface over the existing engines;
it does not replace legacy byte-sensitive command contracts. Legacy structural
completion and graph-based planners retain their existing semantics.

The CLI orchestrates the buffered asynchronous service channels and emits one
versioned response. Configuration parsing, command selection and transport
rendering are adapter responsibilities. The parser, native provider coordinator,
typed walkers, inventory store, transaction logic, verification runner, completion
assessor, migration engine and planner each retain one implementation.

| Build selection | Capability |
| --- | --- |
| No flags | Standard-library-only inventory reads, pinned refresh proposals, reconciliation and portable planning. |
| `-Dporting_native` | Explicitly configured native discovery using parser-owned trees. |
| `-Dporting_sqlite` | Explicit project/receipt initialization, durable inventory reads, updates and reviewed migration. |
| `-Dporting_process` | Existing process runner compiled; executable verification also needs SQLite and a supported platform. |
| Native + SQLite | Existing typed extraction service, including its optional cache dependency. |

Capabilities report actual command availability. Unsupported native languages,
missing grammars and absent compiled backends have explicit failures. The new
config does not reinterpret downstream regex ledgers. File inventory reads still
preserve raw schema and legacy archives; structural correspondence remains a
finding, not execution evidence.

## Immutable project inputs and closed transport

Version 1 JSON config explicitly anchors source/target roots, inventory selection,
native scope/grammar registrations and workflow settings to its own directory.
The exact bytes have a response fingerprint. Duplicate keys, unknown fields,
unsupported versions, malformed relative scopes and ambiguous options fail.
Config collections are copied across the public boundary.

Native include paths cannot escape the chosen root or name symlinks. Directory
scans retain the existing hidden-file/symlink policy and opt into strict traversal
errors; legacy walkers retain their permissive default. The command cannot turn
an unreadable partial scope or an empty scan into a successful report. Native
queries compile against the actual borrowed grammar. Parser lifetimes remain
inside the command; no native tree pointers enter JSON. Explicit `typed_cache`
selection uses the shared cache lifecycle; discovery remains uncached. Configured
Ruby selector ordering is repaired without changing legacy predicate queries.

Workflow transport is decoded through domain constructors. Profile, collection,
policy and manifest versions remain the existing canonical contracts. Reading
configuration never executes project code or seeds a store. Verification uses
explicit tools, arguments, environment, inputs and selections; authoritative
receipts remain in the configured durable store. Declare the complete relevant
source/target/test/configuration input closure, as required by M7.

Failed verification returns a nonzero status with its immutable receipt in error
details. Assessment reports eligibility explicitly and never executes checks.
Guarded completion revalidates the current policy, revision and stored evidence.
Request-controlled ready flags and fabricated assessments are not inputs.

Writes require expected revision, operation ID and explicit `dry_run` selection.
Initialization is a separate command with explicit seed and completion/migration
opt-ins. Refresh reads hash-pinned manifests; reviewed publication binds the
rederived proposal, mappings, reviewer and rationale. Ordinary updates cannot set
`ported`. Planning uses real assessments for supplied evidence and reports
retirements and unknown/empty scopes explicitly.

The [command guide](../../docs/PORTING-CLI.md) records syntax and field contracts.
The [read-only repo config](../porting-project.json) selects the curated TSV and
one real Crystal file; it enables no mutable store.

## Canonical source adoption and release ordering

The Crystal Forge source branch `codex/porting-cli-adoption` adds
`porting_workflow.py`. It resolves a complete manifest-verified toolchain requiring
`porting.cli-v1` and the exact platform's hashed executable, forwards arguments and
retains command exit status. Malformed capability groups, missing/mismatched
executables and individual binary overrides fail closed. Old complete releases
remain eligible for legacy wrapper capabilities.

Canonical wrapper source is committed at `89597f1`. The source worktree is
`/Users/dominic/.codex/worktrees/m11c-forge/crystal_forge`. This is a source change,
not a copied parity implementation or an installed-only patch. Installed skill
files and published release caches are untouched. Before publication, a complete
explicit local bundle with its own build identity and manifest exercises the
wrapper against the actual CLI. M12 still owns shard packaging, independent CI,
archive matrix and publication.

## Verification contracts

The independent CLI harness builds with only copied Porting sources, standard
library and explicitly selected native/SQLite shard sources. Core, native-only,
SQLite-only, process-only and combined binaries expose their actual capabilities.
Fixture subprocesses run from a different working directory and exercise real
scopes, declarations, surfaces, facts, raw inventories and controlled failures.

The workflow driver uses temporary project/receipt stores, exact profiles,
collection reports and pinned manifests. It checks dry runs, revisions,
idempotency, forbidden transitions, failed and passing verification, stale inputs,
completion, reviewed migration, reconciliation and retirement-aware planning.
Source manifests remain byte-identical and staging directories are cleaned.
Prior domain concurrency/recovery tests remain unchanged in the full suite.
