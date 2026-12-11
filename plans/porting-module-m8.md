# M8: assessment and guarded completion

**Status: complete in this feature commit, 2026-12-11.** Read [parity.md](parity.md) first. M6 supplies
[transactional ordinary edits](design/porting-transactions-m6.md); M7 supplies
[executed verification and freshness](design/porting-verification-m7.md).
The [module roadmap](porting-module.md) and
[completion design](design/porting-module.md#completion-is-an-executable-policy)
own this phase. Existing legacy structural completion remains unchanged.
The [M8 decisions](design/porting-completion-m8.md) record policy, schema opt-in,
the commit guard and certified post-image assessment. Resume with
[the M9 handoff](porting-module-m9.md).

## Concrete deliverable

Implement read-only `check` with structured unmet criteria and an explicit
`complete(id, evidence:, expected_revision:, operation_id:)` transaction.
Completion must validate current policy, exact identity, required selection
coverage and evidence freshness before committing `ported` with its receipt.
Ordinary `update_id` patches must remain unable to assign that status.

## Ordered checklist

1. Run the baseline and inspect current project, update, verification and receipt
   contracts. Preserve standalone imports, all existing CLI/bundle assertions
   and M6/M7 conflict, recovery and execution tests.
2. Define an explicit versioned completion policy. Identify required source,
   target/reference, reviewed mapping, surface, executed-test, oracle and review
   criteria as applicable. Unsupported or missing required capabilities and
   empty applicable manifests must not produce vacuous success. Do not infer
   executed evidence from a test filename or recorded `ported` claim.
3. Implement pure policy evaluation and channel-based read-only assessment,
   returning satisfied/unmet criteria and precise missing/stale/unsupported
   evidence reasons. `check` must not execute commands or change ledger state.
4. Consume authoritative stored M7 receipts. `evidence?` describes the selected
   checks only; compare those selections and granularities with the policy's
   requirements. Recompute current freshness for ledger, inputs, profile, tools
   and relevant configuration. Do not trust caller-supplied success flags.
5. Design the storage contract explicitly before adding writes. M6 ledger and
   M7 sidecar schemas are both version 1; never silently migrate either or the
   curated TSV. Completion and ordinary updates need coordinated operation-ID
   reuse/conflict semantics. Define how a policy/input change during assessment
   is rejected at commit, including the evidence sidecar boundary.
6. Add an inspectable dry-run changeset and one recoverable transaction for the
   row, revision, history and completion receipt. Recheck expected revision,
   required evidence, policy and relevant input fingerprints at the commit
   boundary. Identical retry returns the original receipt; changed requests
   cannot reuse the same operation ID. Failed completion leaves state unchanged.
7. Characterize missing/zero/stale evidence, missing IDs, policy/selection
   mismatches, input and concurrent ledger edits, success, idempotent retry,
   cross-command operation reuse, failed-write rollback and interruption before
   and after commit. Use explicit barriers and executable fixture evidence.
8. Run full, standalone, native storage, Python and strict parity gates; refresh
   the roadmap and commit the complete feature atomically.

## Boundaries

- M7 is a trusted configured local runner, not an OS sandbox or universal
  equivalence proof. Its declared closures, collection protocol and platform
  limits are part of the completion policy's evidence assumptions.
- Skip/divergence decisions require explicit rationale; they are not fabricated
  completion receipts. Imported decisions remain readable and distinguishable.
- Parser/identity/baseline migrations, work planning, CLI/skill adoption and
  shard release remain later phases. No TypeScript row migration is required.
- Keep `require "porting"` free of optional process/native SQLite and application
  dependencies. Leave `issues/chiasmus-1.md` untouched and unstaged.

## Implementation and evidence

`Porting::Completion::Service` provides channel-based `check`,
`dry_run_complete`, `complete` and typed completion receipt lookup. Immutable
per-ID policies bind source files, exact captured implementation/test reference
links and required collector/check/selection IDs with exact granularities.
Pure assessment returns satisfied, unmet, missing, stale, unsupported and
no-evidence findings. Every core requirement must be satisfied; recorded
`ported`, empty scope, a test path and broader suite coverage are insufficient.
Mapping/surface/oracle/review criteria use explicit trusted collector contracts,
with M7's documented local-runner assumptions rather than inferred human review.

SQLite completion is an explicit schema-v2 capability: seed with
`completion: true` or call `upgrade_for_completion` on an existing v1 fixture
store. Default seeding remains v1; open does not migrate. Upgrade preserves
project ID, revision, exact seed, rows and ordinary operation history. M7
sidecars remain schema v1. Command-tagged history gives both writes one
operation-ID namespace, separate typed receipt views and idempotent retries.

The held write transaction stages row, revision, history and receipt, then
reloads authoritative evidence and fingerprints current external inputs before
COMMIT. Assessment uses the held pre-write snapshot without opening another
ledger reader. Failed policy, source/configuration edits, vanished sidecar or SQL
failure roll back the whole write. All public I/O helpers return typed channel
outcomes. Completion receipts validate history and recomputed request digests.

Certified-state assessment binds the exact post-write ledger digest/revision
to the adopted M7 pre-write evidence. Immediate `check` after completion remains
ready while external inputs/policy/profile remain fresh. Unrelated later
ledger edits invalidate certification. Original committed retries still return
their receipt without revalidating now-stale evidence. Imported `ported` rows
can receive real certification only through fresh full evidence; other recorded
skip/divergence/unknown decisions remain protected.

Final gates: lint 209 files; full 1,789 examples with no failures/errors/pending;
76 standalone examples, isolated stdlib consumer and two negative dependency
tests; 16 SQLite examples on normal local temporary storage and external-SSD
temporary storage outside checkout; server no-codegen; 46 Python checks; strict
native inventory/ref 867, source 867 and tests 1,603 with cached v0.3.5; roadmap
and diff checks. Existing localhost fixtures require an unsandboxed full-suite
run. No assertions were weakened; all M6/M7 and legacy CLI/bundle tests remain.

New specs cover exact/absent/excluded identities, selection granularity,
policy/profile mismatch, missing/zero/stale evidence, immutable contracts,
explicit upgrade, original history and cross-command conflicts, final-guard
source/configuration changes and sidecar removal, SQL rollback, precise JSON and
legacy archives, independent competing writers, spilled-journal abort before
COMMIT and lost response after COMMIT with restart. A runner that raises on
execution proves assessment, dry run and completion execute no new commands.

This local extension changes no TypeScript rows, live curated ledger, parser,
dependencies, compiler floor or identity scheme. M9 next adds reproducible
baseline-refresh proposals and explicit reviewed identity migration.
