# M6 transaction decisions

**Status:** complete, 2026-12-10. The
[M6 checklist](../porting-module-m6.md) owns signoff. These decisions apply to
new explicitly seeded stores; the curated TSV remains authoritative.

## Scope and revision

Use a separately required SQLite adapter. Requiring `porting` alone keeps its
standard-library dependency boundary. Reuse the installed `sqlite3` v0.22.0
and `db` v0.14.0; no shard changes or compiler-floor increase are intended.

A revision is project-wide, combining a persisted random project identity and
an integer generation. Updating an unrelated row invalidates an older revision.
Equal generations in different stores do not authorize a write. Dry-run only
describes a proposed changeset; the eventual write checks the revision again.
For an unused operation ID, revision validation precedes exact-row lookup.
An already committed matching request is returned before revision validation,
so retries still work after subsequent writes to other rows.

Ordinary patches may edit references, notes and the documented unfinished
workflow states (`missing`, `in_progress`, `partial`). They cannot assign
`ported`, rename identities or change a baseline. Skip and divergence decisions
require a separate rationale-bearing
operation; assigning their status through an ordinary patch is rejected.
Imported decisions and evidence remain unverified claims.

An omitted patch key preserves its current value or absence. Notes accept a
string, including empty, or explicit null. References replace only the editable
`implementation`, `target_symbol` and `test` roles; other roles, including
imported evidence, remain unchanged. Null clears the editable roles and records
null only if none remain; an empty list records an empty list when none remain.
Retaining an identical editable reference also retains its unknown fields.
Ordinary status edits cannot overwrite an imported completion, skip, divergence
or unknown status; notes and references can be edited while preserving it.

## SQLite protocol

Each operation owns its connection. `BEGIN IMMEDIATE` coordinates writers
across processes; the revision comparison occurs inside that transaction.
The row, project revision, history and receipt commit together. Operation IDs
are unique within the project. An identical request returns its committed
receipt, including after a lost response; another request using that ID fails.

Use a versioned, deterministic ordered request encoding and SHA-256 digest.
This encoding is specific to the typed command contract and does not claim
RFC8785 canonicalization. Receipts bind the affected ID, before/after revisions,
baseline, update policy and result-row fingerprint. A receipt for an ordinary
edit is not a verification or completion receipt.

Use SQLite's DELETE rollback journal and FULL synchronous setting, with bounded
cooperative busy handling (two seconds by default, explicit override allowed).
Busy/locked retries close the failed connection, yield for at most ten
milliseconds and retry against the remaining budget. On Crystal 1.21+ a named
two-worker execution context keeps native SQLite calls off the caller's
context; older supported compilers use `spawn` without acquiring a new
execution-context dependency. Each channel sends one outcome and closes.
The adapter requires a stable writable directory on a filesystem supporting
SQLite's locking and synchronization operations. Test
normal local temporary storage and this checkout's external volume. Process
interruption tests establish transaction recovery, not power-loss durability
or suitability of arbitrary network/removable filesystems.

The existing driver opens with READWRITE|CREATE. Bootstrap therefore claims a
new explicit absolute store directory with `Dir.mkdir` and uses a fixed database
filename inside it. Opening requires an existing initialized store. An interrupted
bootstrap is rejected rather than silently reseeded. Active stores must not be
externally renamed, replaced or deleted while open.

## Import preservation

Retain the exact validated seed JSON, including numeric spellings, aliases,
unknown fields, schema and baseline metadata, imported claims and any legacy
TSV archive. Updates must not rebuild arbitrary imported numbers through
`JSON::Any`'s Float64 projection. Preserve untouched raw JSON values and replace
only the explicitly permitted fields.

The legacy archive describes the immutable import. An edited current document
cannot continue claiming that its rows equal that archive: M4 deliberately
rejects mismatched archive/projection pairs. Keep the original archive available
through the seed artifact and omit it from the edited current projection.

## Library use

The optional entrypoint is `require "porting/sqlite"`. `SQLiteStore.seed` takes
an absolute new store directory and a validated version-1 inventory JSON string.
`SQLiteStore.open` takes an absolute existing store directory. Both return a
channel carrying an `Outcome(SQLiteStore)`; an invalid or empty seed does not
claim a directory. An existing incomplete bootstrap must be inspected and
explicitly removed or restored by its owner before a fresh seed is attempted.

The store implements `Porting::Project`:

```crystal
store = Porting::SQLiteStore.open("/absolute/project-store").receive.value!
snapshot = store.read.receive.value!
patch = Porting::UpdatePatch.decode(%({"notes":"reviewed","status":"partial"})).value!
operation_id = Porting::OperationID.new("edit-2026-12-10-1")
preview = store.dry_run_update_id("exact-source-id", patch,
  expected_revision: snapshot.revision, operation_id: operation_id).receive.value!
receipt = store.update_id("exact-source-id", patch,
  expected_revision: snapshot.revision, operation_id: operation_id).receive.value!
```

`Outcome#failure?` exposes typed failures for callers that do not want
`value!` to raise. `read` returns the committed revision, current inventory and
exact `seed_json`. `receipt(operation_id)` and `history(operation_id)` return
the committed receipt and raw before/after changeset, or nil for an unused ID.
No mutation runs from reading a project or from discovery. There is no new CLI
command in M6; CLI and skill adoption belong to M11.

## Exit evidence

On macOS with Crystal 1.22.3, all seven native adapter specs pass using both
normal system temporary storage and a fresh temporary directory directly under
`/Volumes/extreme_ssd`, outside the checkout. Reproduce with
`crystal spec spec/porting_sqlite`; set `PORTING_SQLITE_TEST_TMPDIR` to an explicit
existing temporary directory on the mounted filesystem for the second run.
Keep compiler caches in the workspace when the sandbox requires it.
The process fixture
uses stdin/stdout barriers at the actual COMMIT boundary. It proves:

- A second process gets `StorageBusy` while the first owns its transaction,
  and a stale revision conflicts after that writer commits.
- Killing a writer before COMMIT with a nonempty, spilled rollback journal
  restores the prior row and revision, with no history or receipt.
- Killing it after COMMIT but before response delivery retains the complete
  row/history/receipt state. An identical retry returns the original receipt,
  even after another row has been edited.
- An actual SQLite trigger failure during receipt insertion rolls back the
  earlier row and revision writes; the operation ID remains reusable.
- Overlapping fiber requests produce one committed receipt for identical
  retries and one winner for competing writes from the same revision.
- Missing/empty stores fail explicitly; rejecting a zero-byte database happens
  before the driver can alter it. Invalid seeds do not claim a directory.

Four new stdlib contract specs cover closed patch fields, null/omission/empty
values, immutable inputs, request encoding and invalid programmatic enum values.
The standalone suite passes 60 examples, the isolated consumer and both negative
dependency-boundary tests. Lint passes 196 files. The full suite passes 1,764
examples with zero failures/errors/pending after allowing its existing localhost
HTTP fixtures to bind outside the sandbox. Server no-codegen, 46 Python tests,
strict inventory/ref 867, source 867, tests 1,603 and roadmap/diff checks pass.
No live ledger migration, parser change, release, skill installation or stronger
completion claim is part of M6.
