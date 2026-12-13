# Release Toolchain Requirements

Release archives contain discover, facts, parity, plan, and complete CLIs, their
matching grammar libraries, and toolchain-manifest.json. Install the whole
archive as a unit. Independent binary replacement is unsupported.

The next release candidate also includes `chiasmus-porting`, built from a
manifest-verified engine source archive with explicit pinned backend dependencies.
Archives advertising `porting.cli-v1` must contain the platform's executable and
pass its actual configuration/workflow smoke. Old archives without that capability
retain their existing requirements. `porting_cli: 1` records the JSON protocol.

The separate [`dsisnero/porting`](https://github.com/dsisnero/porting) application
depends on Chiasmus and calls its Porting APIs. Chiasmus does not depend on the
application, and engine implementation is not copied into it. The companion
`porting-engine-0.1.0-source.tar.gz` asset is the internal engine export, not the
application repository.

## Supported Release Platforms

| Archive platform | Architecture |
|---|---|
| Linux | x86_64 |
| macOS | aarch64 (Apple Silicon) |
| Windows | x86_64 |

macOS Intel and Linux ARM64 are not produced by the current release matrix.
A successful build-runner smoke test does not establish support for every OS
version or a host without the runner's system libraries.

The Porting process backend is available on macOS and glibc Linux. Windows
archives report it unsupported and exercise native discovery, typed cache,
inventory and SQLite update behavior instead. A process-enabled build cannot
advertise executable verification on an unsupported platform.

## Runtime Libraries

The binaries are dynamically linked. The archives are not fully self-contained.

For the published macOS v0.3.2 parity tools, inspection with `otool -L` shows
Homebrew dependencies at these paths:

- `/opt/homebrew/opt/sqlite/lib/libsqlite3.dylib`
- `/opt/homebrew/opt/openssl@4/lib/libssl.4.dylib`
- `/opt/homebrew/opt/openssl@4/lib/libcrypto.4.dylib`
- `/opt/homebrew/opt/tree-sitter/lib/libtree-sitter.0.27.dylib`

Install compatible libraries before running that release. A different major
OpenSSL or tree-sitter version does not satisfy these paths automatically.
Never create compatibility symlinks between incompatible library versions.

Linux consumers must provide the shared libraries reported by `ldd` for their
release binaries. The release is built on ubuntu-latest; compatibility with older
glibc distributions is not established. Windows packages include sqlite3.dll
next to the executables; keep runtime DLLs beside the tools.

For each release, inspect every executable and grammar with the platform loader
tools (`otool -L`, `ldd`, or Windows dependency inspection). To claim standalone
portability, bundle redistributable dependencies with package-relative loader
paths and test on clean hosts. That clean-host verification remains required.

## Packaged Grammars

The current packaging loop attempts to include these native grammars:

Crystal, Go, Java, JavaScript, Python, Ruby, Rust, Scala, TypeScript, and TSX.

Java, Go, and Crystal are mandatory in the manifest; release smoke checks also
require Ruby for facts and static RSpec discovery. Inspect the archive's
manifest for the actual shipped files. Library/extractor support for other
languages does not imply that their grammars are packaged. In particular, the
current loop does not ship C#.

## Skill Integration

Crystal Forge installs and verifies one release into
`~/.cache/chiasmus/toolchains/<platform>/<tag>`. It checks the GitHub asset
SHA-256 digest and every manifest file hash and size. Archive names and manifest
capabilities must remain compatible with its resolver. The manifest includes
all packaged runtime libraries and documentation.

New archives advertise `discover.test-reports` for the versioned tests-only JSON
contract and `discover.rspec-static` for the compiled static RSpec provider.
The archive smoke check exercises these capabilities using its bundled Ruby
grammar. Older releases advertising only `discover.tree-sitter` do not establish
RSpec support. These capabilities describe source declarations; they do not
promise runtime example expansion or require Ruby/RSpec to execute project code.

The shell wrappers need Bash, Ruby, and Python 3; Windows users can use Git Bash.
Export `CHIASMUS_VERSION=<exact-tag>` to pin the skill. Offline operation requires
a verified cache or a complete manually provisioned toolchain.

Run the release smoke tests against the extracted archive before publishing.
After publication, from the canonical Crystal Forge parity skill directory, run
`bash scripts/install_chiasmus_toolchain.sh --version <tag>` and then
`CHIASMUS_VERSION=<tag> bash scripts/verify_skill_install.sh /path/to/port java tree-sitter`.
Repeat both commands with `CHIASMUS_TOOLCHAIN_OFFLINE=1` to verify the pinned
cache without network access. Record platform-specific results; fixture tests
and local macOS results do not verify Linux or Windows.

## Candidate verification and publication ordering

The release workflow can be dispatched on a candidate branch. Untagged builds
use a `candidate-<commit>` archive suffix; safe release tags retain their exact
tag names. This avoids treating a branch slash as a filesystem path. Build
manifests bind the actual checked-out commit, including annotated tag builds.

Publication waits for both the reusable source-package matrix and all binary
archive jobs. Every platform builds the new command from an extracted, verified
engine source package. Linux uploads the platform-independent source archive
once. `SHA256SUMS` covers source and binary assets. A dispatch builds reviewable
artifacts and does not publish a release; tag publication occurs only after the
required jobs pass.
