# M8 handoff: assessment and guarded completion

**Status: not started.** Read [parity.md](parity.md) first. M6 supplies
[transactional ordinary edits](design/porting-transactions-m6.md); M7 supplies
[executed verification and freshness](design/porting-verification-m7.md).
The [module roadmap](porting-module.md) and
[completion design](design/porting-module.md#completion-is-an-executable-policy)
own this phase. Existing legacy structural completion remains unchanged.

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
