# M12b handoff: archive verification and release adoption

**Status: not started.** Read [parity.md](parity.md), [M12](porting-module-m12.md)
and the completed [M12a source packaging](porting-module-m12a.md) first.

## Deliverable

Integrate the independently installable source package and actual standalone CLI
into verified distributions. Establish platform execution and publication
provenance before consumers select a released artifact. Local use and source
package installation already work; this delivery closes the release boundary.

## Ordered checklist

1. Run baseline gates. Audit source export, root release/manifest/smoke scripts,
   platform runtimes, CI and the canonical Crystal Forge resolver. Preserve old
   complete bundles and their immutable cache entries.
2. Choose concrete source-package publication ownership and version/tag ordering.
   `porting` is initially `0.1.0`; the hosted application has its own version.
   A future Git dependency needs the exported `shard.yml` at its repository root,
   since Shards does not select a Git subdirectory. Do not silently make the
   hosted application manifest the independent library manifest.
3. Add the actual `chiasmus-porting` executable to the existing complete archive
   with `porting.cli-v1` only when built and verified. Require the exact platform
   executable whenever that capability is advertised; old manifests without it
   must remain valid for legacy consumers. Declare hashes and runtime dependencies.
4. Run the independent source-package CI and archive smoke matrix. Core and
   optional dependency installs must use only the package and selected profiles.
   Run process verification/completion/migration fixtures on macOS and glibc Linux;
   verify honest unsupported process capability plus supported read/native/SQLite
   behavior on Windows. Semantic cross-compilation is not platform execution.
5. Verify extracted source and binary archives, provenance, input hashes, legacy
   byte contracts, actual CLI/config workflow and real-repo read-only smokes.
   Test the canonical wrapper against the complete verified distribution.
6. Coordinate the committed Crystal Forge source change `89597f1` on
   `codex/porting-cli-adoption` at
   `/Users/dominic/.codex/worktrees/m11c-forge/crystal_forge`. Point consumers at
   the verified published dependency/toolchain without copied or installed-only
   scripts, implicit identity migration or replacing immutable cached releases.
7. Commit completed features atomically and refresh the handoff with exact
   platform/job/artifact results and publication status. Do not label an authored
   workflow or a local source export as a successful public release.

## Boundaries

No upstream/vendor bump, live ledger migration, parser/kind/identity switch or
unrelated embedding work. Keep `issues/chiasmus-1.md` untouched. The source and
command implementations remain single-owned; release integration must consume
the exported package, not introduce another authored implementation.
