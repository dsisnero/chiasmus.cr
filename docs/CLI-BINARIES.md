# CLI Binaries

For packaged platforms, grammars, and runtime prerequisites, see
[release requirements](RELEASES.md).

`shard.yml` builds the existing executables; `make build-porting` builds the new
standalone command separately. They split into the **MCP server** family
(LLM-facing) and the **parity toolchain** family (porting/verification). All
parity binaries consume or emit Prolog facts (`defines/5`, `calls/2`, …) via
`chiasmus-facts` and share the rule-data schema in
[`parity-rule-data.md`](parity-rule-data.md).

| Binary | Family | One-liner |
|---|---|---|
| `chiasmus` | server | MCP server (stdio / streamable HTTP) over the graph + formal-verification tools |
| `chiasmus-agent` | server | interactive, graph-aware formal-solving CLI |
| `chiasmus-grammar` | toolchain | install/compile/update/cache tree-sitter grammars |
| `chiasmus-discover` | toolchain | enumerate declarations or tests (TSV/JSON) |
| `chiasmus-facts` | toolchain | extract layer-A Prolog facts from a source tree |
| `chiasmus-parity` | toolchain | curated-ledger parity report + reconciliation/diff formats |
| `chiasmus-plan` | toolchain | plan a port from source facts (rank/slice/seed/track) |
| `chiasmus-complete` | toolchain | completion gate over the curated ledger |
| `chiasmus-porting` | standalone | explicitly configured inventory, extraction and guarded porting workflow |

Build the optional standalone command with `make build-porting`. Its versioned
JSON interface and project/request configuration are documented in
[standalone porting commands](PORTING-CLI.md). It uses shared Porting services;
the legacy commands above retain their existing formats and semantics.

---

## `chiasmus` — MCP server

Starts the Model Context Protocol server that exposes the graph and
formal-verification tools (`chiasmus_graph`, `chiasmus_verify`, `chiasmus_map`,
`chiasmus_review`, …). Runs over stdio by default.

```bash
chiasmus                 # MCP server over stdio
chiasmus --version
chiasmus --healthcheck   # in-memory MCP handshake, no child process
chiasmus --streamable PORT   # HTTP streamable transport (debugging)
```

See [ARCHITECTURE.md](ARCHITECTURE.md) and [../README.md](../README.md).

## `chiasmus-agent` — interactive agent CLI

A graph-aware, LLM-backed CLI for asking formal/verification questions about
code files. Either runs a formal solve (`--ask`) or a graph analysis over the
provided files.

```bash
chiasmus-agent [options] [command] [question...]
```

## `chiasmus-grammar` — grammar manager

Installs, compiles, updates, and caches the tree-sitter grammars the other
binaries need.

```bash
chiasmus-grammar [command] [options]
chiasmus-grammar list
chiasmus-grammar add <url|package|path> [options]
chiasmus-grammar remove LANGUAGE
chiasmus-grammar compile LANGUAGE
chiasmus-grammar batch LANGUAGE1,LANGUAGE2,...
```

## `chiasmus-discover` — declaration enumeration

Tree-sitter-backed declaration enumeration. Emits `{path}::{kind}::{name}` TSV
matching the parity inventory conventions; used to bootstrap generated manifests.

```bash
chiasmus-discover --language LANG --dir DIR [--parser auto|tree-sitter|regex] [--cache-dir DIR] [--surface all|tests] [--format tsv|json]
```

For Java, Crystal, Go, Rust and Ruby, `--cache-dir` shares a versioned per-file
graph-plus-discovery extraction with `chiasmus-facts --cache-dir`. Content edits
invalidate that result on the next run. Other languages retain their existing
discovery path while adapters are promoted.

The default `--surface all --format tsv` preserves the existing five-column
inventory output and IDs. `--surface tests` selects test rows and requires
successful test discovery for every scanned file. It exits with status 2 for
unsupported, partial or failed coverage, or when no files match. A supported
scan with no tests exits successfully. Ruby uses the static RSpec provider
described below; the report identifies that framework and its file scope.

