# M9 handoff: baseline refresh and explicit identity migration

**Status: not started.** Read [parity.md](parity.md) first. The
[module roadmap](porting-module.md) owns this phase. M4 identity/read contracts,
M6 transactions, M7 verification and M8 completion remain the foundation.

## Concrete deliverable

Produce reproducible baseline-refresh proposals and implement an explicit,
reviewed identity migration transaction. Refresh reports may propose additions,
retirements and correspondences; they must not silently rewrite identities,
statuses, aliases or evidence. Exact surviving identities remain the default
basis for carrying decisions forward.

## Ordered checklist

1. Run the required baseline and read current identity, inventory, project,
   receipt and completion contracts. Preserve legacy manifests, parser/kind
   vocabularies and all existing transaction/verification/completion tests.
2. Define immutable old/new baseline requests with manifest, schema, scope,
   parser/tool versions and content fingerprints. Unknown or incompatible
   inputs must yield explicit diagnostics rather than a guessed refresh.
3. Implement read-only deterministic candidate reports: exact survivors,
   additions, missing/retired items and review-required proposals. Duplicate
   IDs, ambiguous correspondences and kind/scope/parser changes remain visible.
   Fuzzy/name matches are proposals, not identity migration authorization.
4. Specify `migrate_id(old_id, new_id, migration, ...)` with explicit reviewed
   basis, both baselines, expected revision and operation ID. Reject occupied
   target IDs, alias shadowing/cycles, conflicting requests and stale baselines.
   Preserve history and reviewed alias provenance; decide how retired identities
   remain addressable without allowing accidental writes through read aliases.
5. Design storage/version changes explicitly. M8's completion-enabled ledger
   has command-tagged operation history; new command kinds and identity/history
   relationships may require an explicit schema upgrade. Never silently migrate
   existing stores or the curated TSV. All commands need one operation-ID
   namespace, idempotent retries and recoverable atomic publication.
6. Keep historical evidence under its original identity/baseline. A reviewed
   mapping may preserve a recorded decision, but cannot silently turn old M7/M8
   receipts into fresh verification or current certification for a new identity.
   Assess changed inputs and require new evidence where the policy requires it.
7. Characterize exact carry-forward, reviewed moves, additions/retirements,
   duplicates/ambiguity, aliases, conflicting operations, baseline changes,
   receipt freshness, failed-write rollback and interruption around commit.
   Use new fixture stores and explicit barriers.
8. Run full, standalone, native storage, Python and strict parity gates; refresh
   the live handoff and commit one completed feature atomically.

## Boundaries

- No automatic identity/parser migration or vendor bump. The pinned upstream
  and curated TypeScript ledger remain unchanged for this local extension.
- Do not infer renames inside ordinary `update_id` or guarded completion.
- Work planning, CLI/skill adoption and shard release remain M10–M12.
- Keep optional backends outside the portable entrypoint and leave
  `issues/chiasmus-1.md` untouched and unstaged.
