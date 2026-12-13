# Testing Guide

## Testing Philosophy

This repo is a porting project and an MCP runtime. The tests therefore need to prove two things:

1. Crystal behavior matches the intended upstream behavior
2. the server still works as an actual MCP tool host

That is why the suite spans both low-level unit coverage and full in-memory MCP flows.

## What Gets Tested

### CLI and entrypoints

These specs check:

- `--version`
- `--healthcheck`
- CLI help output
- executable entrypoint behavior

### MCP transport and tool registration

These specs cover:

- `initialize`
- `tools/list`
- tool gating when optional backends are missing
- cancellation boundaries
- end-to-end tool execution over in-memory transports

### Formalization and solver flows

These specs exercise:

- template lookup
- solve/fallback behavior
- linting
- Z3 execution
- Prolog execution
- learning and skill persistence behavior

### Graph, discovery, and parser flows

These specs cover:

- discovery CLI behavior
- parser and grammar loading
- call-graph extraction
- graph algorithms
- snapshot diffing
- concurrency-sensitive file and parser paths

### Search and review

These specs cover:

- semantic-search corpus generation
- embedding cache behavior
- review-plan generation and delta-review handling

### Parity tooling

These specs verify the inventory and manifest helpers that keep the Crystal port aligned with upstream.

## Core Commands

Run the repo gates:

```bash
make format
make lint
make test
```

## Focused Test Runs

Examples that are useful during development:

```bash
crystal spec spec/mcp_server/tools/formalize_spec.cr
crystal spec spec/mcp_server/tools/solve_spec.cr
crystal spec spec/chiasmus/review_spec.cr
crystal spec spec/mcp_server/mcp_integration_spec.cr
crystal spec spec/chiasmus/graph/
```

If you want the same cache behavior used in most local verification passes:

```bash
CRYSTAL_CACHE_DIR=$PWD/.crystal-cache crystal spec spec/mcp_server/tools/formalize_spec.cr
```

## Release-Oriented Verification

Before tagging a release, verify at least these:

```bash
make lint
make test
./bin/chiasmus --healthcheck
./bin/chiasmus-agent --help
./bin/chiasmus-discover --help
./bin/chiasmus-grammar --help
./bin/chiasmus-parity --help
```

That mix validates both the library and the distributed binaries.

## Reading Failures

A few failure patterns are common:

- MCP breakage often appears first in `initialize` or `tools/list` tests
- no-LLM regressions usually show up in formalize/solve/learn behavior or tool gating
- graph regressions often come from grammar lookup, parser availability, or shared-state assumptions
- semantic-search regressions often come from embedding provider resolution or cached vector shape mismatches

## Notes for Contributors

- Prefer adding a focused spec before changing behavior.
- If a bug depends on concurrency, preserve that shape in the regression test instead of rewriting it into a synchronous example.
- If the behavior comes from upstream, keep the assertion language aligned with the upstream contract.

## Standalone porting boundaries

`make test-porting` compiles an isolated stdlib-only consumer and runs portable
specs plus dependency rejection tests. It does not opt into native backends.

`make test-porting-native` verifies the optional `porting/native_discovery`
backend independently of Chiasmus. It copies only the required Porting sources
and declared native shard sources into a temporary project, rejects forbidden
imports, overlaps discovery across two checkout roots and compares native,
regex, failure and provider-signature bytes with the pre-extraction capture.
It requires the checkout's Ruby grammar and native tree-sitter runtime. Set
`PORTING_DISCOVERY_GRAMMAR_DIR` to use another explicit grammar directory;
the test never downloads grammars or installs tools. See
[M11a decisions](../plans/design/porting-native-discovery-m11a.md).

`make test-porting-extraction-cache` compiles a separate cache consumer using
only the optional cache sources, `sqlite3`/`db` and stdlib. It checks captured
pre-extraction schema/rows, bundle validation and size limits, directory/input
capture, concurrent writers, leases, shutdown and SQLite contention. On Crystal
1.21+, asynchronous cache work uses two dedicated workers; the 1.20 cooperative
fallback is not a guarantee against native lock waits blocking that context.
Two rejection tests prevent parser/application/ledger imports. See
[M11b1 decisions](../plans/design/porting-extraction-cache-m11b1.md).

`make test-porting-parser` checks the optional `porting/parser` backend with
explicit prebuilt Ruby grammars. Independent configurations remain isolated even
when global grammar search points to a valid grammar. It checks reset/timeout/
retry, native tree ownership, immutable configuration and two rejected dependency
cases, with no implicit XDG state or installation.

`make verify-porting-repo` is a read-only API smoke on this checkout: it parses
real Crystal source without syntax errors, runs discovery on that tree, reads the
curated inventory, verifies cold/warm temporary caching and checks that the ledger
is unchanged. It needs the checkout's Crystal grammar. See
[M11b2 decisions](../plans/design/porting-parser-m11b2.md).

`make test-porting-typed-extraction` checks the configured Java/Go/Crystal/Rust
adapter in an independent source tree. It covers exact pre-move typed bytes,
method surfaces/declaration facts, real-tree query grammar isolation, ordered
failures and cache invalidation/corruption, plus two dependency rejection tests.
The real-repo smoke now also checks typed identities, callable parameters/return
types, declaration facts and configured cache equality. General graph/call/insight
facts remain the hosted command's responsibility. See
[M11b3 decisions](../plans/design/porting-typed-extraction-m11b3.md).

`make test-porting-cli` builds actual core, native-only, SQLite-only, process-only
and combined commands in an independent copied source tree with only selected
optional shards. It checks capabilities, two dependency rejection probes,
config-relative scope, configured Ruby/RSpec behavior, strict traversal errors,
typed cache replay and fixture-only verification/completion/migration/planning.
Failed verification retains its receipt; stale evidence cannot certify a write.

`make verify-porting-cli-repo` builds the local full command and invokes it using
[`plans/porting-project.json`](../plans/porting-project.json). It checks all 867
inventory rows and the real `naming.cr` projections (45 native items, 7 typed
declarations, 5 surfaces, 19 declaration-fact rows), with exact config/source/
ledger hashes unchanged. See [the command guide](PORTING-CLI.md).

`make test-porting-package` exports and validates a source archive, installs it
through actual Shards path and local-Git resolvers in isolated consumers, and
builds/runs the installed core library and CLI. Optional profiles add native,
SQLite and process builds, the configured CLI workflow, backend fixtures and all
123 standalone/storage specs. Local optional checks can explicitly select
existing dependencies with `PORTING_PACKAGE_TEST_FLAGS="--optional --dependency-source $PWD/lib"`;
CI resolves the profiles' pinned dependencies independently. Exporter and workflow
contracts test provenance, deterministic bytes, input races, unsafe destinations
and required CI gates. See [source packaging](PORTING-PACKAGE.md).