`--format json` emits `schema_version: 1`, `surface`, `parser_mode`, `items`
and per-file `test_reports`. Reports include provider IDs/versions, status,
candidate occurrences/spans and diagnostics. JSON is emitted even when the
tests-only gate fails. Direct and cached discovery use the same coordinator;
provider versions, options and extractor configuration participate in cache
identity. Failed or partial provider results are retried on the next scan.

### Native Go declaration kinds

With `--language go --parser tree-sitter`, declaration IDs use the form
`relative/path.go::kind::name`. Paths are relative to `--dir` and use forward
slashes across platforms. The kind column carries the same label as the ID.

| Kind | Go declaration | Example ID |
|---|---|---|
| `function` | Top-level function | `src/server.go::function::Ready` |
| `class` | Named struct | `src/server.go::class::Server` |
| `interface` | Named interface | `src/server.go::interface::Listener` |
| `type` | Type alias or named type with another underlying type | `src/server.go::type::Port` |
| `method` | Receiver-qualified method | `src/server.go::method::Server.Start` |
| `const` | Constant in a standalone or grouped declaration | `src/server.go::const::DefaultPort` |
| `test` | Top-level function whose name starts with `Test` | `src/server_test.go::test::TestReady` |

Pointer receiver methods use the receiver type without the leading `*`. A
`Test`-prefixed function also has a `function` ID. Use the `test` kind to select
test rows and preserve the emitted kind labels when joining discovery IDs.
Standalone and grouped type declarations use the same kinds. A type alias has
kind `type` even when its target is a struct or interface.

Auxiliary rows use distinct kinds such as `package`, `field`, `definition.*`,
`reference.*`, `params`, and `return_type`. For example, the CLI can emit
`src/server.go::definition.function::Ready` alongside the `function` ID, and
`type Port int` also yields `src/server.go::definition.type::Port`. Filter by the
kind column to select the declaration rows above. Check `parser=tree-sitter`
in the notes column to confirm native extraction. Port completion is tracked
separately in the curated parity inventory.

### Native Ruby declaration kinds

With `--language ruby --parser tree-sitter`, filter the kind column for
`class`, `interface`, and `method` to select declaration rows.

| Kind | Ruby declaration | Example ID |
|---|---|---|
| `class` | Class | `lib/sample.rb::class::Widget` |
| `interface` | Module | `lib/sample.rb::interface::Namespace` |
| `method` | Instance or singleton method | `lib/sample.rb::method::Namespace.build` |

The auxiliary kind `definition.module` can also appear for a module. Parity
consumers that accept historical Ruby kinds such as `module` should also
accept `interface` and preserve the emitted IDs. Check for
`parser=tree-sitter` in the notes column. The CLI's regex parser emits no Ruby
declaration rows.

### Static Ruby RSpec discovery

```bash
chiasmus-discover --language ruby --dir upstream --parser tree-sitter --surface tests --format json
```

The default `chiasmus.rspec` provider inspects `*_spec.rb` files and recognizes
RSpec groups and example declarations from the Ruby AST. It does not load Ruby,
RSpec or project code. Files outside its explicit glob return no RSpec candidates
and carry `rspec_scope_excluded` provenance. Library callers can override the
glob through pipeline options using `rspec.test_glob`, including shared support
files when appropriate. The hosted cache receives the same logical path as
direct discovery so configured scopes remain consistent.

Examples use `path::test::name` IDs. Existing bare `it` declarations retain the
historical raw regex name projection, including its quote truncation; JSON
metadata preserves the full source description. Owner groups do not prefix IDs.
Reports retain separate occurrences and source spans when descriptions collide;
the legacy row projection diagnoses each suppressed duplicate and becomes partial.

Shared definitions/references, generated or conditional declarations, interpolated
descriptions and unnamed examples retain diagnostics and static provenance.
Static declarations are not expanded runtime examples. Such limitations produce
partial coverage and tests-only exit 2, even when useful candidates exist. Ruby
typed declaration export and automatic migration of regex inventories remain
separate work. See [M3 evidence](../plans/porting-module-m3.md).

### Native Rust declaration kinds

With `--language rust --parser tree-sitter`, the kind column carries these
labels.

