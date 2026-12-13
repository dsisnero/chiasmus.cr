# M12b handoff: archive verification and release adoption

**Status: in progress (2026-12-13).** Read [parity.md](parity.md), [M12](porting-module-m12.md)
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

## User-directed ownership and current execution

The user explicitly requested `crystal init app porting` in the parent directory
and publication at `dsisnero/porting`, then clarified that **Porting depends on
Chiasmus, not the other way around**. This supersedes independent-engine Git
extraction. The command was executed at
`/Volumes/extreme_ssd/repos/github.com/dsisnero/porting`; the new public repository
was created at `https://github.com/dsisnero/porting`. Its source is not yet pushed.

Keep all engine implementation in Chiasmus. The app facade imports
`chiasmus/porting`, and its executable imports `chiasmus/porting/cli` and invokes
`Porting::CLI.run(..., program_name: "porting")`. It has one exact Git dependency
on Chiasmus and no engine copy. Local core/full builds and four app subprocess
specs per build pass using an explicit development override; publication must
replace the provisional dependency pin with a public verified API commit and
produce a real Git-backed lockfile. No reverse dependency or inventory migration.

The internal engine export remains useful for the Chiasmus archive producer. Its
release asset is named `porting-engine-0.1.0-source.tar.gz` to distinguish it from
the separate application. Chiasmus candidate version is `0.3.6`; no tag/release
has been published. The release candidate branch is `codex/porting-release`.

Baseline passes lint 270 and full 1,833 examples (5:41), strict refs/source 867
and test parity 1,603. The new engine path/program-name specs pass six examples;
local release/package tests pass 76. Actual archive building exposed a missing
self-contained graph execution-pool import, now repaired and verified in four
standalone semantic builds. Windows native scope paths use Path-relative
containment and reject descendant reparse points without changing Unix IDs.

Local final gates pass: lint 271; full 1,839 examples with zero failures/errors/
pending (6:50); six focused path/program-name specs; standalone facts/parity/plan/
complete semantic builds; fresh optimized legacy tools and an optimized engine
CLI built from the verified source package. The complete local macOS toolchain
passes release smoke (Porting workflow, Ruby facts, RSpec, Java/Go reconciliation
and large Rust), plus canonical wrapper capability resolution. Release/package/
comparison Python contracts pass 77 tests; installed package backends and all
129 standalone/storage specs pass, plus no-codegen server compilation. Untagged workflow builds use safe
`candidate-<commit>` archive labels; official tag names remain unchanged.

Pending: candidate commit/push and draft PR, actual remote package/archive
matrices, public app Git pin/lock/build/spec proof, then publication and canonical
consumer adoption. Source code is still local in the created app repository.
No public release or Linux/Windows runtime result is claimed.
