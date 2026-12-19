# Standalone porting commands

For an independently installable source package, see
[Porting source packaging](PORTING-PACKAGE.md).

The dedicated [`porting` app](https://github.com/dsisnero/porting) depends on
Chiasmus and delegates these commands to the same engine. Its executable is
named `porting`; `chiasmus-porting` remains the compatible Chiasmus entrypoint.
Chiasmus has no dependency on the app.

`chiasmus-porting` exposes the shared porting services without importing the MCP
server, graph analysis, LLM drivers or solvers. Existing Chiasmus commands keep
their formats. In particular, `chiasmus-complete` remains the legacy structural
gate; the new `complete` command uses execution evidence and guarded transactions.

## Build and inspect this repository

```bash
make build-porting
bin/chiasmus-porting capabilities
bin/chiasmus-porting inventory --config plans/porting-project.json
bin/chiasmus-porting discover --config plans/porting-project.json
bin/chiasmus-porting typed --config plans/porting-project.json
make verify-porting-cli-repo
```

The checked-in config reads the curated TypeScript inventory and selects the
single Crystal file `src/porting/naming.cr` for native and typed extraction. It
uses the local prebuilt Crystal grammar. It does not select a mutable store or
enable verification commands. `make verify-porting-repo` remains the separate
library API smoke.

Optional builds select capabilities explicitly:

```bash
# Standard-library-only inventory and portable workflow inputs.
crystal build src/chiasmus_porting.cr -o /tmp/porting-core

# Select optional backends independently; typed extraction needs native + SQLite.
crystal build src/chiasmus_porting.cr -Dporting_native -Dporting_sqlite \
  -Dporting_process -o /tmp/porting-full
```

`capabilities` reports protocol version, commands and compiled backend support.
Process verification additionally requires the existing macOS or glibc Linux
runner. A compiled SQLite backend does not enable a store or initialize one.
Grammars are configured prebuilt libraries; the command does not install them.

## Configuration and transport

Pass `--config FILE` explicitly for project operations. The JSON object has
`version: 1`, `source_root`, `target_root`, and optional `inventory`, `native`
and `workflow` objects. Paths resolve from the config's directory, independent
of the invocation's working directory. Duplicate and unknown fields fail.
The result records the SHA-256 of the exact config bytes.

`inventory` selects `{ "format": "legacy_tsv" | "json" | "sqlite", "path": ... }`.
File inventories are read-only. SQLite paths select a separately initialized
project; opening a missing path does not seed a project.

`native` selects `parser: "tree-sitter"`, explicit extension/language registrations,
grammar directories and a scope. Scope chooses `source` or `target`, one logical
language, nonempty root-relative `include_paths` and optional `exclude_patterns`.
Use the checked-in config as an example. Empty or unknown scopes cannot produce
an apparently successful scan. Continue using the existing tools for curated
regex inventories until a separately reviewed migration.

Optional `native.typed_cache` selects `{ "directory": "...", "repo_key": "..." }`
and an optional positive `max_bytes`. It applies to `typed`, whose per-file
results expose `cache_hit`; `discover` retains its uncached native path. The
configured typed cache requires the SQLite build option. No cache is selected
implicitly and the checked-in read-only repo config selects none.

Pass a versioned JSON request file with `--request FILE` when required. This
separates command arguments from ledger notes, reference strings and shell text.
Requests have closed field sets and `version: 1`.

Successful stdout is one JSON envelope:

```json
{"version":1,"command":"inventory","config_sha256":"...","result":{}}
```

Failures write a versioned error envelope to stderr with `code`, `message` and
optional structured `details`. Exit status is 2 for invalid usage/input, 3 for an
unavailable capability, and 1 for an operation failure. A failed verification
retains its authoritative receipt and includes it in error details. Read-only
assessment reports eligibility explicitly; a successful read does not certify
completion.

## Ruby source inventories

Configured `discover` emits Ruby namespaces as `module` and constant
assignments as `const`. Classes, modules, constants and methods include lexical
owners. A name starting with `::` starts at Ruby's top-level namespace.
`Owner#method` names an instance method and `Owner.method` names a singleton
method, including definitions in `class << self`. Setter and operator spellings
are preserved. Repeated definitions in a file, including namespace openings
and conditional methods, each receive a ` [ruby:START_BYTE]` suffix on their
names and IDs. Source edits that move a repeated definition can change its ID.
Review mappings before transferring inventory status from earlier IDs.

The scan parses literal string and heredoc arguments to `module_eval` and
`class_eval` for known lexical receivers, up to eight nested literal bodies.
Definitions inside eval blocks use the statically identified receiver.
Declarations retain byte offsets and line numbers in the physical Ruby file,
including through decoded strings. Filename and line arguments to Ruby eval
have no effect on source locations. Ruby code is never executed.
An interpolation can supply the name of a parenthesized call inside a method
body when a preceding assignment or complete branch assigns identifier-valued
symbols to that lexical constant. The report keeps a located
`ruby_eval_symbol_interpolation` diagnostic for this case. Arbitrary
interpolation, computed strings, unknown receivers, invalid embedded Ruby
and excessive nesting fail discovery with located diagnostics.

The default library and legacy APIs keep their historical projection. Library
consumers can opt in with `RubyExtractor.new(source_inventory: true)`.

### Ruby test source inventories

Configured `discover` uses the RSpec provider's version 2 source-occurrence
projection. Every recognized lexical example contributes one row, including
anonymous examples and examples inside loops. Ruby is never evaluated: a loop
that registers ten runtime examples still contributes one source declaration.
Unique literal descriptions retain their legacy IDs. Repeated descriptions,
dynamic descriptions/contexts and anonymous examples receive a
` [rspec:START_BYTE]` suffix. Multiline labels are escaped; literal labels are
reserved before generated labels are allocated (a trailing `#` avoids a clash).
These occurrence identities can change when source bytes move. Review migrations
before transferring an existing row's status; no statuses are inferred.

The result declares `test_inventory: "source_occurrences"` and reports
`runtime_test_coverage_complete: false`: static discovery never certifies runtime
coverage. Provider reports retain `partial` and their
located diagnostics for generated examples, shared templates/references and
runtime descriptions, even when source discovery succeeds. Candidate metadata
retains the original description, lexical owner, span and `legacy_name`.
Shared references are evidence, not expanded examples. Syntax errors, extraction
failures, unrecognized DSL aliases and unknown provider diagnostics still fail
with `discovery_incomplete`. `typed` still has no Ruby adapter.

The default library/legacy discovery pipeline retains the version 1 projection.
Library consumers can opt into source occurrences with
`Providers::RSpec.new(source_occurrences: true)`; its partial runtime reports
remain visible. Configured CLI inventories use this mode automatically.

## Workflow operations

The adapter constructs the existing verification, completion, migration and
planning contracts. It does not maintain a second policy engine.

| Command | Input and effect |
| --- | --- |
| `inventory` | Read a snapshot or an exact request `id`; recorded status remains a claim. |
| `discover` | Native declarations and attributed test-provider diagnostics in explicit scope. |
| `typed` | Typed declarations, declaration facts and callable surfaces; general graph/call facts remain hosted. |
| `reconcile` | Compare explicit source/target declaration snapshots with the shared rules, surfaces and inventory join. Findings describe structure, not completed verification. |
| `initialize` | Explicitly seed a new project or receipt store. Project requests select the seed and opt into completion/reviewed migration capabilities. |
| `verify` | Select an exact ID, expected revision and check IDs; execute configured checks and store an immutable receipt. |
| `check` | Assess an exact ID against configured policy and stored evidence without running checks. |
| `update` | Apply a closed typed patch with expected revision and operation ID. Updates can assign `missing`, `in_progress`, `partial`, `skipped` and `intentional_divergence`, never `ported`; non-work statuses require rationale notes and are terminal. |
| `complete` | Recheck stored evidence, policy and live inputs, then certify completion atomically. |
| `refresh` | Produce a proposal from explicitly hash-pinned old/new manifests. |
| `migrate` | Apply a reviewed proposal and exact identity mapping, retaining history. |
| `plan` | Produce deterministic work from explicit scope, dependencies and optional assessed evidence. |

Workflow request fields are:

| Command | Fields after `version: 1` |
| --- | --- |
| `initialize` | `store: "project"`, `seed`, optional `completion` and `reviewed_migration`; or `store: "receipts"`. |
| `verify` | `id`, `expected_revision`, `check_ids`. |
| `check` | `id`, optional `evidence` receipt SHA-256. |
| `update` | `id`, `expected_revision`, `operation_id`, `patch`, `dry_run`. |
| `complete` | `id`, `expected_revision`, `operation_id`, `evidence`, `dry_run`. |
| `migrate` | `old_id`, `new_id`, `proposal_sha256`, `reviewer`, `basis`, `mappings`, `expected_revision`, `operation_id`, `dry_run`. |
| `plan` | Optional `evidence` mapping exact IDs to stored receipt SHA-256 values. |
| `refresh`, `reconcile` | No request, or just `version: 1`. |

An expected revision is the exact `{ "project_id": "...", "number": 0 }`
object returned by inventory or initialization. `patch` uses the existing
`UpdatePatch` fields; for example `{ "status": "partial", "notes": "..." }`.
Mappings contain exact `old_id` and `new_id` pairs. Seed and manifest paths resolve
from the config directory, as do other configured paths.

Mutations `update`, `complete` and `migrate` require an explicit `dry_run` boolean.
Preview first with `true`; applying the same concrete request with `false` calls
the existing revision-checked service. Each committed request has a caller-chosen
operation ID; retries retain the existing idempotency and conflict rules.

`workflow.verification` declares a receipt store, a staging work directory outside
both roots, and a profile. Profiles use the existing canonical fields for inputs,
tools, argument vectors, selections, public environment, timeouts and output
bounds. Declare the complete source/target/test/configuration input closure;
changing declared files or the profile invalidates evidence. Commands execute
only through explicit `verify`; reading a config never executes project code.

`workflow.policies` contains canonical completion policies with exact ID,
version, source paths, target links and proof requirements. Structural matches,
references and imported `ported` status cannot substitute for execution evidence.

`workflow.refresh` pins old/new manifest paths and SHA-256 hashes.
`workflow.planning` supplies exact scope IDs and dependencies; optional
reconciliation inputs use explicit declaration snapshots and rules. Planning
accepts receipt references, then obtains assessments through the same completion
service; it does not accept fabricated ready flags.

Reconciliation snapshot files have the shape `{ "version": 1, "entities": [...] }`.
Each entity declares `id`, `name`, `kind`, `file` and optional `qualified_name`
and `signature`. Optional `contains` edges declare `parent` and `child` IDs.
Rules use the existing [rule-data schema](parity-rule-data.md). Empty or failed
source analysis is an error; structural findings cannot certify completion.

Run `make test-porting-cli` for independently built backend variants and the
complete fixture-only workflow. The executable fixture generator in
[`test_porting_cli_workflows.py`](../scripts/test_porting_cli_workflows.py)
shows canonical profile, policy, seed, manifest and request objects together.
It creates temporary stores and does not modify this repository's ledger.

## Canonical skill integration

Crystal Forge's source wrapper `scripts/porting_workflow.py` resolves a complete
manifest-verified toolchain with capability `porting.cli-v1` and forwards arguments
and exit status. It does not select an independent binary override. Existing
parity and reconciliation wrappers keep their behavior and parser choices.

Before a compatible release exists, use `CHIASMUS_TOOLCHAIN_DIR` with an explicitly
staged complete bundle and its own manifest. Preserve published cache directories;
a locally verified bundle does not constitute a published release. Shard and
archive publication remain M12.