| Kind | Rust declaration | Example ID |
|---|---|---|
| `class` | Struct or enum | `src/lib.rs::class::Demo` |
| `interface` | Trait | `src/lib.rs::interface::Action` |
| `function` | Non-test function outside an `impl` | `src/lib.rs::function::free_function` |
| `method` | Non-test function inside an `impl` | `src/lib.rs::method::Demo.method` |
| `const` | Constant whose name starts with an uppercase letter and contains only uppercase letters, digits, or underscores | `src/lib.rs::const::VALUE` |
| `test` | Function with a `#[test]` or namespaced test attribute | `src/lib.rs::test::tests::smoke` |

Test names include their enclosing module path when present. Use the `test`
kind to select test rows. Parity consumers that accept historical Rust kinds
such as `struct`, `enum`, `trait`, and `func` should also accept the native
kinds above and preserve the emitted IDs. Check for `parser=tree-sitter` in
the notes column to confirm native extraction.

## `chiasmus-facts` — fact extraction

Extracts language-neutral, layer-A Prolog facts from a source tree — the
structural/relationship layer all parity tools consume.

Emits: `defines/5`, `qualified_name/3`, `signature/3`, `calls/2`, `calls_in/3`,
`imports/3`, `exports/2`, `contains/2`, `entry_point/1`, `entry_point_file/2`,
plus derived rules (`reaches/2`, `path/3`, `dead/1`, …).

```bash
chiasmus-facts --language LANG --dir DIR [options]
  --entry-point NAME     entry point for reachability/dead-code (repeatable)
  --exclude GLOB         skip paths/segments matching GLOB (repeatable)
  --insights             also emit community/2, cohesion/2, hub/2, bridge/2
  --cache-dir DIR        enable persistent per-file extraction cache
  --repo-key KEY         override cache repo key
  --cache-max-bytes N    max bytes retained in the cache repo
  --declarations-out FILE  write typed per-file declarations as JSONL (Java, Crystal, Go)
  --profile              emit timing profile to stderr
```

Exit `0` on success, `1` when no files are found or extraction fails.
For Java, Crystal, and Go, `--declarations-out` writes one serialized
`Graph::FileExtraction::Result` per scanned file. Facts on stdout are unchanged;
the graph and typed declarations share one parse per file, including on a cold
run without a cache. With `--cache-dir`, warm runs reuse the unified extraction
and content edits invalidate it. Other languages reject this option until they
have a typed adapter.

## `chiasmus-parity` — parity report + reconciliation

Reads a curated inventory and reports per-row parity, or emits alternative
formats for reconciliation/diff. This is the workhorse for mapping a source tree
to a Crystal port.

```bash
chiasmus-parity --inventory FILE [options]
  --root DIR                 repo root for relative crystal dirs
  --crystal-dir DIR          Crystal source/spec directory (repeatable)
  --rules FILE               conversion rules TSV
  --map-rules FILE           cross-language normalization rules YAML (see parity-rule-data.md)
  --parser MODE              auto|tree-sitter|regex
  --source-facts FILE        source graph facts
  --crystal-facts FILE       Crystal graph facts
  --source-declarations FILE optional source typed declaration JSONL for bundle sidecar
  --target-declarations FILE optional target typed declaration JSONL for bundle sidecar
  --format FORMAT            tsv | completion-facts | maps | maps-prolog | surfaces | divergences
  --bundle-dir DIR           write maps.tsv, surfaces.tsv, maps.pl, port-concepts.jsonl, and optional divergences.tsv together
```

`--format` values:

- `tsv` — the classic per-row parity report (name/kind match + structural drift).
- `completion-facts` — Prolog facts for the completion gate (consumed by
  `chiasmus-complete`).
- `maps` — `maps_to` reconciliation: `matched` / `ambiguous` / `unmapped_source`,
  with owner-aware `basis`. The summary includes `evidence=no_source_definitions`
  when the source facts contain no definitions. This also appears in bundled `maps.tsv`.
- `maps-prolog` — self-contained Prolog program (`maps_to/2`, `surface_ok/1`,
  `incomplete/1`) queryable via `swipl` or the MCP `chiasmus_verify` tool.
- `surfaces` — typed surface diff (arity drift on matched method pairs).
- `divergences` — joins `maps` against the curated ledger, flagging
  `falsely_missing` / `falsely_ported`.

