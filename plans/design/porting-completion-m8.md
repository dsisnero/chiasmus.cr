# M8 assessment and completion decisions

**Status:** complete, 2026-12-11.
The [M8 checklist](../porting-module-m8.md)
owns signoff. Legacy structural completion remains a separate compatibility
policy. Existing curated TSV remains authoritative; mutation tests use new stores.

## Explicit policy and evidence

Assessment consumes an immutable versioned policy, verification profile and
exact inventory ID. Required source files, target/test reference bindings and
executed check selections are explicit. Mapping, surface, oracle and review
criteria are delegated only to their explicitly configured trusted collectors;
generic matching, a test path or recorded status cannot supply these criteria.
The policy must identify nonempty applicable coverage and a known baseline.
Missing or unsupported required capabilities cannot yield vacuous completion.

`check` reads authoritative project and M7 receipt data, checks exact IDs and
required check/selection IDs and granularities, and recomputes freshness. It
runs no commands and changes no ledger state. Structured findings distinguish
satisfied, missing, stale, unsupported, no-evidence and unmet requirements.
M7's `evidence?` alone does not establish the policy's required coverage.

The trusted profile/collector assumptions from
[M7](porting-verification-m7.md) remain explicit. Configured execution reports
can attest a named criterion, but numerical test counts do not intrinsically
prove a human review or universal behavioral equivalence. Completion records
the concrete policy and evidence under which the engine accepted the transition.

## Storage and commit boundary

Completion requires explicit schema-v2 opt-in for a new SQLite ledger or an
explicit upgrade of an existing version-1 fixture store. Opening a store or
calling read/ordinary update does not silently migrate it. M7 receipt sidecars
retain their independent schema version 1. Upgrade must preserve project
identity, revision, rows, raw import and ordinary-operation history atomically.

Both ordinary updates and completion share a project-scoped operation-ID
namespace. The request digest binds command kind, exact ID, expected revision,
policy/profile configuration and authoritative evidence key. Identical committed
retry returns its original receipt before freshness/revision revalidation;
another request or command using that ID fails.

Completion acquires the ledger write transaction and obtains a consistent
pre-change snapshot from that held connection. The engine evaluates its own
policy/evidence guard; the public backend must not accept a caller's bare
`ready` or `success` flag. Freshness evaluation must use this held snapshot,
rather than reentering the project reader through another connection.

The row, project revision, history and completion receipt publish together.
After staging those writes, refetch immutable content-addressed evidence and
recheck relevant live files, tool/configuration fingerprints and policy just
before COMMIT. A failed guard rolls everything back. Dry run is inspectable
but reserves no revision and cannot bypass the eventual commit check.

Arbitrary external filesystem writers do not obey the SQLite lock. Immediate
fingerprint rechecks detect normal concurrent edits; they do not promise an
operating-system lock on every source file after the final observation.

## Certified current state

M7 verification binds the pre-write ledger revision. A successful M8 transition
advances that revision, so the original M7 receipt alone becomes ledger-stale.
The authoritative M8 receipt also binds the resulting revision and complete
post-image ledger digest, plus sufficient exact preimage context to revalidate
its evidence. `check` can recognize that certified current state and check its
external inputs without granting arbitrary rebases to M7 evidence.

Any unrelated later ledger write, different post-image, policy/profile change
or stale external input invalidates current certification. This exception is
limited to the engine's own proven completion transition. An imported `ported`
claim without an M8 receipt still needs fresh evidence and full policy checks.
Skip/divergence/unknown workflow decisions must not be overwritten as completion.

## Library use and findings

`require "porting"` exposes portable `Completion::Policy`, `Link`, `Requirement`,
`Assessment`, `Request`, `Receipt` and `Service`. Optional native adapters remain
outside that entrypoint. All public I/O methods, including supplied-snapshot
verification and assessment helpers, return `Channel(Outcome(T))`.

Policies cover one exact inventory ID and version. `source_paths` lists exact
relative files captured as source inputs; `targets` binds exact implementation
or target-symbol references to captured target files. An executed-test
requirement must additionally bind an exact ledger test reference to a captured
test file. A `path` reference must name that file exactly. Other reference
schemes remain opaque and must be explicitly associated with a captured file.
Directory inputs in the verification profile can supply these individual files;
the completion policy names files, not inferred directory coverage.

