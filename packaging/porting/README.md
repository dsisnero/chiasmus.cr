# Porting

This is the Porting **engine** source export maintained by Chiasmus. The separate
[`dsisnero/porting`](https://github.com/dsisnero/porting) application depends on
Chiasmus and delegates to its APIs; Chiasmus does not depend on that application.

Porting provides Crystal APIs for inventory, reconciliation, planning, verification
evidence and reviewed migration. This source package is maintained in
[Chiasmus.cr](https://github.com/dsisnero/chiasmus.cr). The package manifest
records the source revision, dirty status, and SHA-256 and byte size for each
payload file.

## Core library and CLI

Extract the archive if you received one. From the package directory run
`shards install --local` and `shards build chiasmus-porting`. The core has no
shard dependencies. Run `bin/chiasmus-porting capabilities` to see the
commands supplied by the build.

A separate consumer can depend on the unpacked package by path.

```yaml
dependencies:
  porting:
    path: ../porting
```

Use `require "porting"` for the core API.

## Optional backends

The `profiles/` manifests list the dependencies for native discovery, SQLite,
and the combined build. From the package root, create a consumer directory such
as `profiles/full`, copy `profiles/full.yml` there as `shard.yml`, and run
`shards install` from that directory. Keep the directory two levels beneath the
package root so the example's relative dependency resolves. Build the command
with all three backend flags.

```sh
crystal build lib/porting/src/chiasmus_porting.cr \
  -Dporting_native -Dporting_sqlite -Dporting_process -o chiasmus-porting
```

For `profiles/native.yml` or `profiles/sqlite.yml`, build with the single
corresponding flag. A consumer can also list the same dependencies alongside
its own `porting` dependency and select optional APIs with explicit imports.

- `porting_native` requires the tree-sitter runtime library and explicit paths
  to prebuilt grammar libraries in the CLI configuration. Use
  `require "porting/native_discovery"` or `require "porting/parser"` for APIs.
- `porting_sqlite` requires the SQLite runtime library. Use
  `require "porting/sqlite"` for project storage,
  `require "porting/extraction_cache"` for the extraction cache and
  `require "porting/verification/sqlite"` for receipt storage. Typed extraction
  and its CLI command use the combined profile.
- `porting_process` adds no shard dependencies. Use
  `require "porting/verification/process"` for the API. Process verification
  supports macOS and glibc Linux. The CLI's `capabilities` output reports whether
  the process runner is supported on the host.
