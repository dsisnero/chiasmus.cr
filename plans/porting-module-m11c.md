# M11c handoff: standalone commands and canonical skill adoption

**Status: complete (2026-12-12).** Read [parity.md](parity.md), [M11](porting-module-m11.md)
and the completed discovery/parser/extraction/cache and command-workflow decisions.

## Concrete deliverable

Expose the implemented porting workflow through a standalone command/configuration
adapter and adopt it through canonical skill wrappers. The library is already
used by this repository; this milestone supplies the unified operational interface.
General Chiasmus graph/MCP/LLM/solver responsibilities remain hosted.

## Ordered checklist

1. Run baseline gates and audit existing CLI formats, toolchain resolver manifests,
   capability checks and the canonical Crystal Forge wrappers. Capture existing
   bytes and failure/exit semantics before changing adapters.
2. Define explicit versioned project configuration for roots, scopes, language/
   grammar providers, inventory/store selection, verification profiles/policies,
   reviewed migration and planning inputs. Use implemented contracts rather than
   a second writable policy source. Keep legacy defaults through compatibility
   adapters and require explicit opt-in for seeded/migrated mutable stores.
3. Implement standalone commands for discovery/typed inputs, inventory reads,
   verification, assessment, guarded updates/completion, reviewed refresh/migration
   and planning. Commands call the shared engines once. New machine-readable
   outputs are versioned and failures expose actionable capabilities/categories;
   missing capabilities or empty unknown scope cannot appear successful.
4. Preserve existing Chiasmus entrypoints and byte-sensitive formats during a
   documented transition. Keep stdlib-only core and optional native/process/SQLite
   selection. Independent builds must not import application, Crig, MCP or solvers.
5. Exercise fixture-only end-to-end workflows through the actual binary/config:
   discover, inspect/propose, execute explicit verification, assess, update/complete,
   refresh/migrate, plan and detect stale evidence. Preserve concurrency, abandoned
   caller, transaction recovery, exact identity and all previous guard assertions.
6. Prepare canonical wrapper changes in their source repository, never by copying
   installed scripts. Reconcile release ordering: test the command/capability path
   against an explicit verified local toolchain before published shard artifacts
   exist; immutable release caches must not be silently replaced. Coordinate any
   external checkout changes explicitly and keep reviewable provenance. Installed-
   only edits or uncommitted patches do not prove adoption.
7. Keep downstream regex inventories until separately reviewed migration. Run all
   full/core/backend/CLI/real-repo, Python and strict parity gates, refresh the live
   handoff and commit each completed feature atomically. Split implementation only
   when audit establishes independently usable deliveries, with M11 kept open.

## Boundaries

No live ledger migration, vendor bump, identity/parser/kind switch, global tool
installation or untracked note changes. Shard packaging/publication and final
independent CI/archive release gates remain M12; do not imply publication from a
successful local command build.

## Command-boundary audit

M11b3 is committed at `a62ba2c`. Baseline lint passes 262 files; the isolated
full suite passes 1,833 examples with no failures/errors/pending (3:45). Strict
inventory/ref and source gates pass 867, test parity 1,603 with cached v0.3.5
`chiasmus-tree-sitter`.

Keep existing entrypoints and byte-sensitive formats intact. In particular,
`chiasmus-complete` is the legacy structural check, not M8's executed-evidence
completion. Add the separate `chiasmus-porting` versioned JSON interface with
explicit config-relative roots and closed-key requests. New native discovery
uses configured parser-owned trees; it does not reinterpret existing regex
inventories. Core, native, process and SQLite compile selections remain explicit.
Typed extraction currently selects native plus SQLite because its shared service
imports the optional extraction cache.

The local CLI and canonical source wrapper are one adoption milestone; completion
requires the actual executable/config workflow and manifest-verified wrapper test,
not just independently passing library tests. Crystal Forge changes are isolated
in branch `codex/porting-cli-adoption` at
`/Users/dominic/.codex/worktrees/m11c-forge/crystal_forge`; installed skill sources
and immutable published release caches remain unchanged.

## Implemented evidence

[Command decisions](design/porting-cli-m11c.md) and the
[command guide](../docs/PORTING-CLI.md) describe versioned transport, explicit
backend/configuration boundaries and domain-owned workflow contracts. The CLI
provides inventory, discovery, typed extraction with optional `typed_cache`,
reconciliation, explicit store initialization, verification/assessment, guarded
updates/completion, reviewed refresh/migration and deterministic planning.

Final gates pass: lint 270; isolated full 1,833 examples with zero failures/errors/
pending (3:42); core 97 plus boundary probes; native/cache/parser/typed independent
consumers and two rejection tests each; server no-codegen; Python comparison/
release 46; strict inventory/ref 867, source 867 and tests 1,603 with cached
v0.3.5 `chiasmus-tree-sitter`. The CLI harness passes five actual build variants,
two compiler rejection probes, strict scope permissions, configured Ruby/RSpec,
typed cold/warm caching and fixture workflow subprocesses. Failed checks retain
receipts; stale evidence cannot certify completion; dry runs do not advance
revisions; update/migration retries retain existing idempotency and history.

The configured Ruby selector query now orders receiver before method. This
configured-only repair is covered by exact declaration/test/provider assertions;
legacy predicate queries and IDs are unchanged. Shared discovery relocation
replaces the typed cache's duplicate projection. Directory walk strict errors
are opt-in for the CLI; hosted default behavior is unchanged.

Both real-repo API and CLI smokes pass 867 rows, 45 native items, 7 typed
declarations, 5 surfaces and 19 declaration-fact rows, with source/config/ledger
hashes unchanged. No TypeScript inventory rows, dependency manifests, compiler
floor, upstream pointer, identity/kind/parser policy or live ledgers changed.

Canonical Crystal Forge wrapper adoption is committed at `89597f1` on
`codex/porting-cli-adoption`, in the worktree above. Its 44 Python tests and
existing Ruby suites (24 runs, 191 assertions) pass. Actual capabilities, inventory,
discovery, typed extraction and the complete fixture workflow also pass through
the canonical wrapper using an explicitly staged complete manifest-verified
local toolchain. This is committed source adoption, not a global installation or
a published release. Installed skill files and existing release caches are intact.

M11 is complete. Continue with [M12 shard/release packaging](porting-module-m12.md).
Local use and verification require no further functional milestone.