`ReviewedMapping` and `ExecutedTest` requirements are mandatory for readiness.
`Surface`, `Oracle` and `Review` are required when the policy declares them.
Every proof requirement names a configured check and exact selection ID plus
case/file/suite granularity. A broader suite selection does not automatically
stand in for a required case. Unsupported selections, zero/unknown execution,
missing links and empty source/target/proof coverage cannot satisfy the policy.
An identified source revision or manifest digest is required in the inventory
baseline. Empty policy collections produce explicit `NoEvidence` findings.

Assessment findings use `Satisfied`, `Unmet`, `Missing`, `Stale`, `Unsupported`
and `NoEvidence`. `ready?` requires a nonempty set of entirely satisfied
findings. It describes policy eligibility; a read-only or v1 backend may still
require explicit completion capability before a write. Storage/preflight
failures return typed outcome failures rather than fabricated policy findings.

With explicit existing `project`, `verifier`, `policy`, `profile` and M7
`evidence`:

```crystal
service = Porting::Completion::Service.new(project, verifier, policy, profile)
report = service.check("exact-id", evidence: evidence.sha256).receive.value!
revision = project.read.receive.value!.revision
token = Porting::OperationID.new("completion-1")
preview = service.dry_run_complete("exact-id", evidence: evidence.sha256,
  expected_revision: revision, operation_id: token).receive.value!
certificate = service.complete("exact-id", evidence: evidence.sha256,
  expected_revision: revision, operation_id: token).receive.value!
current = service.check("exact-id").receive.value!
```

`check` may load the latest authoritative completion certificate when no evidence
key is supplied. Imported `ported` claims without a certificate do not receive
that treatment. `receipt(operation_id)` reads the typed completion receipt;
the ordinary project `receipt` API rejects completion IDs, and completion
lookup rejects ordinary update IDs. `history` retains their shared changeset
format. Ordinary updates still cannot assign `ported`.

For new fixture stores, `SQLiteStore.seed(directory, seed_json, completion: true)`
creates v2 explicitly. The default remains v1. For existing v1 fixture stores,
`SQLiteStore.upgrade_for_completion(directory)` atomically adds the closed
`update_id`/`complete` command tag and advances `PRAGMA user_version` to 2,
without changing project identity, revision or recorded operations. Repeating
the upgrade is idempotent. `open` supports both versions and does not upgrade.
Completion on v1 returns `CompletionUnsupported`.

Completion receipts bind operation/request version and digest, exact ID,
before/after revisions, baseline, policy, profile, evidence content address,
complete ledger pre/post-image digests and resulting row digest. Lookup checks
receipt/history agreement and reconstructs the request digest from stored
fields, rejecting internally inconsistent records. Version/digest encodings
are explicit typed JSON protocols, not RFC8785 canonicalization claims.

## Evidence

Final gates pass: lint 209 files; full suite 1,789 examples with zero failures,
errors or pending; standalone 76 examples plus isolated consumer and two
dependency tests; 16 native SQLite examples on local system temporary storage
and an external-SSD temporary directory outside the checkout. Server no-codegen,
46 Python tests and strict inventory/ref 867, source 867 and tests 1,603 pass,
using cached v0.3.5 `chiasmus-tree-sitter`. Diff/roadmap checks pass. The full
suite needs localhost access for its existing HTTP fixtures. No assertions were weakened.

Characterization covers exact/absent/excluded IDs, policy/version/profile and
selection-granularity mismatches, missing/empty/zero/stale evidence, explicit
v1-to-v2 opt-in preserving original history and evidence, cross-command token
conflicts, copied policy collections, precise imported JSON and legacy archive
preservation, and certification of an imported `ported` claim. Commit barriers
edit source/configuration or remove the sidecar after staged writes; every
failure leaves row, revision, history and receipt unchanged. A real SQL trigger
failure proves rollback. Independent processes exercise a spilled rollback
journal before COMMIT, a busy competing writer, and a lost post-COMMIT response
with restart, certified-state assessment and original-receipt retry. A runner
that raises on execution proves `check`, dry run and completion only read evidence.

No live ledger, TypeScript inventory, parser, baseline or identity migration is
part of M8. CLI/skill adoption and shard release remain later work.
Resume with [M9 baseline refresh and identity migration](../porting-module-m9.md).
