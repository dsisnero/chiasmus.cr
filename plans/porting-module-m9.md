# M9: baseline refresh and explicit identity migration

**Status: complete (2026-12-11).** Read [parity.md](parity.md) first. The
[module roadmap](porting-module.md) owns this phase. M4 identity/read contracts,
M6 transactions, M7 verification and M8 completion remain the foundation.
The [M9 decisions](design/porting-refresh-m9.md) record the manifest, reviewed
proposal, schema and history implemented contract.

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

## Implementation and evidence

`Porting::BaselineRefresh` provides immutable byte-pinned manifests and pure
versioned proposals. Required provenance includes source revision/external
manifest digest, explicit parser/tool versions, scope and kinds. Exact survivors,
additions, retirements, metadata changes and typed-subject conflicts are visible.
Advisory correspondences require the same declared kind and explicit name;
neither legacy-shaped IDs nor ambiguous candidates authorize a mapping.

`Porting::Migration::Review` binds the entire proposal digest, reviewer, basis
and one-to-one mappings. Optional SQLite v3 exposes channel-based dry-run and
`migrate_id`, baseline artifact lookup, typed migration history/receipts and
retired identity lookup. Each command publishes the entire reviewed active
baseline, including all additions, retirements and alias effects shown in its
plan. Current decisions/references carry only for exact or reviewed identities;
incoming decision/alias claims are not authority and additions start missing.

Schema v3 requires explicit seed opt-in or `upgrade_for_refresh` with an exact
old artifact already matching the documented active metadata and typed subjects.
Incomplete old provenance fails; no parser context is guessed. V1/V2 operations
and immutable history/seed remain supported. Retired physical rows keep history
foreign keys, active views omit them, and exact writes cannot use retired or
alias keys. Historical identity and alias names remain reserved. Registry bytes
are validated before read/publication, and new source artifacts remain archived.

Publication commits rows, baseline/envelope, alias/retirement state, revision,
history and receipt together. The request and receipt bind complete proposal,
review, artifacts and pre/post images. Failed writes and interrupted commits
roll back or expose the whole result. A shared effective-baseline fingerprint
now feeds ordinary updates, M7 evidence and M8 certification; the seed stays
historical. Old receipts remain readable but cannot certify the new active
identity/baseline; fresh verification and completion remain available.

Focused gates pass: lint 213 files, 83 standalone examples plus isolated stdlib
consumer and two dependency tests, 26 SQLite examples locally and on temporary
external-SSD storage outside the checkout, server no-codegen, 46 Python checks,
strict inventory/ref 867, source 867 and tests 1,603 with native cached v0.3.5.
The full suite passes 1,806 examples with zero failures/errors/pending. No assertions were weakened. Tests include precise
unknown fields/archives, multi-pair and parser-context reviews, alias chaining,
identity conflicts, stale requests, cross-command tokens, corrupted registries,
SQL rollback, independent writers and process kills on either side of COMMIT.

This is a local extension with no TypeScript row, live ledger, vendor, parser,
dependency, compiler-floor or identity-scheme change. Continue with
[M10 deterministic work planning](porting-module-m10.md).
