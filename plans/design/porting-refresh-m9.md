# M9 baseline refresh and migration decisions

**Status:** implemented and verified, 2026-12-11. The [M9 checklist](../porting-module-m9.md)
owns signoff. Existing upstream pin, curated TypeScript ledger and downstream
parser/identity schemes remain unchanged. Mutations use explicit fixture stores.

## Manifests and proposals

Refresh consumes immutable explicit source-baseline artifacts, including exact
inventory JSON bytes, their expected content SHA-256, baseline, schema, scope,
kind vocabulary and parser/tool identities. The full artifact hash is distinct
from the underlying discovery manifest hash named inside the baseline; no
self-referential JSON hash is required. Missing or incompatible metadata must
produce explicit diagnostics rather than guessed context.

Proposal generation is read-only and deterministic. Exact surviving IDs,
additions, retirements, metadata changes and ambiguous correspondence candidates
remain visible. Kind/name similarity only proposes review; it cannot authorize
a migration. A surviving exact ID with conflicting typed subject information
must not silently inherit a decision.

## Explicit review and publication

A migration review names its reviewer, basis, complete proposal digest and all
reviewed one-to-one old/new mappings. The command binds both baseline artifacts,
expected project revision and operation ID. Its dry run must enumerate all
baseline-wide active additions, retirements, replacements, aliases and metadata
effects, rather than hiding them as a rename side effect.

Publishing a reviewed baseline preserves recorded decisions only for exact
survivors and explicitly mapped identities. New items start missing, regardless
of decision/status claims supplied by a new source artifact. Old claims,
precise raw values, original seed/archive and prior baseline artifact bytes
remain available historically. Incoming aliases do not automatically become
review authority. Existing reviewed read aliases can be carried or remapped
only where their terminal identity survives or is explicitly mapped.

## Storage, retirement and evidence

Migration requires explicit schema-v3 opt-in or upgrade. V1/V2 reads and
ordinary/completion behavior remain supported; opening a store does not migrate
it. The shared operation registry must distinguish update, completion and
migration while preserving exact old history/receipt bytes and their foreign-key
relationships. One operation-ID namespace governs retries and conflicts.

Retired physical rows remain for historical references. Active inventory views
omit them so aliases do not shadow active exact IDs. Ordinary updates,
verification and completion require active exact IDs and cannot write through
read aliases. Target collisions, historical-name reuse and alias cycles or
shadowing must be rejected explicitly.

The baseline, active/retired rows, aliases, project revision, history and receipt
publish atomically. Failed writes and interrupted commits expose either the old
state or the complete new state. Original seed data is immutable. New evidence
fingerprints the current effective raw baseline, not the seed's historical
baseline; raw unknown fields and numeric spellings remain preserved.

Historical M7/M8 evidence stays bound to its original ID, revision and baseline.
Preserving a recorded `ported` decision cannot silently produce fresh execution
or current completion certification for a new identity. New policy/evidence is
required when applicable, and old receipts remain readable as historical records.

## Library contracts

`BaselineRefresh::Manifest.decode(content, expected_sha256:)` validates exact
version-1 inventory JSON. Its baseline must identify `source_revision`, an
underlying `source_manifest_sha256`, `parser_mode` (`regex` or `tree-sitter`),
`parser_version`, `tool` and `tool_version`. Scope must explicitly declare
include/exclude lists and kinds must be declared. The artifact content SHA and
underlying source-manifest SHA are separate. Invalid schema, duplicate IDs,
unknown parser choice, unsafe scope paths and incompatible kind declarations
produce typed failures.

`BaselineRefresh::Request.new(old_manifest, new_manifest).proposal` returns a
versioned pure comparison. It exposes exact survivors, additions, retirements,
identity conflicts, parser/tool/scope/kind changes and advisory same-kind/name
correspondences. Multiple candidates remain marked ambiguous. No candidate is
selected automatically; the request retains both exact source artifact strings.
Suggestions require the same declared kind and an explicit nonblank subject
name. Names are never inferred from opaque IDs, including legacy-shaped keys.

`Migration::Review.new(request, proposal.sha256, reviewer:, basis:, mappings:)`
approves the full proposal and an explicit nonempty one-to-one mapping set.
Mappings must pair retired old IDs with added new IDs. Exact-ID typed-subject
conflicts block publication. Parser/tool/scope/kind context changes remain
review-bound metadata; publishing them does not configure a parser or regenerate
this repository's manifests.

With an explicit review and current revision:

```crystal
plan = project.dry_run_migrate_id("old-id", "new-id", review,
  expected_revision: revision, operation_id: token).receive.value!
receipt = project.migrate_id("old-id", "new-id", review,
  expected_revision: revision, operation_id: token).receive.value!
```

