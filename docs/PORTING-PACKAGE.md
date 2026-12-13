# Porting engine source package

The separate [`dsisnero/porting`](https://github.com/dsisnero/porting) app depends
on Chiasmus. This page describes the engine source export used for isolated
installation and Chiasmus release builds; it is not the app's Git dependency.

The `porting` source package contains the same implementation used by Chiasmus.
Canonical authoring remains in `src/porting.cr`, `src/porting/**` and
`src/chiasmus_porting.cr`. The exporter includes these files, package metadata
and the license. Generated exports are build artifacts, not a second source tree.

The initial package version is `0.1.0`; the hosted application keeps its own
version. This is local source packaging. Binary release archives, remote
publication and released dependency selection remain a separate delivery.

## Export and install

From a checkout with committed package inputs:

```sh
make package-porting
```

This creates `dist/porting/` and `dist/porting.tar.gz`. The package has a root
`shard.yml`, so an unrelated project can use it through Shards:

```yaml
dependencies:
  porting:
    path: /absolute/path/to/dist/porting
```

Run `shards install --local`, then use `require "porting"`. The core manifest
has no shard dependencies. The package also builds its own core command:

```sh
cd dist/porting
shards install --local
shards build chiasmus-porting
bin/chiasmus-porting capabilities
```

The unpacked source archive has the same root shape. Shards does not select a
subdirectory inside a Git repository; a future Git distribution must expose this
manifest at its repository root. The source package check verifies that shape
using an independent local Git repository and a fresh consumer installation.

To choose new destinations:

```sh
make package-porting PORTING_PACKAGE_DIR=/tmp/porting-export \
  PORTING_PACKAGE_ARCHIVE=/tmp/porting-source.tar.gz
```

Existing nonempty destinations are rejected. For development inputs, explicitly
set `PORTING_PACKAGE_FLAGS=--allow-dirty`; provenance then records whether package
inputs are uncommitted. Unrelated untracked notes and AppleDouble sidecars are
excluded. A development export is not a published release.

## Optional backends

The package's `profiles/native.yml`, `profiles/sqlite.yml` and `profiles/full.yml`
declare the existing pinned optional dependency sets. Copy a profile into a
consumer directory two levels below the package root, or adjust its `porting`
path dependency for another location, and run `shards install` there.

For example, from a full-profile consumer:

```sh
crystal build lib/porting/src/chiasmus_porting.cr \
  -Dporting_native -Dporting_sqlite -Dporting_process -o chiasmus-porting
```

Native discovery needs the tree-sitter runtime and explicit prebuilt grammar
paths. SQLite storage needs the SQLite runtime. Typed extraction selects both
native and SQLite backends. Process execution adds no shard dependencies and is
supported on macOS and glibc Linux; capability reporting remains explicit on
unsupported platforms. See the exported README and
[command/configuration guide](PORTING-CLI.md).

## Provenance and checks

`package-manifest.json` records the source commit, package-input dirty state,
SHA-256 hashes and byte sizes. Clean exports read committed Git blobs, avoiding
platform checkout newline differences. The source tarball normalizes archive
metadata and gzip time so repeated exports of identical inputs have identical
bytes. Source and destination guards run before publication; this exporter is
not the project's durable transaction engine.

```sh
make test-porting-package
make test-porting-package PORTING_PACKAGE_TEST_FLAGS=--optional
```

The core check performs real Shards path and Git installations from the exported
package, builds its command and exercises inventory, refresh and planning. It
clears ambient compiler/Shards overrides and limits source search to the
consumer's installed dependencies and the standard library. No root application
dependency installation establishes the package proof.

The optional check installs only the selected profile dependencies and tests the
installed package's native/parser/cache/typed behavior and guarded CLI workflow.
It can use explicitly selected existing local dependencies for offline testing:

```sh
make test-porting-package \
  PORTING_PACKAGE_TEST_FLAGS="--optional --dependency-source $PWD/lib"
```

That mode is an offline path override. Independent CI uses the profiles' pinned
Git/version declarations. The package workflow covers core installation on
Linux, macOS and Windows, the Crystal 1.20.2 floor on Linux, supported optional
backends on Linux/macOS, and unsupported process capability on Windows. An
authored workflow is not evidence that remote jobs or release archives passed.
