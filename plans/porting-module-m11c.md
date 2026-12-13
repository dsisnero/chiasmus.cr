# M11c handoff: standalone commands and canonical skill adoption

**Status: not started.** Read [parity.md](parity.md), [M11](porting-module-m11.md)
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
