# M6: transactional inventory updates

## Resume here

**Status (2026-12-10): complete in this feature commit.** M5 is complete and committed at
`80cdf42` (`feat(porting): extract portable reconciliation and report services`).
This document retains the implementation checklist and records the exit evidence below.
Start with [parity.md](parity.md), then this file and the
[transaction design](design/porting-module.md#public-commands-and-transaction-semantics).
The [M6 storage decisions](design/porting-transactions-m6.md) record the revision,
request encoding, preservation and recovery protocol being implemented.

The deliverable is a separately required SQLite transaction adapter and typed
`update_id` service, exercised against new fixture stores. The existing curated
TSV remains authoritative. M7 verification and M8 `check`/`complete` can build
on these writes. Resume with [the M7 handoff](porting-module-m7.md).

## Baseline to preserve

- [M5 evidence](porting-module-m5.md): portable reconciliation and all 14 legacy
  bundle artifacts are compatible. Strict diagnostics distinguish ambiguity,
  missing evidence and failure. Structural matching is not verification.
- [M4 evidence](porting-module-m4.md): immutable inventory reads, exact identities,
  versioned JSON and lossless legacy archive reads. Reuse these contracts.
- [Storage decision](design/porting-storage-m4.md): prototype SQLite writes first;
  JSON is interchange, Prism/Parquet remains an optional analytical adapter.
  The Python SQLite probe did not validate a production Crystal adapter.
- M5 gates passed: lint 189 files; full suite 1,753 examples; standalone suite
  56 examples plus isolated consumer and two dependency-boundary tests; server
  no-codegen build; 46 Python comparison/release tests. Native inventory/ref,
  source and test gates passed at 867 / 867 / 1,603 with cached v0.3.5.
- Published v0.3.5 fixes Ruby facts. M3 static RSpec and M4/M5 changes are local
  commits awaiting release. Keep downstream regex inventories, vocabulary,
  scope and IDs until a separately reviewed parser migration.

## Read these implementation entrypoints

- [Portable entrypoint](../src/porting.cr) and
  [inventory entrypoint](../src/porting/inventory.cr).
- [Inventory records](../src/porting/inventory/model.cr),
  [JSON document](../src/porting/inventory/json_document.cr),
  [file reader](../src/porting/inventory/file_store.cr) and
  [legacy TSV adapter](../src/porting/inventory/legacy_tsv.cr).
- [Inventory specs](../spec/porting/inventory_spec.cr) and
  [strict reconciliation service](../src/porting/reconciliation/service.cr).
- `Makefile` target `test-porting` enforces the standalone dependency boundary.

## Ordered implementation checklist

1. **Write contract specs first.** Define immutable patch, expected revision,
   operation identity, changeset, receipt and typed failure records. Specify
   whether revision covers the project or a row, including unrelated-row writes,
   before implementing comparison. Resolve these through explicit configuration,
   never ambient working directory or inferred IDs.
2. **Close the patch vocabulary.** Permit explicit reference/note edits and only
   documented workflow states. Distinguish omitted, null and empty values. Reject
   unknown fields, missing IDs, renames, baseline changes and `ported` assignment.
   Skip/divergence recording requires an explicit decision with rationale;
   ordinary patches cannot fabricate that decision or a completion receipt.
3. **Prototype an optional Crystal SQLite adapter.** Require it separately from
   `porting`; retain the stdlib-only core and isolated consumer. Inspect the
   existing driver and dependency versions in the storage decision. Test its
   actual transaction behavior before adopting it. Open/seed only an explicit
   new store; do not replace or rewrite the live ledger.
4. **Make the write and receipt one transaction.** Use database transactions,
   uniqueness and revision comparison for interprocess coordination. Define
   journal/recovery, busy handling, durability and committed-receipt visibility.
   Store a versioned deterministic request digest with the operation ID. An
   identical retry returns the original receipt; different input reusing that
   ID fails. Row, revision, history and receipt must commit together.
5. **Expose the service through explicit inputs.** Implement
   `update_id(id, patch, expected_revision:, operation_id:)` and an inspectable
   dry-run changeset. I/O returns `Channel(Outcome(T))`; callers may overlap.
   Dry-run does not reserve a revision or bypass the eventual commit check.
   Receipts bind the affected identity, before/after revision and relevant
   baseline/policy/result fingerprints. Do not implement verified completion yet.
6. **Prove concurrency and recovery with the Crystal adapter.** Test two distinct
   processes writing one store, stale revisions, identical retries, conflicting
   operation reuse, invalid patches, interrupted transactions and restart.
   Exercise interruption before commit and after commit before receipt delivery.
   Recovery must expose either the old state or a complete committed state;
   never a changed row without its receipt. Include failed-write rollback and
   missing/empty-store behavior. Use barriers or explicit failure injection
   rather than timing-only sleeps.
7. **Close the feature atomically.** Run the gates below, document backend and
   revision decisions, refresh the roadmap and commit one completed feature.
   If implementation needs smaller commits, first split this checklist into
   feature-sized milestones; partial work must not mark M6 complete.

## Preservation and unresolved decisions

Before writing arbitrary imported JSON, define numeric preservation: M4 retains
original JSON bytes and decimal spellings, while typed projections use
Int64/Float64. Re-serializing a projection can lose high-precision values.
Preserve unknown fields, imported claims, aliases, schema/baseline metadata and
legacy raw archives. Specify the request digest's encoding; do not claim RFC8785
canonicalization. No silent schema or identity migration.

Choose and document revision scope, SQLite connection ownership, busy timeout,
durability settings and supported filesystem behavior in the adapter work.
Test on this external volume as well as normal local temporary storage where
feasible; successful process-crash tests do not establish power-loss durability.
Parquet snapshots can follow committed revisions later; they are not a write
transaction protocol. No new compiler floor or unconditional Prism/DB dependency
belongs in the portable entrypoint.

Legacy `complete/1`, recorded `ported` and spec-path references remain legacy
claims. M7 owns executed evidence and freshness; M8 owns verified transitions;
M9 owns explicit identity migration; M11/M12 own adoption and shard release.
Do not bundle a release, skill installation or parser switch into M6.

## Resume and exit checks

At session start, run `make lint` and `make test` as required by
[AGENTS.md](../AGENTS.md). Also run `make test-porting` before changing the core.
Use workspace compiler caches if needed; runtime fixture projects belong in the
normal system temporary directory, outside ignored checkout paths.

Before the implementation commit, rerun those gates, the server no-codegen
build and affected Python checks; run the installed strict inventory/ref,
source and test parity commands from AGENTS.md. Confirm the effective
`chiasmus-tree-sitter` backend. Run the new process/recovery adapter tests and
`git diff --check`. Record this as a local extension without changing TypeScript
inventory rows. Preserve all existing reconciliation and bundle assertions.

The only untracked file at this handoff is `issues/chiasmus-1.md`, user working
material. Leave it untouched and unstaged. If the external volume disappears,
restore the mount before continuing; do not recreate the checkout at its absent
mount path.

## Implementation and evidence

`Porting::Project` defines channel-based project reads, `update_id`, inspectable
dry runs, receipt lookup and history lookup. The stdlib-only core under
`src/porting/project/` owns immutable patch/contracts, exact revision/operation
identities, raw JSON editing and the versioned request digest. Requiring
`porting/sqlite` separately provides `Porting::SQLiteStore` using the existing
driver dependencies. [Transaction decisions and library usage](design/porting-transactions-m6.md)
define the project revision scope, allowed edits, digest encoding, connection
ownership, durability/busy settings, import preservation and recovery limits.

The SQLite transaction publishes the row, project revision, history and receipt
together. Identical requests return their original receipt; a changed request
cannot reuse an operation ID. Exact IDs are required even when reviewed read
aliases exist. Ordinary edits cannot certify completion or replace imported
completion/skip/divergence decisions. The original import, arbitrary metadata,
precise numeric tokens and legacy raw archive remain available without a
lossy typed serialization round trip.

New contract and adapter specs live in `spec/porting/project_spec.cr` and
`spec/porting_sqlite/sqlite_store_spec.cr`; the independent-process fixture is
`spec/testdata/porting/sqlite_worker.cr`. Tests use explicit COMMIT barriers,
forced SQLite statement failure and process aborts. All seven native cases
pass on normal system temporary storage and the external volume. This includes
writer contention, rollback from a spilled journal, lost receipt delivery,
restart and idempotent retry after subsequent writes. The external-volume run
also verifies empty bootstrap bytes are preserved before driver open.

Final gates: lint 196 files; full suite 1,764 examples with zero failures,
errors or pending; 60 standalone examples, isolated consumer
and two negative dependency tests; seven native examples on both filesystems;
server no-codegen build; 46 Python comparison/release tests; strict native
inventory/ref 867, source 867 and test 1,603 with cached v0.3.5
`chiasmus-tree-sitter`; diff and roadmap-size checks. The full suite needs
localhost fixture binding outside the sandbox. Native adapter tests also pass
in a temporary directory on the external SSD outside the checkout. No assertions
were weakened. Boundary checks additionally reject DB/SQLite namespaces from the core.

This is a local extension; no TypeScript inventory rows, live ledger,
dependencies, compiler floor, parsers or identity schemes changed. M7 next
implements executed verification and evidence; follow [its handoff](porting-module-m7.md).
