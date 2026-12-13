# M12 handoff: independent shard and release packaging

**Status: in progress; M12a complete, M12b archive/release and app adoption in progress (2026-12-13).** Read [parity.md](parity.md), the
[module roadmap](porting-module.md), and the completed
[M11c commands/adoption checkpoint](porting-module-m11c.md) first.

## Deliverable

Package the implemented Porting library and optional backends as an independently
consumable shard and command distribution. The local CLI and canonical source
wrapper already work; publication is a separate milestone, not a prerequisite to
using or verifying them in this checkout.

## Ordered checklist

1. Run baseline gates and audit the current independent CLI/consumer harnesses,
   transitive shard imports, release manifests, CI and Chiasmus/Crystal Forge
   resolution. Choose the source ownership/repository and compatibility contract
   before moving files. Split only into independently usable packaging deliveries.
2. Build from a minimal standalone shard manifest in a clean checkout; no hidden
   Chiasmus, Crig, MCP, Z3, SWI-Prolog or ambient source search paths. Keep the core
   stdlib-only and native/parser/cache/process/SQLite requirements explicit.
3. Make Chiasmus consume the same implementation through compatibility forwarding;
   preserve existing schema versions, public identities, curated ledger scope,
   byte-sensitive outputs and configured grammar/cache lifetimes. Update only
   mechanical implementation refs for moved code, without rewriting ledger claims.
4. Establish independent CI for core, optional backends and the actual CLI/config
   fixture workflow. Preserve transaction recovery, receipt freshness, guarded
   completion, parser concurrency and dependency rejection tests.
5. Build and verify platform archives with declared capabilities, hashes and
   runtime dependencies. The process runner remains unsupported on platforms
   where its cleanup contract cannot be provided; report that capability honestly.
6. Reconcile version/release order with Crystal Forge. Its canonical source wrapper
   is committed at `89597f1` on `codex/porting-cli-adoption`, worktree
   `/Users/dominic/.codex/worktrees/m11c-forge/crystal_forge`. Use the committed
   source change, not copied or installed-only scripts. Keep old complete releases
   usable for legacy wrappers and never replace immutable published cache entries.
7. Run full/core/backend/CLI/real-repo/parity gates, document package provenance
   and platform results, and commit completed source changes atomically. Published
   artifacts must pass the release/archive gates before consumers select them.

## Boundaries

No vendor bump, live ledger migration, parser/kind/identity switch or unrelated
embedding work. Keep `issues/chiasmus-1.md` untouched. Local CLI readiness and
source-wrapper verification do not imply a public package has been released.

## Audited delivery sequence

The audit identified independently usable source packaging and binary release
deliveries. Complete and commit each before starting its successor; M12 remains
open until publication/consumer integration is verified.

| Unit | Status | Deliverable |
| --- | --- | --- |
| [M12a](porting-module-m12a.md) | Complete | Root-shaped `porting` source package, stdlib-only core manifest, explicit optional profiles, real Shards path/Git installation, deterministic export and independent CI. |
| [M12b](porting-module-m12b.md) | In progress | Actual binary/archive integration, cross-platform runtime gates, publication and canonical consumer selection of the released package/toolchain. |

Keep canonical authoring in `src/porting*` in this repository and export only its
reviewed allowlist into a root-shaped package. This preserves hosted imports, the
real-repo sample path and path-derived identities while avoiding a second authored
implementation. Package name is `porting`, initial unpublished version `0.1.0`,
with `Porting`, `require "porting"` and `chiasmus-porting` unchanged. Shards has
local path/Git resolvers but no Git subdirectory selector; test installation from
the actual exported package root, not just an adjusted compiler search path.
The sibling unversioned `porting_helpers` scaffold is not the source of truth.

M12a does not create a remote repository or change application dependencies. A
future remote Git distribution must expose the package's `shard.yml` at its root;
publication provenance and ownership will be concrete before consumers switch.

M12a is implemented and locally verified, including actual installed package
behavior and deterministic source archives. Continue with the
[M12b handoff](porting-module-m12b.md). No public artifact or remote CI pass is claimed.

User-directed M12b ownership: the separate `dsisnero/porting` app depends on
Chiasmus. The engine is not moved and Chiasmus has no dependency on that app.
The internal engine source export remains a build/verification input.
