# M12a handoff: independently installable source package

**Status: complete (2026-12-13).** Read [parity.md](parity.md), the
[M12 parent](porting-module-m12.md), and the completed
[M11c command decisions](design/porting-cli-m11c.md) first.

## Deliverable

Export the single authored Porting implementation as a root-shaped `porting`
package with a real minimal Shards manifest. Install and run it independently
through Shards, with no hosted Chiasmus dependencies or ambient source paths.
The initial package version is `0.1.0`, unpublished and separate from the hosted
application's version. Keep the namespace, require paths and CLI name intact.

## Audit and ownership decisions

Baseline lint passes 270 files; full 1,833 examples pass with zero failures/errors/
pending (3:36). Current strict parity uses cached v0.3.5 `chiasmus-tree-sitter`.
The M11 consumers demonstrate source isolation but copy sources and set
`CRYSTAL_PATH`; they do not establish independent package installation.

Keep canonical authoring at `src/porting.cr`, `src/porting/**` and
`src/chiasmus_porting.cr`. Export an allowlisted root-shaped directory/archive
from these files and checked-in package metadata, rather than moving real sample
paths or maintaining a second source tree. Chiasmus already uses this shared
implementation; no new graph/parser/ledger engine or forwarding copy is needed.

The core shard manifest has no dependencies. Optional profiles declare the exact
existing native and SQLite pins, including transitive manifest dependencies. A
consumer explicitly selects these profiles/backends; core installation cannot
pull hosted libraries. Shards has no Git subdirectory selector, so test a real
exported root using both path and local-Git dependencies.

## Ordered checklist

1. Export only Porting sources, CLI, license and package metadata. Bind file
   hashes, version and source commit; mark explicitly permitted dirty inputs
   honestly. Ignore unrelated untracked user notes and AppleDouble metadata.
2. Reject unsafe/symlinked inputs and existing nonempty destinations. Capture and
   validate inputs before publishing the directory/archive. Repeated identical
   inputs must produce deterministic source archive bytes.
3. Install the exported package from a fresh consumer with its own manifest via
   actual Shards path and local-Git resolvers. Scrub compiler and Shards overrides;
   no direct import from the original checkout may establish the package proof.
4. Build and exercise the installed core library and CLI; separately select
   optional dependencies and run native/cache/parser/workflow checks. Preserve
   prior boundary rejection, freshness, recovery and identity assertions.
5. Add independent CI without root application `shards install` or solver/LLM
   dependencies. Match runtime support to platform; do not claim authored CI
   matrices were executed locally.
6. Run exporter/CI contracts, appropriate standalone/backend/CLI/repo gates,
   `make lint`, `make test` and strict parity. Refresh the handoff and commit the
   completed source packaging feature atomically.

## Boundaries and next step

This delivery makes the source package independently installable. Binary archive
integration, remote publication and switching consumers to a released dependency
remain M12b. No application manifest, vendor pointer, live ledger, parser/kind/
identity policy or `issues/chiasmus-1.md` changes.

## Implemented evidence

The exporter selects 99 canonical Crystal source files plus the minimal manifest,
README, license and optional profiles. It records SHA-256/size and source commit/
dirty scope, reads clean source from captured Git blobs, rechecks input capture
before publication and normalizes source archive metadata. Unrelated notes and
sidecars are excluded. There is no second maintained implementation.

Nine exporter tests and five CI contract tests pass, including deterministic
bytes, unsafe destinations, symlink/nonregular inputs, dirty opt-in, source/HEAD
races and cleanup after publication failure. Together with existing comparison/
release checks, 60 Python tests pass. `actionlint` passes the independent workflow.

Actual Shards installations pass using path, cold file-Git and offline file-Git
dependencies. The package builds its core command with `shards build`; core
consumer and inventory/refresh/planning scenarios run from installed sources.
Process-only, native-only, SQLite-only and combined profiles report accurate
capabilities. Installed native/parser/cache/typed fixtures and all 123 standalone/
storage specs pass, together with actual verification/assessment/update/complete/
refresh/migrate/reconcile/plan subprocess fixtures and stale-evidence guards.

Local optional dependencies use explicitly declared offline path overrides to
the existing selected shards. Online CI resolves the checked-in profile pins.
Core CI covers latest Linux/macOS/Windows and Crystal 1.20.2 on Linux; optional
CI covers macOS/glibc Linux, and Windows checks the unsupported process backend.
The YAML/contract checks pass locally; hosted jobs were not run. Fresh macOS
grammar builds pass parser and typed gates, and the process-enabled Windows
target passes semantic compilation; neither proves Windows/Linux runtime gates.

Repository gates pass: lint 270; full 1,833 examples with no failures/errors/
pending; no-codegen server; read-only CLI smoke 867 rows/45 native/7 typed/5
surfaces/19 declaration facts; strict refs/source 867 and test parity 1,603
using cached v0.3.5 `chiasmus-tree-sitter`. No application source/spec, dependency
manifest/lock, inventory rows, upstream pointer or identities changed.

See [source-package commands](../docs/PORTING-PACKAGE.md) and continue with
[M12b archive/release adoption](porting-module-m12b.md). M12 remains open; source
package `0.1.0` is not publicly released.