The named pair must be among the reviewed mappings. The typed plan enumerates
active IDs, additions, every retirement/replacement and semantic alias change,
and binds old/new manifests, review data, project revisions and pre/post-image
ledger/baseline hashes. One command publishes the whole reviewed active baseline;
other mappings, additions and retirements are explicit parts of that proposal.
Pure refresh reports alone cannot mutate a store.

`SQLiteStore.seed(directory, seed_json, refresh_baseline: old_manifest)` creates
v3 explicitly. `upgrade_for_refresh(directory, old_manifest)` upgrades a v1/v2
fixture store in one schema transaction and is idempotent for its pinned active
artifact. The supplied old artifact must already match the active IDs, typed
subjects and complete raw baseline/scope/kind metadata. Undocumented legacy
provenance returns an actionable `BaselineMismatch`; IDs alone cannot establish
an unknown prior parser/tool context. No missing metadata is invented, and open
does not upgrade. V3 includes the v2 completion capability.

`baseline_manifest()` reads the current artifact, or accepts an explicit content
SHA to read an archived one. Both active and existing successor registry content
are checked against their addresses before publication; corruption fails rather
than silently repairing historical input. `retired_id(id)` exposes the old raw
row, immediate replacement if any, operation ID and original artifact pin.
`migration_receipt` and `migration_history` provide typed history; ordinary
`history` retains its shared named-pair changeset view. Typed receipt lookups
reject IDs belonging to a different command. Original committed request retries
remain reads of their historical receipt, even after further baseline changes.

## Projection and archive rules

Surviving exact rows retain their current outer extensions, decisions and
references. Reviewed mapped rows carry the same recorded claims under the new
ID. Candidate subject fields and explicitly supplied subject extensions win;
unmentioned subject extensions retain their raw old values, while omitted
declared identity fields are removed. Completely new rows take only the source
ID/subject and start with `missing`, without candidate references or evidence.
Other candidate row fields stay in the archived source artifact rather than
becoming port decisions. Current outer document extensions remain; new baseline,
scope and kinds are authoritative source metadata.

The projected baseline contains a reserved `refresh_manifest_sha256` field,
binding the full artifact in the effective baseline fingerprint. Source artifacts
cannot supply that reserved field. Old manifest matching permits only the
correct active marker and otherwise compares raw baseline/scope values without
floating-point conversion. The original seed, raw legacy archive and complete
pre/post inventory images remain immutable history.

Active order keeps survivors in their existing order and appends new IDs in
sorted order. Physical retired rows remain for foreign keys; active reads and
exact writes filter them out. Existing raw alias records retain their unknown
fields and can chain through new reviewed aliases. Deactivated aliases disappear
from the active projection but remain archived, and their names stay reserved.
Active or historical exact IDs and alias keys cannot be reused as new IDs.

`ProjectSnapshot.baseline_sha256` fingerprints the effective current raw
baseline. Ordinary update receipts, M7 verification and M8 certification use that
same helper/context. A baseline change invalidates even exact-survivor current
certificates; old evidence and completion receipts remain available historically.
New verification and completion for the new exact identity/baseline remain
possible through the existing M7/M8 APIs.

## Evidence

Lint passes 213 files; standalone 83 examples, isolated consumer and two negative
dependency checks pass. The SQLite suite passes 26 examples on normal local
temporary storage and an external-SSD temporary directory outside the checkout.
Server no-codegen, 46 Python comparison/release tests and strict inventory/ref
867, source 867 and tests 1,603 pass with cached v0.3.5 `chiasmus-tree-sitter`.
The full suite passes 1,806 examples with zero failures/errors/pending.

Characterization covers exact artifact pinning, invalid provenance/schema/
scope/kinds, duplicate and incompatible identities, deterministic proposals,
ambiguity, pure additions/retirements, explicit names and same-kind suggestions,
v1/v2-to-v3 opt-in, unknown raw metadata, legacy archives and precise numbers,
multi-pair reviews, chained/deactivated aliases and permanently reserved names.
Tests preserve old ordinary and completion history, invalidate prior M7/M8
evidence and then obtain fresh evidence/certification for the active identity.
Both tampered active registry content and conflicting successor content fail.
A real SQL trigger failure rolls back all staged publication effects. Independent
processes exercise busy writers, pre-COMMIT abort, post-COMMIT lost response,
restart and idempotent retry. No assertions were weakened.

[M10 work planning](../porting-module-m10.md), M11 adoption and M12 shard release remain later phases;
no release or vendor bump is part of M9.