Use `--bundle-dir DIR` with both facts files (and optionally `--inventory`) to
load the graphs and reconcile once, then render all reconciliation formats.
The versioned `port-concepts.jsonl` sidecar has one record per source mapping.
It assigns a path-independent `port:v1` ID only to a unique one-to-one match
authorized by an explicit rename rule. Direct, ambiguous, unmapped, and
consolidated matches have a null ID. Legacy fact IDs remain as references.
Optional `--source-declarations` and `--target-declarations` inputs populate
the local `source_declaration_id` and `target_declaration_id` fields. Each
nonblank JSONL line is one serialized `Graph::FileExtraction::Result` with a
`declarations` array. The join uses exact `legacy_aliases` only, accepts only
the configured source/target language, and leaves stale or duplicate aliases
unjoined. With no typed input, those fields remain null. Produce the inputs
with `chiasmus-facts --declarations-out FILE` on each side of a Java, Crystal,
or Go port and pass the resulting files to `chiasmus-parity --bundle-dir`.
This reduces repeated work in the cross-language parity skill while leaving
the individual `--format` invocations available for older scripts. With
`chiasmus-facts --cache-dir DIR`, snapshots are named from the input contents
and extractor version, so an older facts file continues to reference its
original graph after a later run updates the same source tree.

## `chiasmus-plan` — port planner

Turns source facts into an ordered port plan over the existing graph analyses.

```bash
chiasmus-plan <rank|safe|slice|seed-parity|track|audit|refresh> --facts FILE [options]
  --inventory FILE       curated ledger to join
  --parity-report FILE   parity TSV for tracking
  --parity-plan FILE     plans/parity.md for status parsing
  --root DIR             repo root
  --top N                cap results
  --format tsv|json|markdown
  --previous-facts FILE  for `refresh` (current-vs-previous drift)
```

## `chiasmus-complete` — completion gate

Answers "is the port done?" against the **curated ledger plus source facts**. For
every inventory row reachable from the upstream entry points, it decides whether
the row is *complete*, and exits non-zero while reachable work remains — the
CI/signoff gate for a port.

A row is **complete** when all hold:

1. ledger status is `ported`;
2. it has a Crystal match (not `-`);
3. it is a structural match (or structural checks do not apply but it matched);
4. it is tested (a spec is referenced via `crystal_refs` or `test_refs`).

Rows that are reachable but not complete are `incomplete` (unless `skipped` /
`intentional_divergence`). Non-reachable rows are ignored.

```bash
chiasmus-complete --inventory FILE --source-facts FILE \
  [--crystal-facts FILE | --parity-report FILE] [options]
  --root DIR             repo root
  --crystal-dir DIR      Crystal source/spec directory (repeatable; default src,spec)
  --rules FILE           conversion rules TSV
  --parser MODE          auto|tree-sitter|regex
  --query MODE           status | complete | incomplete
  --format FORMAT        tsv | ids   (list output)
```

- `--query status` prints `status`, `complete_count`, `incomplete_count` and
  returns `0` for `complete`. It returns **exit code 2** for `incomplete` or
  `no_evidence`. The latter means there were zero reachable inventory rows eligible
  for the gate, for example when the source facts lacked definitions.
- `--query complete|incomplete` lists rows (`tsv`) or ids (`ids`); returns `0`.

Example:

```bash
chiasmus-complete --inventory plans/inventory/java_port_inventory.tsv \
  --source-facts /tmp/java.pl --crystal-facts /tmp/crystal.pl --query status
# status	incomplete
# complete_count	2171
# incomplete_count	10258
```

---

## How the parity toolchain fits together

```text
chiasmus-grammar          chiasmus-discover
      │                         │
      ▼                         ▼
  (grammars)  ──────────▶  declarations ──▶ plans/inventory/<lang>_port_inventory.tsv
                                                   ▲
chiasmus-facts ──▶ source.pl / crystal.pl ──▶ chiasmus-parity ──▶ parity.tsv / maps / surfaces / divergences
                                                   │
                                                   ▼
                                            chiasmus-complete  (gate)
                                            chiasmus-plan      (what next)
```

Rule data for reconciliation lives in the port repo (recommended
`plans/parity_rules.yml`); see [`parity-rule-data.md`](parity-rule-data.md) and
the `cross-language-crystal-parity` skill's `reconcile_parity.sh` driver.
