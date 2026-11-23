# Chiasmus Crystal Parity Plan

## Where we are

**Current focus:** parity maintenance at `0.3.4`. P85 reconciles the curated
TypeScript inventory with the vendor pin `e3e8aa5` (upstream `0.1.40`) and moves
the ledger onto symbol-level `crystal_refs`.

**Gates:** run `make lint` and `make test` before changing anything. On
2026-11-23, P85 passed `make lint` (168 files, 0 failures) and `make test`
(1,647 examples, 0 failures, 0 errors, 0 pending), plus the three parity gates:
inventory 867 items, source parity 867 API items, test parity 1,603 tests. The
inventory also passes with `PORT_CRYSTAL_SOURCE=src` and `PORT_REQUIRE_FILE=1`
(249 symbol refs validated against Crystal discovery).

**Next up** (take the first unchecked item):

1. [ ] Document and test the native Rust declaration-kind vocabulary emitted by
   `chiasmus-discover` so downstream parity consumers can filter kinds reliably
   (reproduction notes in `issues/chiasmus-1.md`).
2. [ ] Port upstream's lazy embedding-dimension discovery (`tryDimension` in
   `vendor/chiasmus/src/search/engine.ts`). The Crystal engine reads
   `model.ndims` up front, so any Ollama embedding model outside crig's known map
   (`all-minilm`, `nomic-embed-text`) resolves to 0 and fails the cache check.

**Gotchas:**

- `vendor/chiasmus` is a git submodule, so the git pointer is authoritative,
  not a locally modified checkout: check `git ls-tree HEAD vendor/chiasmus`.
- This checkout is on an exFAT-style volume that produces `._*` AppleDouble
  sidecars. `make format`, `make lint`, and `make test` strip them first;
  recovery commands live in `docs/resuming.md`.
- `AGENTS.md` points parity checks at the current installed skill scripts.
  On 2026-11-18 strict Go and TypeScript preflights and all three TypeScript
  checks reported `chiasmus-tree-sitter` using cached Chiasmus `v0.3.2`.
  The TypeScript gates reproduced the inventory drift listed above.
- `bin/chiasmus` is a local artifact, not a supported release binary: after a
  SWI-Prolog upgrade it fails to load (`libswipl.10.dylib` vs an installed
  `swi-prolog 11`). Run `make build` before using it for end-to-end checks.
- The skill library at `~/.config/chiasmus/skill_templates.json` is user state:
  a locally crafted template changes `chiasmus_skills` counts. Specs that count
  templates construct the server with an isolated `chiasmus_home` (P85).
- `plans/inventory/*.metadata.json` is machine-local (absolute discovery paths)
  and gitignored; only the TSVs are tracked.

## Current Inventory State (vendor/chiasmus @ `55d43881`)

These manifests were last reconciled at `55d43881` (upstream
v0.1.27–v0.1.28). The current submodule pointer is `e3e8aa5` (upstream
`0.1.40`) and has not been reconciled into them yet; see **Next up** above.

_(The completed P20 notes below describe the earlier 07bbf4a → 576ed38 update; they are retained as implementation history.)_

| Manifest | Tracked | Ported | Partial | Intentional divergence | Missing |
|---|---|---:|---:|---:|---:|
| `typescript_port_inventory.tsv` | 669 | 564 | 0 | 105 | 0 |
| `typescript_source_parity.tsv` | 669 | n/a | n/a | n/a | n/a |
| `typescript_test_parity.tsv` | 1190 | n/a | n/a | n/a | n/a |

Current workflow split:

- `typescript_port_inventory.tsv` is the curated source-focused ledger.
- `typescript_source_parity.tsv` is the exhaustive generated source manifest.
- `typescript_test_parity.tsv` is the exhaustive generated test manifest.
- `check_port_inventory.sh` proves curated source coverage only.
- `check_test_parity.sh` is the exhaustive test drift gate.

### Intentional Divergences (105 items)

| Subsystem | Items | Rationale |
|---|---|---|
| Crig (LLM adapters + embeddings) | ~58 | Replaces Anthropic, OpenAI-compatible, Azure OpenAI, Mock adapters |
| BM25 shard | ~7 | Replaces upstream BM25 tokenize/search/index |
| Manifest discovery | ~2 | Replaces Node.js dynamic module loading |
| tree_sitter shard | ~1 | Replaces upstream getNativeParser |
| Clojure WASM parser | ~3 | Deferred; source-form extractor used |
| Z3 solver config | ~1 | Constructor config instead of global timeout |
| Uncheckable Ansch/vendor defaults | ~14 | Provider defaults owned by Crig/configuration |

### Reconciled Inventory Scope

P28 established a source-only curated ledger and refreshed both generated manifests.
The current 1,190 upstream tests—including helpers, fixtures, and benchmark test declarations—
belong solely in `typescript_test_parity.tsv`; they are not source implementation rows.
All 669 source declarations are now mapped as ported or intentionally
divergent. The 20 Node `node-llama-cpp` local-embedding declarations are intentionally
divergent: Crystal validates the configuration and routes configured local models to
Ollama, but does not claim Node model lifecycle parity.

### Source-Only Work Scope (reconciled)

This is the implementation-facing scope for `src/` against `vendor/chiasmus/src/`.
The feature phases below capture the completed mappings and documented behavioral
substitutions.

| Upstream subsystem | Declarations | Planned phase | Expected disposition |
|---|---:|---|---|
| `graph/` | 35 | P29–P30 | Map extractor/parser/cache/analysis APIs and add behavior specs where the public contract differs. |
| `skills/` | 22 | P31 | Map lifecycle, persistence, learning, and search-index methods to the Crystal template store. |
| `search/` | 17 | P32 | Reconcile the existing VectorStore and embedding-cache APIs, including persistence/serialization behavior. |
| `llm/` | 11 | P35 | Record Crig substitutions as intentional divergences or add a compatibility seam; do not recreate provider clients. |
| `solvers/` | 11 | P34 | Specify lifecycle and correction semantics; document crolog/Z3 implementation substitutions. |
| `mcp-server.ts` | 10 | P36 | Map server construction and tool-handler dispatch to `mcp_server/`. |
| `formalize/engine.ts` | 9 | P33 | Characterize the formalization pipeline through the Crig boundary. |
| `config.ts`, `review.ts` | 2 | P36 | Map defaults and focus validation. |
| `llm/local-embeddings.ts`, local embedding config | 25 | P35 | Port local-model configuration and lifecycle, or document a supported alternative. |

## Feature-Sized Phases (P28-P66)

Each phase starts red: characterize the upstream behavior in a Crystal spec (or map
an existing equivalent spec) before changing implementation. On completion, update
only the affected curated inventory rows with Crystal references and run the relevant
parity check; generated manifests remain generated artifacts.

| Phase | Feature | Scope | Completion evidence |
|---|---|---|---|
| P28 ✓ | Inventory reconciliation baseline | Reconciled the curated ledger to the 605 upstream source declarations; refreshed generated source (605) and test (1,082) manifests; classified local-embedding configuration and the Node/Ollama substitution. | Completed: `check_port_inventory`, `check_source_parity`, and `check_test_parity` pass in strict tree-sitter mode. |
| P29 ✓ | Graph ingestion and resolution | `adapter-registry`, `extractor`, `parser`, `suffix-index`, `tsconfig-aliases`, and `type-env` (17 source IDs). | Completed: characterization specs cover loading, parse failure, alias resolution, and extraction; static/native Crystal replacements for Node module loading, WASM configuration, and public TypeEnv APIs are documented. |
| P30 ✓ | Graph persistence and analysis | `graph/cache` and `graph/analyses` (18 source IDs), including cache lifecycle, locking, snapshots, and analysis entry points. | Completed: cache/analysis APIs are mapped; SQLite WAL replacements for JSON manifest/proper-lockfile internals are documented; snapshot/cache specs pass. |
| P31 ✓ | Skills lifecycle | `skills/library`, `learner`, `craft`, `relationships`, and `starters` (22 source IDs). | Completed: upstream's 14-template starter corpus and all relationship edges are covered; persistence, promotion, and search-index specs pass. |
| P32 ✓ | Semantic-search storage | `embedding-cache`, `search/engine`, and `vector-store` (17 source IDs). | Completed: corpus signatures and vector dimensions now follow upstream; specs cover cache persistence, mutations, search, and serialization. |
| P33 ✓ | Formalization pipeline | `formalize/engine` (9 source IDs): instruction assembly, response cleanup, selection, fill/fix, lint loop, and solve. | Completed: bounded lint remediation now includes upstream-style auto-fix/error feedback and oscillation detection before solver correction; Crig supplies the equivalent async completion boundary. |
| P34 ✓ | Solver sessions and correction | `correction-loop`, `session`, `z3-solver`, and `prolog-solver` (11 source IDs). | Completed: lifecycle, disposal, correction, and error semantics are specified; crolog’s stable per-query wall-clock/answer limits replace the upstream Node per-query inference-budget override. |
| P35 ✓ | LLM-provider and local-embedding compatibility | Cloud/mock adapters (11 source IDs) plus local embeddings/configuration: env/config precedence and the supported Ollama alternative. | Completed: Crig replaces vendor adapter transport; Azure env/provider routing is covered. Node-only `node-llama-cpp` lifecycle semantics remain an explicit Ollama-backed intentional divergence, reconciled in P28. |
| P36 ✓ | MCP-server composition | `mcp-server`, configuration defaults, and review focus validation (12 source IDs). | Completed: tool registration/gating, review focus validation, and isolated server construction are characterized. Crig completion and Node-only local embeddings are documented divergences. Wire-payload compatibility is completed separately by P38. |
| P37 ✓ | Benchmark-suite parity | Upstream benchmark scenario solvers, runners, and result interfaces (20 rows). | Completed: all five deterministic Chiasmus-vs-traditional scenarios and typed results are covered by Crystal benchmark specs; Crystal Spec replaces TypeScript runSuite. |
| P38 ✓ | MCP collection-payload wire compatibility | `chiasmus_skills` query/list and `chiasmus_verify` Prolog batch now preserve the upstream top-level array contracts while retaining the Crystal `{status: ...}` extension on object-shaped responses. | Completed: transport specs cover query `{template, metadata, score}`, unqualified/filtered `{template, metadata}` listings, ordered batch `SolverResult[]`, stop-on-first-error, and absent object-only `structured_content`; focused tool/MCP specs, build, and strict parity checks pass. |
| P39 ✓ | MCP graph snapshot runtime capability | Graph extraction uses Crystal 1.21 runtime parallel execution contexts without legacy compiler flags; `CHIASMUS_GRAPH_PARALLEL=0` remains the explicit fiber-only opt-out. | Completed: ordinary release builds and install artifacts have no legacy flags; resolver and multi-file snapshot/cache-reuse regressions pass, along with scoped format/lint/build gates. |
| P40 ✓ | Durable MCP snapshot-status receipts | Persist an atomic per-snapshot lifecycle receipt (`queued → writing → ready\|failed`) and expose it through `chiasmus_snapshot_status`, so a client can recover after a timed-out or cancelled graph-save response without retrying blind. | Completed: cache lifecycle specs cover ready, failed, and deletion cleanup receipts; MCP transport polls a ready save without re-extraction; existing save→diff coverage remains green, along with focused gates and strict parity checks. |
| P41 ✓ | MCP solve-history wire compatibility | Serialize correction attempts as upstream-compatible ordered `{round, status, error?}` entries instead of leaking internal solver input/result records. | Completed: scripted error→success correction paths prove exact direct and MCP transport history shapes, omit `error` for non-errors, and retain the domain round; focused gates and strict parity checks pass. |
| P42 ✓ | MCP learn-outcome wire compatibility | Return upstream-shaped learned-template details and represent rejected extraction as a successful `{extracted:false, reason}` outcome. | Completed: tool specs cover upstream success fields, persisted visibility, and duplicate rejection without an error envelope; focused gates and strict parity checks pass. |
| P43 ✓ | MCP JSON-map wire compatibility | Emit `chiasmus_map format=json` projections at the top level instead of wrapping a JSON string in `content`. | Completed: file JSON transport coverage proves top-level map fields while markdown retains its content envelope; focused gates and strict parity checks pass. |
| P44 ✓ | MCP map-overview controls | Support upstream `include` glob filtering and non-negative `max_exports` limits for `chiasmus_map` overview projections. | Completed: domain specs prove filtered files/facts/summary consistency and negative-limit clamping; tool specs prove JSON argument forwarding and schema exposure. |
| P45 ✓ | MCP map request validation | Reject unknown map modes/formats and enforce mode-specific `path`/`name` requirements before file indexing. | Completed: tool specs cover exact upstream-compatible errors and schema enums, with invalid requests proving no file access is attempted. |
| P46 ✓ | MCP map cache option parity | Treat `cache` as upstream’s opt-in boolean while retaining Crystal’s explicit cache-directory string extension. | Completed: input/schema specs cover boolean deserialization and boolean schema; resolver specs prove only `true` enables the default persistent cache. |
| P47 ✓ | MCP map partial-read resilience | Skip unreadable and oversized map inputs with warnings, continue when any source is usable, and report warning-bearing failure when none are usable. | Completed: JSON/Markdown warnings, all-unreadable errors, and the 10 MiB guard are covered. |
| P48 ✓ | MCP graph cache-option parity | Treat graph extraction cache as upstream’s opt-in boolean while retaining Crystal’s explicit cache-options object extension. | Completed: input/schema specs cover boolean deserialization; omitted/false graph requests stay uncached; `true`, snapshots, and diffs retain the required persistent cache behavior. |
| P49 ✓ | MCP graph partial-read resilience | Skip unreadable and oversized graph inputs with warnings, continue when any source is usable, and report a warning-bearing no-files result when none are usable. | Completed: graph and MCP specs cover ordered partial-read warnings, all-unreadable and empty inputs, the 10 MiB pre-read guard, and warnings retained by the save/diff guard. |
| P50 ✓ | MCP graph request-shape validation | Validate raw graph arguments before deserialization or file work, preserving vendor errors for missing/wrong fields and non-string file entries. | Completed: direct and transport specs cover the exact required-fields and `files`-element errors, including an invalid entry that proves path normalization is not reached. |
| P51 ✓ | MCP graph native-result projection | Emit graph analysis results as their vendor-compatible object, array, or text payloads rather than Crystal’s internal tagged JSON string. | Completed: transport coverage proves summary objects, callers arrays, and raw Prolog facts; internal `AnalysisResult` round-trip serialization remains separate. |
| P52 ✓ | MCP review request-shape validation | Validate raw review `files` before deserialization or plan construction, preserving vendor errors for missing, empty, malformed, and mixed-type inputs. | Completed: direct and transport specs cover exact non-empty-array and string-element error contracts while retaining successful review behavior. |
| P53 ✓ | MCP review focus-schema parity | Advertise the upstream finite review-focus set in the MCP input schema. | Completed: schema spec locks the exact `all`, `security`, `architecture`, `correctness`, `quick` enum. |
| P54 ✓ | MCP search request-shape validation | Validate raw search query/files before embedding configuration. | Completed: exact vendor errors cover empty/whitespace query and missing or mixed files. |
| P55 ✓ | MCP search partial-read resilience | Completed 2026-09-08: search retains readable-file warnings structurally, returns a typed no-readable-files outcome when every path is skipped, and preserves successful empty-corpus searches without requiring an embedding provider. | Direct and transport specs prove the shared `{status, error, warnings}` payload and successful empty hits; targeted search/MCP and strict parity gates pass. |
| P56 ✓ | Snapshot write throughput and coalescing | Completed 2026-09-08: graph snapshots retain bounded per-target coalescing and ready/failed receipts, but `chiasmus_graph` now queues persistence rather than awaiting JSON encoding/write work on the MCP response path. Clients observe completion through `chiasmus_snapshot_status`. | Red-to-green transport regression holds the snapshot writer at its hook while the graph response completes; cache, diff, receipt, coalescing, and MCP graph gates pass. |
| P57 ✓ | Snapshot continuation and client recovery | Completed 2026-09-08: a named save has a durable queued/writing/ready/failed receipt keyed by cache, repository, and snapshot name. A disconnected caller can reconnect, poll the stable receipt, and diff once ready without restarting extraction; duplicate saves retain target-level coalescing. | Transport regression holds the writer through a simulated disconnect, then proves pending status, ready polling, and a later diff. Cache lifecycle and graph transport gates pass. |
| P58 ✓ | Shards MCP runtime freshness | Make the normal release artifact use `shards build chiasmus --release`, invalidate Make builds when Homebrew's tree-sitter runtime changes, and reject stale macOS links before installation. | Completed: a stale 0.26 dylib link failed `verify-runtime`; a Shards release build links the installed 0.27 runtime and passes MCP healthcheck/startup specs. |
| P59 ✓ | Graph analysis parity regression corpus | Completed 2026-09-08: reconciled the vendor graph corpus across summary/callers/callees/reachability/dead-code/cycles/path/impact/facts, insight analyses, diff/snapshot, and map projections. Crystal’s direct and MCP transport suites lock payload shape, ordering, warnings, cache behavior, and snapshot lifecycle. | Reviewed vendor `tests/graph/*.test.ts` against the focused Crystal graph, cache, map, facts, diff, Mermaid, and MCP specs; intentional shard/runtime substitutions remain ledgered and strict source/test drift checks pass. |
| P60 ✓ | Skills and search result-contract audit | Completed 2026-09-08: audited `learning`, `skill-library`, `craft`, `search/engine`, and `mcp-search` contracts. Crystal already covers template listing/querying, metadata persistence and ordering, learning/promotion, semantic-search ranking, no-provider handling, and MCP payload validation. | Focused skills/search/MCP specs and parity manifests pass. The only intentional behavior difference is syntax-aware snippet extraction in `src/chiasmus/search/engine.cr`, which improves on the vendor’s fixed six-line window while retaining hit shape and ranking. |
| P61 ✓ | Solver and formalization recovery semantics | Completed 2026-09-08: reconciled vendor Z3 disposal with Crystal's shared runtime. A disposed facade now rejects new requests idempotently while other sessions continue using the serialized process; solver sessions, bounded correction histories, malformed-output/lint recovery, and formalization feedback remain covered through the crolog/Crig seams. | Red-to-green Z3 facade disposal and cross-session liveness specs, plus focused Z3/session/correction/formalization/validation gates, pass. The inventory records crolog's actor-owned Prolog runtime and Crig completion substitutions. |
| P62 ✓ | LLM and MCP facade conformance sweep | Completed 2026-09-08: audited Crig provider/configuration routing and MCP tool gating, schemas, healthcheck, stdio startup, shutdown, and error envelopes. Signal and transport closure now share an exactly-once cleanup coordinator, preventing double wait-group completion or duplicate store closure. | Red-to-green concurrent shutdown coordination, in-memory transport, stdio-healthcheck, tool-gating, factory/config, and MCP integration gates pass. Vendor-specific adapter objects remain explicit Crig substitutions in the inventory. |
| P63 ✓ | Scheme, Racket, and Common Lisp graph support | Completed 2026-09-08: extension detection; managed grammar lifecycle; S-expression extraction for Scheme, Racket, and Common Lisp; package-aware cross-file calls; namespace lookup; and v4 cache invalidation. The Crystal source-reader fallback intentionally treats reader-dispatch syntax as opaque; ordinary list forms, strings, comments, quotes, and quasiquotes are covered by the regression corpus. | Red-to-green specs cover definitions, imports/exports, lexical scopes, records, package resolution, cache invalidation, map lookup, and MCP graph output. Source/test parity manifests refresh cleanly. |
| P64 ✓ | Prolog batch-session integrity | Completed 2026-09-08: `chiasmus_verify` batch queries now consult one program once, run in order on the crolog-owned isolated worker, retain dynamic state, stop on error, and clean up once. Generated graph and Mermaid reachability rules use `chiasmus_member/2`, avoiding collisions with user `member/2`. | Red-to-green direct solver and MCP specs prove state retention, empty-batch error handling, stop-on-error behavior, and collision-safe reachability. The `PrologBatchInput`, solver, and session API rows are ledgered; source/test parity and solver/graph/MCP gates pass. |
| P65 ✓ | Typed Go declaration surface | Completed 2026-10-14: the shared one-parse extraction preserves Go package, receiver ownership, grouped constants, named types, variables, struct fields, functions, methods, typed parameters/results, and local declaration/occurrence IDs without changing legacy graph or discovery. This is a Chiasmus extraction extension, not a missing TypeScript upstream API; no source-inventory rows change. | Red-to-green unified extraction specs cover grouped const/type declarations, receiver methods, source movement, variables/fields/functions, aliases, and multi-name values. Format, lint, and full Crystal specs pass. Strict inventory/source/test checks pass against the pinned `55d43881` upstream tree (669 source items, 1,190 tests); the separately modified `vendor/chiasmus` checkout has newer declarations and requires its own intentional inventory refresh. |
| P66 ✓ | Typed Crystal declaration surface | Completed 2026-10-14: the shared one-parse extraction now preserves Crystal module/class/struct/enum/alias kinds, constants and enum members, instance/class fields, method ownership, visibility, parameter/result types, and local declaration/occurrence IDs. Initializer-assigned fields are deduplicated against explicit type declarations; macro-generated constants carry explicit inferred provenance. This is a local extraction extension, so TypeScript source-inventory rows do not change. | Red-to-green unified extraction specs cover nested namespace/type identity, private typed methods, movement-stable declaration IDs, class methods, enum members, initializer fields, and macro-generated constants. Format, lint, no-codegen build, and full Crystal specs pass; pinned-upstream strict drift checks remain green. |
| P67 ✓ | Reviewed PortConceptId bundle sidecar | Completed 2026-10-14: the existing one-load parity bundle now emits versioned `port-concepts.jsonl` alongside unchanged TSV/Prolog views. A path-independent `port:v1` ID is issued only for an explicit rename-rule match that is unique on both sides; direct, ambiguous, unmapped, consolidated, and duplicate declarations retain null IDs. Legacy fact IDs remain references, while typed declaration ID fields are explicitly null pending a typed-input join. No curated inventory rows change. | Red-to-green parity specs cover checkout movement, ambiguity, unmapped and direct matches, and duplicate declarations. Format, lint, no-codegen build, and 1,583 full Crystal specs pass; pinned-upstream strict inventory/source/test checks pass at 669/669/1,190. |
| P68 ✓ | Typed declaration ID parity join | Completed 2026-10-15: optional source/target `FileExtraction::Result` JSONL inputs join local `decl:v1` IDs to bundle mappings through exact legacy aliases. The inputs are parsed and indexed once per bundle; stale, duplicate, and wrong-language aliases remain unjoined. The reviewed `port:v1` decision and compatibility reports do not change. This is a local parity extension; curated upstream inventory rows remain unchanged. | Red-to-green specs cover exact alias joins, stale and duplicate aliases, wrong-language rejection, and path-movement stability. Format, lint, no-codegen build, and 1,587 full Crystal specs pass; pinned-upstream strict inventory/source/test checks pass at 669/669/1,190. |
| P69 ✓ | One-pass typed export from facts CLI | Completed 2026-10-15: Java, Crystal, and Go `chiasmus-facts --declarations-out` writes one typed `FileExtraction::Result` JSONL record per scanned file while retaining byte-identical facts stdout. An optional collector in the existing bounded extractor obtains graph and typed projections from the same parse and reuses the unified content-addressed cache; unsupported languages fail explicitly. This local extraction extension does not alter the TypeScript inventory ledger. | Red-to-green specs cover one parse per file, cold/warm/edited cache behavior, typed IDs and legacy aliases, unchanged facts output, unsupported-language and source-overwrite rejection, and an end-to-end Java-to-Crystal parity bundle. Format, lint, no-codegen build, and 1,594 Crystal specs pass; pinned-upstream strict inventory/source/test checks pass at 669/669/1,190. |
| P70 ✓ | Detailed Rust typed extraction | Completed 2026-10-15: Rust joins the shared one-parse graph/discovery/typed path and cached facts sidecar. Tree-sitter declarations preserve modules, structs, enums, traits, unions, aliases, constants, variables, fields, variants, and callable ownership, visibility, parameters, return types, local IDs, and legacy aliases. This is a local extraction extension; TypeScript inventory rows do not change. | Red-to-green specs cover typed members/signatures, identity across line movement, cache relocation across checkout roots, and `chiasmus-facts --declarations-out rust`. Format, lint, no-codegen build, and 1,599 full Crystal specs pass; pinned-upstream strict inventory/source/test checks pass at 669/669/1,190. |
| P71 ✓ | Inline Rust test discovery | Completed 2026-10-15: tree-sitter discovery classifies annotated functions inside ordinary Rust source files, including async `#[tokio::test]`, as test-scoped items with module-qualified IDs. The parity skill adds a test-manifest-only compatibility supplement for older bundled discovery binaries; source manifests are unchanged. | Red-to-green extractor spec covers inline, async, and non-test functions. Against the current bundled binary and Arrow's four-crate scope, the skill generated 1,378 test rows and its drift checker accepted all 1,378. |
| P72 ✓ | Vendor-informed Rust declaration details | Completed 2026-10-15: compared the Rust walkers in `vendor/maki`, `vendor/coderlm`, upstream Chiasmus, and Syntastica. Typed extraction now retains macro definitions, positional tuple fields, named/positional enum payload fields, constructor-like payload parameters, and distinct trait-implementation method ownership, while normalizing generic inherent impl owners. Rust's unified cache fingerprint advances without invalidating other languages. | Red-to-green specs cover tuple structs, enum payloads, macros, generic impls, and trait-vs-inherent method identity. Format, lint, no-codegen build, and 1,603 full Crystal specs pass. |
| P73 ✓ | Typed sidecars in the parity skill wrapper | Completed 2026-10-15: the canonical `reconcile_parity.sh` writes source and Crystal typed JSONL sidecars during its existing two facts extractions, then passes them into the one-load parity bundle. It enables this path only when both selected binaries advertise the required options and the source language supports typed export; mixed-version or unsupported-language runs retain legacy reports. No curated TypeScript inventory rows change. | Red-to-green skill-local tests cover compatible binaries, both mixed-version directions, unsupported TypeScript, exactly one facts invocation per side, and parity argument forwarding (4 runs, 30 assertions). Shell syntax, Ruby syntax, format, lint, no-codegen build, and 1,603 full Crystal specs pass. Pinned-upstream strict inventory/source/test checks pass at 669/669/1,190. |
| P74 ✓ | Verified platform release archives | Completed 2026-10-15: platform archives now contain a versioned manifest with platform/build/source identity, declared schema/capability metadata, and hashes for every CLI and grammar. Release CI copies grammars from their actual build tree, verifies the unpacked archive, runs Java→Crystal and Go→Crystal discovery/facts/typed-bundle smoke tests, and publishes archive SHA256 sums only after all platform jobs pass. No curated TypeScript inventory rows change. | Seven manifest tests went red before implementation and green after it. A locally packed/unpacked macOS archive passed manifest verification and both language smoke runs. Workflow YAML parses; format, lint, no-codegen build, and 1,603 Crystal specs pass. Pinned-upstream strict inventory/source/test checks pass at 669/669/1,190. Linux/Windows release jobs remain to be observed on the next CI release. |
| P75 ✓ | Latest-compatible whole-toolchain resolution | The parity skill now resolves one platform-matched stable release, verifies the asset SHA-256 and P74 file manifest/capabilities, atomically caches complete archives, and feeds discovery, reconciliation, and completion from that one build. Whole-toolchain local/offline overrides are verified; single-binary overrides and stale bundled/repo fallbacks are rejected. No curated TypeScript inventory rows change. | Eleven resolver/integration tests and four reconciliation tests went red where entry points still used independent binaries, then green. A locally packed/unpacked macOS archive passed resolver validation and strict Java discovery preflight. Skill validation, shell/Ruby syntax, repository format/lint/1,603 specs, and pinned-upstream strict inventory/source/test checks (669/669/1,190) pass. Automatic online selection still requires a compatible published release; Linux/Windows release CI remains to be observed. |
| P76 ✓ | Release-candidate artifact validation | Build and smoke-test complete Linux/macOS/Windows parity toolchains, publish only after all platform jobs pass, and verify the parity skill selects the published release. Preserve unrelated dirty vendor pointers. | Completed 2026-10-17: all three Windows shard PRs merged and Chiasmus pinned their merge commits. Exact `v0.3.1` commit `b5e814b` passed all five CI jobs (`39014475895`), all three build-only archive jobs (`39014481200`), and the tag-triggered build/publish workflow (`39021951662`). Published Linux/macOS/Windows assets pass `SHA256SUMS`; the published macOS manifest verifies source commit and required capabilities. The parity skill resolves `v0.3.1` online and passes strict TypeScript tree-sitter preflight. |
| P77 ✓ | Release-build Rust discovery liveness | Completed 2026-10-17: keep the parser reachable past its native Rust tree-sitter parse, with a generated 10,000-function regression in specs and release smoke. No TypeScript inventory rows change. | The fixed optimized CLI passes ten synthetic runs and discovers 2,657 rows from pinned `regex-automata`. Format, lint, no-codegen build, release contracts, and the full verbose suite (1,611 examples, 1 pending) pass. Commit `a33cc53` passed five CI jobs (`39057914775`), three build-only platform jobs (`39057932638`), and the published `v0.3.2` build/publish run (`39060748216`). All three published assets pass `SHA256SUMS`; the macOS manifest verifies the source commit. After the parity skill's macOS AppleDouble cache fix, online resolution selects `v0.3.2`, and `regex-automata` `make parity` passes 1,936 inventory items, 1,936 APIs, and 220 tests. |
| P78 ✓ | Content-addressed parity bundle reuse | Completed 2026-10-17: `chiasmus-parity --bundle-dir --cache-dir` stores complete reports in the existing SQLite WAL cache. Both facts inputs, optional typed sidecars, rules, inventory, and renderer version determine the key; a warm hit replays reports without reconciliation. Changed inputs invalidate the entry, an input-fingerprint change during rendering prevents cache population, uncached runs retain streaming, and bundles over 8 MiB are not cached. The skill passes `--cache-dir` only when the selected binary supports it. No TypeScript inventory rows change. | Red-to-green cache-key, warm-replay, edited-input, and stale-divergence specs pass. Full Crystal suite: 1,613 examples, 0 failures; format, lint (168 files, 0 failures), CLI/server no-codegen builds, five wrapper tests, shell/Ruby syntax, skill validation, and pinned-upstream strict inventory/source/test checks (669/669/1,190) pass. Commit `37bb0a2` passed all five CI jobs (`39092780861`) and all three build-only packaged smoke jobs (`39092959719`); publish was skipped. The downloaded macOS manifest verifies the commit, and two real skill reconciliations against that archive populate then reuse the SQLite bundle entry. Published `v0.3.2` remains compatible but lacks the new flag until a subsequent release. |
| P79 ✓ | Vendor 0.1.40 pin and craft example-error refusal | Completed 2026-11-05: bumped `vendor/chiasmus` `1ba3cba` → `e3e8aa5` (upstream 0.1.37 → 0.1.40; only 5 files differ by tree because the pin sits on a rewritten `recovered-pin` branch) and ported upstream `a229309`: `chiasmus_craft` now refuses to store a template when the solver reports an error for its `test=true` example, returning `created: false`, the solver message in `errors`, and leaving the name free. `sat`, `unsat`, `unknown`, and a Prolog query without answers still store. No curated source rows change; `src/skills/craft.ts` was already fully ledgered. | Red-to-green specs cover z3 `Sort mismatch`, Prolog `existence_error`, unsat and no-answer storage, and reusing a refused name. Format, lint, focused craft/skills/MCP specs, and the full Crystal suite pass. Pre-existing inventory drift (213 source items / 426 test items against the `55d43881` reconciliation) remains the inventory next-up item; delta analysis is in `plans/vendor_chiasmus_e3e8aa5.md`. |
| P80 ✓ | Retire `chiasmus_learn` | Completed 2026-11-05: ports upstream `803be29` and `8fcc45f`. The tool, its handler, `Skills::Learner`, promotion state (`promote`, `SkillMetadata#promoted`, `candidates`) and the `LearnInput`/`LearnResponse` payloads are removed. `SkillLibrary#add_learned` becomes `#add_template` with a deprecated alias. `chiasmus_learn` is never listed, and a call by name returns `chiasmus_learn was retired; use chiasmus_craft` without storing anything. Promoted state already persisted in older metadata files is ignored on load. | Red-to-green integration coverage proves the tool is absent even with an LLM configured and that a call by name returns the notice and stores nothing; gating, tool-metadata, schema, and library specs are updated. Format, lint, the focused suites, and the full Crystal suite pass. The 10 learner rows are removed from the curated ledger and the `addTemplate`/`promote` rows curated. |
| P81 ✓ | Native Go discovery CLI contract | Completed 2026-11-18. The CLI reference documents the six native declaration kinds, path-relative IDs, dual function/test rows, and distinct auxiliary kinds. This is a local Chiasmus CLI contract. No TypeScript inventory rows change. | The strict Go CLI spec verifies exact declaration IDs, auxiliary rows, and cache equivalence. A freshly built release executable verifies the same fixture. Lint and all 1,637 Crystal specs pass. |
| P82 ✓ | Native Go named type and alias discovery | Completed 2026-11-18. The Go CLI emits `type` IDs for aliases and named types other than direct struct and interface declarations. The existing `class`, `interface`, and auxiliary `definition.type` IDs are preserved. Extraction cache schema 6 invalidates earlier results. This is a local extension with no TypeScript inventory changes. | Red-to-green CLI coverage checks exact IDs for standalone, grouped, generic, qualified, and pointer declarations, aliases to structs and interfaces, and cold and warm cache output. The Go golden adds the new `type` row. Lint, 1,637 Crystal specs, and 35 Python release tests pass. The verified host archive passes Java, Go, and Rust release smoke tests. |
| P83 ✓ | Portable relative discovery paths | Resolve scan paths with native path semantics and write forward slashes in CLI IDs. Rebase cached IDs while retaining their original kind and name suffixes. This is a local CLI fix with no TypeScript inventory or extraction cache schema changes. | The `v0.3.3` Linux package passed release smoke. Windows discovered the Go type by name but failed the exact relative-ID assertion. The trailing-root-separator regression goes red then green on macOS and verifies uncached and reopened-cache output. The optimized host bundle passes Java, Go, and Rust release smoke, and 35 Python release tests pass. Lint and all 1,637 Crystal specs pass. |
| P85 ✓ | Vendor-pin reconciliation and symbol refs | Reconcile the curated TypeScript inventory to vendor `e3e8aa5` (upstream `0.1.40`): drop the stale `handleLearn` row and three declarations upstream deleted (`GRAPH_ANALYSES`, `handleGraph`, `handleMap`), add the 213 declarations upstream gained as `missing`, and declare the curated kind scope with `# kinds=class,const,function,interface,method,test,type`. Regenerate both generated manifests. Migrate 249 `crystal_refs` to `path::kind::qualified_name`; the migrator now indexes the port with `chiasmus-discover` (not `chiasmus-facts`) so refs are exactly the ids the gate validates. | Gates: `make lint` 168 files/0 failures, `make test` 1,647 examples/0 failures. Inventory 867 items, source parity 867, test parity 1,603. Strict inventory (`PORT_CRYSTAL_SOURCE=src`, `PORT_REQUIRE_FILE=1`) validates all 249 symbol refs. Two spec fixes came out of it: skill-library isolation (a crafted template changed starter counts) and the completion fixture cache now keys on the ledger. |
| P84 ✓ | Bounded, resumable semantic search | `chiasmus_search` chunks embedding requests (96 symbols / 96 KB per request, capped by the provider's `max_documents`) instead of sending the whole corpus at once, and bounds both each request and the whole search with deadlines (`CHIASMUS_EMBED_TIMEOUT_MS`, `CHIASMUS_SEARCH_TIMEOUT_MS`, `CHIASMUS_SEARCH_BATCH_DOCUMENTS`). Completed batches persist mid-run, and the query vector is embedded before the corpus so a spent corpus budget still returns ranked partial hits with a `partial results: embedded N of M symbols` warning. The Ollama capability probe keeps a 1 s connect budget but a 5 s read budget, `embedding_configuration_error` distinguishes unreachable from missing-model, and an implicit reroute to a hosted provider is announced once on stderr. Upstream sends one unbounded request and has no deadline; this is a local hardening extension with no TypeScript inventory rows changed. | Red-to-green specs cover batch counts, provider document caps, character budgets, per-request timeout, partial-result warnings, resumable cache, env limits, probe messaging, and an end-to-end stalled-provider call. Gates: `make lint` 168 files / 0 failures, `make test` 1,647 examples / 0 failures. Live: local Ollama `0.34.1` + `nomic-embed-text` over `../crig/src/crig/providers` (271 files, 3,681 symbols) returned 5 hits in 265 s cold and 3.5 s warm; a 25 s budget returned useful partial hits across three resumable runs (3,681 → 3,393 → 3,104 symbols remaining). |

P76 follow-up: Windows grammar setup used a POSIX `which` shell probe that rejected the available compiler in CI. A platform-aware executable lookup and two explicit-PATH regressions now pass locally; Windows-target no-codegen compilation of the setup script, format, lint, and 1,606 verbose fail-fast specs also pass. Remote Windows grammar compilation and archive smoke remain unverified until a run includes this fix.

Remote run `38944971850` confirmed grammar submodule initialization succeeds on Windows but exposed a second Windows-only contract-test subprocess failure before the release build. The contract now reads NUL-delimited pinned gitlink metadata directly and checks the selector filters without launching Bash from Python; seven contract tests pass locally. CI run `38944961002` passed Linux/macOS test jobs but its Windows CLI build found a missing `sqlite3.lib`, so native Windows link/runtime dependencies remain a release blocker.

The Windows release target is the five-binary parity toolchain, not the MCP server: the latter also needs SWI-Prolog/Z3 native embedding and a Prolog runtime tree, which are not bundled. The Windows workflows now install an MSVC-compatible SQLite import library, make its DLL available during builds, and include that DLL in the archive; the manifest rejects a Windows archive missing it. Remote Windows compile and unpacked smoke are still required before P76 can close.

Windows CI run `38945692456` confirmed the compiler-probe fix generates a JavaScript grammar DLL, then found that Crystal cannot launch Windows's npm command script directly while preparing TypeScript. Grammar setup now invokes npm/npx through the Windows command processor (including the npx generate/build fallback) and leaves native `tree-sitter` direct. Focused command-routing regressions and Windows-target no-codegen pass locally; the next Windows runtime run must still prove all grammar DLLs and the parity smoke.

Commit `0516772` passes all five jobs in CI run `38999026113`, including the Windows CLI build. Build-only run `38999031690` passed Linux/macOS archive smoke and built/verified a Windows archive, but the Windows unpacked smoke stopped after its first language case because Python's cp1252 console could not print a Unicode arrow in the success message. The smoke status line is now ASCII with a regression test; both Java and Go cases still need a fully green Windows artifact job before tagging.

Final candidate commit `b57b729` passes all five CI jobs in run `39003928881` and all three build-only artifact jobs in run `39003931055`; publishing was skipped. The Windows job verified its unpacked manifest and passed both Java→Crystal and Go→Crystal smoke cases before upload. All three downloaded archives independently verify against their manifests and source commit, and the downloaded macOS archive repeats both smoke cases locally. Archive SHA-256 values: Linux `eccbdfea27be917b5dd9f22edba170632761e84b5dbab9e08cb1709247be998f`, Windows `879b9d0ec693e067f190a2bee3c3b8088f34343631c12cecd3cc33a4e2fd338b`, macOS `f561e4cf1ae53c3b411222b7602b074ba297ad06e0f27a1d024d9017377c1666`. Do not tag `v0.3.0` yet: the Windows shard fixes are under review in `dsisnero/dir-walk#1`, `dsisnero/crystal-tree-sitter#2`, and `dsisnero/tree-sitter-manager#1`. Merge the first two, repin the manager to their merged commits/releases, merge it, then replace Chiasmus's temporary branch pins and rerun CI/artifact verification on that final dependency set before a release tag.

The three Windows shard PRs are now merged. Chiasmus pins the resulting `main` commits directly: dir-walk `2cc9758`, crystal-tree-sitter `967a40a`, and tree-sitter-manager `aeb8817`; the manager's merged manifest also pins the first two merged commits. The lockfile changed only those three entries. Local `make format`, `make lint`, no-codegen build, both release-script test suites (17 tests), and the full verbose fail-fast Crystal suite (1,610 examples) pass on this final dependency set. P76 remains open until this exact Chiasmus commit passes fresh remote CI and three-platform build-only archive verification, then a tagged release publishes the compatible manifests and downstream online parity resolution succeeds.

Commit `707efd8` passes all three Linux/macOS/Windows build-only archive jobs in run `39012334615`, including unpacked manifest verification and Java→Crystal/Go→Crystal smoke; publish was skipped. Linux/macOS CI tests and Linux/Windows CLI builds have passed in run `39012328636`; its macOS CLI build remains in progress. The intended `v0.3.0` tag already points to a June commit, so it will not be moved. With user approval, the release candidate is now versioned `0.3.1`; it needs fresh CI, three-platform artifact verification, and a published `v0.3.1` tag before P76 can close.

Run `39012328636` subsequently passed all five CI jobs. During the `0.3.1` local gate, the Z3 timeout/recovery spec failed twice in the full suite but passed alone: its 250 ms budget applied to both the deliberate hang and the replacement process. The spec now allows a 2-second bound for the whole operation while retaining both timeout and recovery assertions. Focused Z3 specs (14 examples), the full verbose fail-fast suite (1,610 examples), format, lint, no-codegen build, and both release-script test suites pass. A fresh `0.3.1` commit must still clear remote CI and three-platform archive verification before tagging.

Release signoff: `b5e814b` passed CI run `39014475895` and build-only archive run `39014481200`; the tag-triggered run `39021951662` rebuilt, smoke-tested, and published stable `v0.3.1` with Linux/macOS/Windows archives plus `SHA256SUMS`. All three published archive hashes match the published checksums. The published macOS manifest verifies commit `b5e814b` and the discovery, typed-declaration, and parity-bundle capabilities. A clean parity-skill online resolution selected `darwin-aarch64/v0.3.1`, and strict TypeScript tree-sitter install preflight passed. One independent macOS smoke attempt on the build-only artifact exited with Crystal's `Thread#execution_context cannot be nil` runtime error; five immediate full reruns passed, as did CI's packaged smoke. Track that intermittent runtime observation separately if it recurs; it did not reproduce in final validation.

Dependency order: P28 first; then P29 → P30, P31 and P32 independently, P33, P34 and P35 independently, P36, P37, P38, P39, P40, P41, P42, and the subsequent MCP compatibility phases P43–P55. P56 → P57 protect snapshot runtime behavior; P59 verifies graph parity after that work. P63 established the S-expression extraction layer before P59 absorbs its regression corpus. P64 established Prolog batch/session health before P61 re-audits solver recovery semantics. P60, P61, and P62 then proceed in the requested subsystem order: skills/search, solvers/formalization, then LLM adapters/MCP facade. Test-helper rows are closed with their owning feature phase rather than treated as standalone product work.

### Vendor refresh `d1f1291e` → `55d43881` (2026-09-07)

| Feature-sized impact | Upstream change | Planned phase |
|---|---|---|
| S-expression graph extraction | Adds vendored Scheme and Common Lisp WASM grammars, Scheme/Racket/Common Lisp file extensions, a shared WASM-language cache, and the new `extract-sexp.ts` walkers. | P63 ✓ |
| Package-aware graph views | Adds Common Lisp package namespace metadata, cross-file call promotion, unqualified `:` symbol matching, and corresponding map/native-analysis behavior. | P63 ✓ |
| Graph cache and documentation | Bumps the vendor cache schema to v4 for `FileNode.namespace`, and advertises the three new languages plus `;;;` file documentation. | P63 ✓ |
| Prolog batch integrity | Replaces per-query `chiasmus_verify` consultation with one batch session; removes the collision-prone blanket `library(lists)` import; adds batch types/API and runtime-corruption regression coverage. | P64 ✓ |
| Prolog fact hygiene | Renames generated Mermaid reachability helper use to `chiasmus_member/2` so user predicates cannot collide. | P64 ✓ |

P38 deliberately excluded solve-history serialization and learn extraction/rejection payloads; those subsequent wire contracts are completed in P41 and P42. Map raw JSON is completed in P43 and graph native-result projection in P51.

## Inventory Safety And Vendor Updates

The inventory workflow is safe for user/agent updates as long as we keep the curated/generated split:

- Curated ledger: `plans/inventory/typescript_port_inventory.tsv`
- Generated/drift snapshots: `plans/inventory/typescript_source_parity.tsv`, `plans/inventory/typescript_test_parity.tsv`
- Do not regenerate the curated ledger over existing work.
- Use `ruby scripts/sync_port_inventory.rb --manifest plans/inventory/typescript_port_inventory.tsv --source vendor/chiasmus --language typescript --parser tree-sitter` to append newly discovered source rows without clobbering statuses or refs.
- Use check scripts to detect new/stale IDs after vendor pulls.

Current drift checks catch:

- New upstream API/test IDs that are not in inventory.
- Removed/renamed upstream IDs that are stale in inventory.
- Invalid statuses.
- `ported`/`partial` rows missing Crystal references.

## Completed Features (P0-P7)

All prior porting work is complete. See implementation history below for details on each phase:

| Phase | Feature | Status |
|---|---|---|
| P0 | Vendor Refresh And Change Impact Tracking | Implemented |
| P1 | Dynamic Adapter Discovery | Implemented |
| P2 | Clojure Tree-Sitter Runtime Support | Implemented (parser divergence) |
| P3 | Tree-Sitter Discovery And Inventory Quality | Implemented |
| P3.1 | Multi-Language Core Abstractions | Implemented |
| P3.2 | Remaining Languages + CLI Integration | Implemented |
| P4 | Prolog Fact Inventory And Conversion Rules | Implemented |
| P5 | MCP Transport-Level Harness | Implemented |
| P6 | Release Hardening | Implemented |
| P7 | Codeium-Parse Predicate Support | Implemented (P7.1-P7.7) |
| **P8** | **VectorStore** | **Implemented** |
| **P9** | **Multi-Language Code Index** | **Implemented** |
| **P10** | **Vendor Refresh & Rust Graph Parity (07bbf4a)** | **Implemented** |
| **P11** | **Search Engine Lazy Dimension Discovery** | **Implemented** |
| **P12** | **MCP Tool Gating + Inventory Housekeeping** | **Implemented** |
| **P13** | **C# Graph Walker** | **Implemented** |
| **P14** | **JSON::Serializable Refactor + Dead Code** | **Implemented** |
| **P15** | **Walker Fixes + Enum/Union Extraction** | **Implemented** |
| **P16** | **GraphCache + FileNode + 37x Speedup** | **Implemented** |
| **P17** | **CLI Friendliness + Output Schemas + Search (Ollama)** | **Implemented** |
| **P18** | **Diff/Snapshot Analysis Wiring** | **Implemented** |
| **P19** | **Graph Walker: C++** | **Implemented** |
| **P20** | **Vendor Refresh 576ed38 (v0.1.24) — `converged` clarity, Prolog lint, embedding formalize** | **Implemented** |
| **P21** | **Parallel Graph Extraction** | **Implemented** |
| **P23** | **Parallel File I/O** | **Implemented** |
| **P24** | **Async Cache & Snapshot Writes** | **Implemented** |
| **P25** | **Parallel Brandes' Algorithm (Betweenness)** | **Implemented** |
| **P26** | **Parallel Insight Fact Generation** | **Implemented** |
| **P27** | **Parallel Surprise Detection** | **Implemented** |

### P21: Parallel Graph Extraction — Implemented

**Goal:** parallelize `Graph::Extractor.extract_graph` using the `discovery/pipeline.cr` bounded-concurrency pattern.

**Implementation:**
- `extract_single_file` — pure method returning `CodeGraph` for one file, no shared state
- `merge_graph_under_lock` — `Mutex`-guarded merge of per-file results
- Semaphore `Channel(Nil)` bounded to `System.cpu_count`; spawn + result `Channel(CodeGraph)`
- Removed `extract_per_file_graph` (was mutating shared accumulators, had no callers)

**Acceptance:**
- `[x]` `extract_graph` uses parallel fiber-per-file pattern with bounded concurrency
- `[x]` `CodeGraph` merge is fiber-safe via `@@merge_mutex : Mutex`
- `[x]` Existing graph specs pass identically (deterministic output)
- `[x]` Perf: 3-file extraction 5.75s → 1.67s (~3.4x speedup)
- `[x]` 5 new specs: multi-file correctness, 10-fiber concurrent calls, determinism

### P20: Vendor Refresh 576ed38 (v0.1.21 → v0.1.24) — Implemented

**Upstream changes (07bbf4a → 576ed38):** 11 files changed, 263 insertions, 42 deletions.

**Git range:** `git -C vendor/chiasmus diff 07bbf4a..576ed38 --stat`

| # | Upstream File | Change Description | Crystal File | Status |
|---|--------------|-------------------|-------------|--------|
| 1 | `src/formalize/engine.ts` | **Embedding-based template selection** — optional `EmbeddingAdapter` for cosine-similarity re-ranking; BM25 fallback. New `selectByEmbedding()` + `l2Norm` helper | `src/chiasmus/formalize/engine.cr` | **Ported** |
| 2 | `src/formalize/engine.ts` | **System prompt update** — "SLOT format examples illustrate syntax only, never copy values" warning | `src/chiasmus/formalize/engine.cr:25` (FORMALIZE_SYSTEM) | **Ported** |
| 3 | `src/formalize/engine.ts` | **`converged` doc comment** — explains `converged` is not a verdict on the property | `src/chiasmus/formalize/engine.cr:18` (SolveResult) | **Ported** |
| 4 | `src/formalize/validate.ts` | **Prolog lint fix** — check last clause termination (`endsWith(".")`), detect float decimal as false positive, updated error messages | `src/chiasmus/formalize/validate.cr:220-222` | **Ported** |
| 5 | `src/skills/library.ts` | **Extract `getTemplateSearchText`** — shared public method for BM25 + embedding re-ranking (used by #1) | `src/chiasmus/skills/library.cr:269` (`build_search_text`, currently private) | **Ported** |
| 6 | `src/solvers/correction-loop.ts` | **Doc: `converged` clarification** — "converged reports only that the loop reached a non-error result, not a proof" | `src/chiasmus/solvers/correction_loop.cr:12-18` | **Ported** |
| 7 | `src/solvers/prolog-solver.ts` | **Wrapper variable hygiene** — rename `Err`/`EStr` to collision-resistant names, strip internal vars from answer bindings | `src/chiasmus/solvers/prolog_solver.cr` | **N/A** (crolog FFI, not prolog-wasm) |
| 8 | `src/mcp-server.ts` | **Solve tool description** — clarify `converged` ≠ proof; read `result.status` for actual verdict | `src/chiasmus/mcp_server/tools/solve.cr:46-53` | **Ported** |
| 9 | `src/mcp-server.ts` | **Version from `package.json`**, embedding wiring into `FormalizationEngine` | `src/chiasmus/mcp_server/server.cr` | Already done (uses `Chiasmus::VERSION`) |
| 10 | `tests/validate.test.ts` | 4 new Prolog lint tests (unterminated last clause, float decimal, float in terminated clause passes, error messages) | `spec/chiasmus/formalize/validate_spec.cr` | **Ported** |
| 11 | `tests/prolog-solver.test.ts` | 3 wrapper-variable hygiene tests | `spec/chiasmus/solvers/prolog_solver_spec.cr` | **N/A** (crolog backend) |
| 12 | `tests/mcp-server.test.ts` | 2 tests: version from package.json, `converged` tool description | `spec/chiasmus/mcp_server/server_spec.cr`, `spec/mcp_server/tools/solve_spec.cr` | **Ported** |

#### Porting Plan

**Priority 1 — Small/targeted changes (items 2-4, 6, 8):**
- Update `FORMALIZE_SYSTEM` constant in `engine.cr` to include the SLOT format warning
- Add doc comment on `SolveResult.converged` field
- Fix Prolog lint: change `includes?('.')` to check `ends_with?('.')` for last clause, update error messages
- Add doc comment on `correction_loop` method about `converged` semantics
- Update `tool_description` in `solve.cr` to clarify `converged` vs `result.status`

**Priority 2 — Library refactor (item 5):**
- Make `build_search_text` a public method (or add `get_template_search_text` wrapper) on `Library`
- Ensure it doesn't include tips (match upstream behavior for embedding consistency)

**Priority 3 — Embedding formalize (item 1):**
- Add optional `@embedding` field to `Engine(M)` — type depends on Crig embedding model
- Add `select_by_embedding(problem)` method with cosine similarity ranking
- Add `l2_norm` helper
- Update `formalize()` to try embedding first, fall back to BM25
- Wire embedding from `Server` into `Engine` constructor
- This requires an embedding model to be resolvable at Engine construction time

**Priority 4 — Tests (items 10, 12):**
- Port 4 Prolog lint tests to `validate_spec.cr`
- Port `converged` tool description test to `solve_spec.cr`
- Items 7, 11 (prolog-solver wrapper vars) are N/A — Crystal uses crolog FFI which doesn't inject a `catch` wrapper

#### Intentional Divergences (P20)

| Subsystem | Item | Rationale |
|-----------|------|-----------|
| Prolog solver | Wrapper variable hygiene (items 7, 11) | Crystal uses crolog (SWI-Prolog FFI) via `PL_Q_CATCH_EXCEPTION` — no `catch`/`call_with_inference_limit` wrapper that would leak internal vars |
| MCP version | package.json version (item 9) | Already reads from `Chiasmus::VERSION` constant set at compile time |

### P19: C++ Graph Walker — Implemented (2026-06-15)

Completed the Crystal-native C++ walker with:
- **Namespace tracking** — `namespace_definition` handler pushes scope and defines `SymbolKind::Module`
- **Enum extraction** — `enum_specifier` handler extracts enum name + enumerator members
- **Constructor/destructor detection** — `function_definition` inside class body where name matches class → `.ctor`; `destructor_name` descendant → `.dtor`
- **Refactored** `handle_cpp_declaration` into `handle_cpp_class`, `handle_cpp_namespace`, `handle_cpp_enum`, `handle_cpp_function`, `record_cpp_special_method` to keep cyclomatic complexity within limits
- Added `SymbolKind::Module` to the shared enum (produces `"module"` in Prolog facts)
- 5 new specs: namespace defines, enum+members, class enum, constructor, destructor — 12 total, 0 failures

### P13: C# Graph Walker — Crystal-Native Feature

**Goal:** add C# tree-sitter graph extraction (class, interface, struct, enum, method, constructor, namespace, calls, imports) to the graph walker pipeline.

**Status:** upstream `vendor/chiasmus` does not have a C# graph walker. This is a Crystal-native addition following the same patterns as the existing 8 walkers (go, rust, java, crystal, python, javascript, clojure, shared).

**Scope:**
- `src/chiasmus/graph/walkers/csharp.cr` — new walker
- `src/chiasmus/graph/extractor.cr` — wire `walk_csharp` into `extract_with_walkers`
- `src/chiasmus/graph/parser.cr` — ensure `.cs` extension maps to csharp
- Specs: RED-GREEN TDD covering class/interface/struct/enum definitions, method calls, namespace imports

**Tree-sitter C# node types handled:**
| Node | SymbolKind |
|---|---|
| `class_declaration` | Class |
| `interface_declaration` | Interface |
| `struct_declaration` | Class |
| `enum_declaration` | Type |
| `method_declaration` | Method |
| `constructor_declaration` | Method |
| `namespace_declaration` | scope container |
| `invocation_expression` | call edge |
| `using_directive` | import |

### P8: VectorStore — In-Process Linear-Scan Cosine Search (Completed)

**Goal:** port the only remaining missing subsystem — `src/search/vector-store.ts`.

**Crig consideration:** Crig provides `VectorStoreIndex`/`InMemoryVectorStore`/`SqliteVectorStore` at a higher abstraction level (document→embed→store pipeline with `EmbeddingModel`). These are not drop-in replacements for the upstream low-level VectorStore which takes pre-computed raw vectors, stores arbitrary metadata, and provides explicit CRUD. Crig's `VectorDistance`/`cosine_similarity` requires `Embedding` wrapper instances — unnecessary allocation for O(N·D) bulk queries. Use Crig concepts (brute-force cosine, L2 norm caching) but implement as a thin standalone class.

**Upstream:** `vendor/chiasmus/src/search/vector-store.ts` (159 lines)

**Inventory:** 18 items (8 source, 10 test), all `missing`

#### Implementation

**Source file**: `src/chiasmus/search/vector_store.cr`
**Spec file**: `spec/chiasmus/search/vector_store_spec.cr`

| TypeScript | Crystal |
|---|---|
| `VectorStore` (class) | `VectorStore` (class) |
| `VectorStoreConfig { dimension }` | NamedTuple or struct |
| `VectorRecord { id, vector, metadata? }` | Record/struct |
| `VectorSearchHit { id, score, metadata? }` | Record/struct |
| `InternalRow` (precomputed norm) | Private struct |
| `number[]` (vectors) | `Array(Float64)` |
| `Map<string, InternalRow>` | `Hash(String, InternalRow)` |
| `Record<string, unknown>` (metadata) | `JSON::Any` |
| `serialize()` / `parse(raw)` | `to_json` / `from_json` |

#### TDD Test Plan

9 specs (port upstream tests in order):

```
1. inserts vectors and finds nearest by cosine similarity
2. upsert replaces an existing id
3. remove deletes a vector by id
4. has() checks for id presence
5. rejects vectors of wrong dimension
6. returns empty array when store is empty
7. topK > size returns all vectors
8. serialize → parse round-trips
9. parse rejects an incompatible schema version
```

#### Acceptance

- `[x]` 9 specs pass, upstream edge cases preserved (zero-norm, dimension mismatch, metadata round-trip)
- `[x]` 18 inventory rows: `missing` → `ported` with crystal_refs
- `[x]` `check_port_inventory.sh` reports 0 missing, 0 stale
- `[x]` Format + lint clean

### P9: Multi-Language Code Index — Implemented

P9.1-P9.6 all implemented. 45 specs, 0 failures. See `plans/code_index.md` for full design.

#### P9.4: MCP Search Tool Integration — Implemented (2026-06-05)

Updated `src/chiasmus/mcp_server/tools/search.cr`:
- Added `languages` and `kinds` optional filter params to input schema
- Fixed schema type mismatch (inline `Hash` literals → `SchemaProperty`/`ArraySchemaProperty` unified types)
- 7 new specs in `spec/mcp_server/tools/search_spec.cr`
- Cleaned up duplicate `initialize`/`count` methods in `code_index.cr`
- Backward compatible: existing params unchanged

### P10: Vendor Refresh & Rust Graph Parity (07bbf4a) — Implemented

**Upstream changes (c6cb087 → 07bbf4a):**
- Rust tree-sitter support added to parser + 7 Rust extraction functions in extractor
- Rust doc comment handling (`isDocShape`, `normalizeCommentText` updates)
- Search engine `tryDimension` for lazy dimension discovery
- Embedding factory fallback reorder (DeepSeek after OpenRouter)
- MCP tool gating (hide unconfigured-backend tools from list)

**Porting work:**

#### Rust Walker (7 new functions → ported)
Rewrote `src/chiasmus/graph/walkers/rust.cr` to match upstream behavior:
- Added signature extraction (`extract_rust_signature`, `collapse_signature`)
- Added pub/export tracking (`rust_pub?`)
- Added call extraction from function bodies (`extract_rust_calls`)
- Fixed `impl_item`: no longer defines itself as Class (just scope provider)
- Fixed `mod_item`: no longer defines as Interface (just recurses into body)
- Fixed `trait_item`: passes trait name as `impl_type` so trait methods get `contains` relation
- Added `union_item` and `function_signature_item` cases
- Fixed use declaration handling: `named_child` API, `scoped_use_list`, `use_as_clause` with alias support, `use_wildcard` skip
- 16 specs (7 new + 9 updated existing), 0 failures

#### Changed specs
- `extracts use declarations`: source changed from fully-qualified `std::collections::HashMap` to path-only `std::collections` (matches upstream)
- `extracts module declarations`: renamed to "recurses into modules without defining the module name"
- New specs: signature extraction, pub/export tracking, renamed imports, trait method attachment, impl-type dedup, method calls, associated function calls

#### Intentional Divergences
- **Embedding config tests** (6 tests, `tests/create-embedding-from-env.test.ts`): Crig replaces `createEmbeddingFromEnv`
- **Search engine `tryDimension`**: Crig's `EmbeddingModelDyn` always knows dimension via `ndims`; lazy discovery unnecessary
- **Search engine `LazyDimAdapter` test**: Not applicable under Crig
- **Anthropic LLM fallback reorder**: All LLM adapters are intentional divergence (Crig)

### P11: Search Engine `tryDimension` — Intentional Divergence

Upstream added `tryDimension` to `src/search/engine.ts` to handle adapters whose dimension is unknown until first `embed()` call. Crig's `EmbeddingModelDyn` always exposes `ndims` upfront, making lazy dimension discovery unnecessary. Marked as `intentional_divergence` in inventory.

### P12: MCP Tool Gating + Inventory Housekeeping — Implemented

Upstream added tool list filtering in `src/mcp-server.ts`: hides `chiasmus_search` when no embedding provider, hides `chiasmus_learn` when no LLM. Documented in inventory with crystal_refs. Full transport-level integration deferred (requires MCP framework changes). Inventory now clean: 1416 items tracked, 0 missing, 0 stale.

## Implementation History

1. **P0 Vendor Refresh And Change Impact Tracking** — Implemented.
2. **P1 Dynamic Adapter Discovery** — Implemented.
3. **P2 Clojure Tree-Sitter Runtime Support** — Implemented with parser divergence.
4. **P3 Tree-Sitter Discovery And Inventory Quality** — Implemented.
5. **P3.1 Multi-Language Core Abstractions** — Implemented.
6. **P3.2 Remaining Languages + CLI Integration** — Implemented.
7. **P4 Prolog Fact Inventory And Conversion Rules** — Implemented.
8. **P5 MCP Transport-Level Harness** — Implemented.
9. **P6 Release Hardening** — Implemented.
10. **P7 Codeium-Parse Predicate Support** — Implemented (P7.1-P7.7 complete)
11. **P8 VectorStore** — Implemented (2026-05-28)
12. **P9 Multi-Language Code Index** — Implemented (P9.1-P9.6 complete, MCP tool integrated)
13. **P10 Vendor Refresh & Rust Graph Parity** — Implemented (2026-06-05)
14. **P11 Search Engine Lazy Dimension Discovery** — Intentional Divergence (2026-06-05)
15. **P12 MCP Tool Gating + Inventory Housekeeping** — Implemented (2026-06-05)

- `[x]` Re-running discovery does not duplicate adapters.
- `[x]` Built-in language support still wins where intended.

### P2: Clojure Tree-Sitter Runtime Support — Implemented With Parser Divergence

**Goal:** turn the deferred Clojure graph rows into executable runtime parity.

Inventory drivers:

- 14 `tests/graph/clojure.test.ts` rows were marked `intentional_divergence`.
- Clojure walker helpers were ported, but runtime parser execution was blocked.

Current status:

- `.clj` extension mapping exists.
- Clojure graph extraction is executable through `Extractor.extract_graph`.
- Upstream depends on WASM tree-sitter grammar behavior.
- Crystal runtime still does not parse Clojure with the WASM tree-sitter grammar.
- Crystal now uses a narrow source-form extractor for Clojure forms until a WASM parser is available.

Implemented path:

- Added `ClojureSourceExtractor` as the parser-independent execution path for Clojure graph behavior.
- TDD specs cover upstream Clojure extractor and Prolog integration expectations.
- Actual `parseSourceAsync` WASM behavior remains an intentional parser divergence.

Deliverables:

- `[x]` Parser-independent Clojure form extractor.
- `[x]` Direct specs for namespace imports, `defn`, `defn-`, namespace-qualified call normalization, dedup, and multi-file behavior.
- `[x]` Direct specs for Clojure graph Prolog reachability and dead-code queries.
- `[x]` WASM grammar loader remains explicitly deferred behind the parser interface as an intentional divergence.

Acceptance:

- `[x]` Clojure graph behavior is executable in Crystal specs even though real WASM parsing remains optional.
- `[x]` Upstream Clojure extractor/prolog tests are reclassified to `ported`.
- `[x]` Future WASM support path is documented: if added later, the single upstream Clojure parser test can be reclassified from `intentional_divergence` to `ported`.

### P3: Tree-Sitter Discovery And Inventory Quality — Implemented

**Goal:** improve inventory discovery so significant declarations are not missed by regex.

Why this matters:

- The parity skill now warns that regex is bootstrap-only when significant declaration shape matters.
- This repo has TypeScript, graph walkers, parser adapters, and solver constants where robust symbol discovery matters.

Implementation:

- `src/chiasmus/discovery.cr` — Crystal module using tree-sitter Query API for TypeScript symbol extraction.
- Tree-sitter query patterns cover: `class`, `interface`, `type`, `function`, `function` (arrow functions), `method` (class-qualified), `const` (UPPERCASE only), and `test` (describe/it/test).
- `src/chiasmus_discover.cr` — CLI entry point (`chiasmus-discover` target in `shard.yml`).
- The installed `cross-language-crystal-parity` skill bundle’s
  `parity_inventory_lib.rb` now delegates to the Crystal discovery binary when
  `PORT_PARSER=tree-sitter` or `--parser tree-sitter` is requested.
- Platform-agnostic grammar loading: searches `vendor/grammars/` with platform-appropriate extensions (`.dylib`/`.so`/`.dll`), tries multiple library naming conventions (`libtree-sitter-{lang}.ext`, `{lang}.ext`, `parser.ext`), subdirectory probes, and multiple symbol naming conventions.
- Regex fallback mode: clearly reports `parser_mode = "regex"` in notes when tree-sitter is unavailable.
- Stable IDs: `{relative_path}::{kind}::{name}` matching existing inventory format.

Deliverables:

- `[x]` Tree-sitter-backed discovery for TypeScript first.
- `[x]` Query patterns for classes, interfaces, type aliases, constants, functions, class methods, and tests.
- `[x]` A fallback mode that reports "regex fallback used" clearly.
- `[x]` Stable IDs matching the existing inventory format.
- `[x]` 21 specs covering all declaration types, ID format, parser mode tracking, regex fallback, and deduplication.

Acceptance:

- `[x]` Running with `PORT_PARSER=tree-sitter` produces the same or better item coverage than current regex for `vendor/chiasmus`.
- `[x]` Any new IDs are explainable, not discovery noise.
- `[x]` The check scripts can identify whether a scan was tree-sitter-backed or fallback.

### P3.1: Multi-Language Core Abstractions — Implemented

**Goal:** extend tree-sitter discovery from TypeScript-only to all languages with SOLID abstractions and non-blocking concurrency.

Design document: `plans/design/multi_language_discovery.md`

Implementation:

- `src/chiasmus/discovery/extractor.cr` — `LanguageExtractor` abstract struct (Strategy pattern) + `QueryExtractor` base with `run_query`, `post_filter`, `process_query`, `qualify_method` helpers.
- `src/chiasmus/discovery/registry.cr` — `ExtractorRegistry` mapping file extensions → extractors.
- `src/chiasmus/discovery/grammar_loader.cr` — `GrammarLoader` with platform-aware shared library loading (`.dylib`/`.so`/`.dll`, multiple naming conventions, subdirectory probes).
- `src/chiasmus/discovery/pipeline.cr` — `Pipeline` with bounded concurrency (fiber-per-file, `Channel(Nil)` semaphore, `select/when/timeout`).
- Extractors implemented: TypeScript, Python, Go, Java, Rust.
- `spec/chiasmus/discovery/extractor_spec.cr` — 9 core abstraction specs.
- `spec/chiasmus/discovery/extractors_spec.cr` — 19 specs across Python, Go, Java, Rust extractors.
- `spec/chiasmus/discovery/pipeline_spec.cr` — 6 pipeline specs (concurrent processing, multi-language, dedup).

### P3.2: Remaining Languages + CLI Integration — Implemented

**Goal:** complete all 10 languages and wire into pipeline.

Implementation:

- Extractors: JavaScript, TSX (delegates to TypeScript), Ruby, Crystal, Scala.
- `spec/chiasmus/discovery/p3_2_extractors_spec.cr` — 15 specs across JS, Ruby, Crystal, Scala extractors.
- `Pipeline` accepts `Array(LanguageExtractor)`, auto-resolves files by extension.
- `discovery.cr` delegates to `GrammarLoader` and accepts `Pipeline` for future CLI integration.

Acceptance:

- `[x]` All 19 languages have working tree-sitter extractors with TDD/golden specs (573 total).
- `[x]` Pipeline processes files concurrently with bounded parallelism.
- `[x]` SOLID: new language = new `QueryExtractor` subclass, no Pipeline/Registry changes.
- `[x]` Format + ameba lint clean.

### P4: Prolog Fact Inventory And Conversion Rules — Implemented

**Goal:** make parity status and conversion rules queryable.

Why this matters:

- Chiasmus has several intentional replacement layers: Crig for LLMs, crolog/SWI-Prolog for Tau Prolog, BM25 shard for upstream BM25, and explicit registration for adapters compiled into the Crystal binary.
- These are easier to audit as facts than as prose scattered across inventory notes.

Implementation:

- `plans/inventory/conversion_rules.tsv` — 18 conversion rules mapping upstream TypeScript patterns to Crystal replacements across 6 subsystems (LLM adapters, Prolog, BM25, adapter registration, tree-sitter, Z3).
- The installed `cross-language-crystal-parity` skill bundle’s
  `generate_inventory_facts.rb` deterministically reads port inventory, source
  parity, test parity, and conversion rules to produce Prolog facts.
- `plans/inventory/parity_facts.pl` — 2,073 Prolog facts including:
  - `inventory_item/5` — all 505 tracked items with kind, status, refs, notes.
  - `status/2` — status of each item.
  - `ported_item/1`, `partial_item/1`, `missing_item/1` — status-filtered facts.
  - `intentional_divergence/2` — 37 intentional divergences with rationale.
  - `conversion_rule/5` — 18 upstream-to-Crystal replacement rules.
  - `source_api/4`, `source_test/4` — source and test parity tracking.
- Example Prolog queries included in the facts file header for:
  - All intentional divergences by subsystem (sub_atom filter).
  - Changed upstream items after vendor pull.
  - Ported rows without direct specs.
  - Rows impacted by a conversion rule.
- The parity fact generator avoids newer Ruby-only APIs so it runs under the
  same Ruby available to the Crystal spec harness.

Deliverables:

- `[x]` `plans/inventory/conversion_rules.tsv` with 18 mapping rules across 6 subsystems.
- `[x]` Installed parity skill support for deterministic fact generation.
- `[x]` `plans/inventory/parity_facts.pl` with 2,073 facts and example queries.
- `[x]` Specs validating fact generation correctness and determinism.

Acceptance:

- `[x]` A reviewer can ask Prolog "what changed?", "what is intentionally divergent?", and "what conversion rule explains this row?"
- `[x]` Fact generation is deterministic and does not edit curated inventory.

### P5: MCP Transport-Level Harness — Implemented

**Goal:** complement direct tool specs with transport-level MCP coverage.

Current status:

- Direct tool specs cover major MCP behavior.
- Upstream uses an in-memory MCP client/server transport.
- Crystal now has a reusable in-memory transport harness and transport-level specs.

Implementation:

- `spec/support/mcp_test_harness.cr` — Reusable `MCPTestHarness::Instance` class that:
  - Creates linked `InMemoryTransport` pair via `MCP::Shared::InMemoryTransport`.
  - Builds `MCP::Server::Server` with capabilities, registers tools via `add_tool`.
  - Creates `MCP::Client::Client`, connects both ends (handshake).
  - Provides `list_tools`, `call_tool` helpers returning parsed JSON.
  - Tool registry supports full 9-tool catalog; currently wired for verify + graph.
- `spec/chiasmus/mcp_server/mcp_transport_spec.cr` — 8 transport-level specs:
  - `tools/list` returns correct names and descriptions.
  - `chiasmus_verify` verifies tautology and rejects missing params.
  - `chiasmus_graph` returns summary and validates analysis enum schema.
  - Error handling: unknown tool rejection and connection resilience.
- Fixed 4 pre-existing `JSON::Any.new(Array(String))` issues in verify.cr, skills.cr, tool_schemas.cr.

Note: Craft/Skills/Formalize/Solve tools require `MCPServer.current_server` scaffolding (not yet wired for in-memory transport). These remain covered by direct tool specs. Transport coverage for them is deferred until `current_server` is mockable.

Deliverables:

- `[x]` Lightweight Crystal MCP in-memory transport harness.
- `[x]` Transport-level specs for tool listing and JSON response shape.
- `[x]` Coverage for `chiasmus_verify` and `chiasmus_graph` through transport boundary.
- `[x]` Transport specs for error handling and connection resilience.

Acceptance:

- `[x]` Tool behavior is verified through the same boundary a real MCP client uses.
- `[x]` Direct tool specs remain fast unit coverage; transport specs cover integration.

### P7: Codeium-Parse Predicate Support — Completed

**Goal:** port codeium-parse custom query predicate handling and enhance extractors with enriched captures (doc, params, return_type, lineage, references).

Inventory drivers:

- Vendored `vendor/codeium-parse/queries/*.scm` (19 language query files with custom predicates).
- Vendored `vendor/codeium-parse/goldens/*.golden` (expected output format for 17 languages).
- Existing extractors lack doc comments, parameters, return types, lineage metadata, and call/class references.

Design document: `plans/design/codeium_parse_predicates.md`

#### P7.1: Tree-Sitter Shard Predicate Parsing — Implemented

Implementation:

- `lib/tree_sitter/src/tree_sitter/predicate.cr` — `Predicate` class + `Predicate::Arg` struct with typed args (Capture/String).
- `lib/tree_sitter/src/tree_sitter/query.cr` — `Query#predicates_for_pattern`, `Query#capture_name_for_id`, `Query#string_value_for_id`.
- Pushed to `dsisnero/crystal-tree-sitter` branch `feat/query-predicate-processing`.
- 15 TDD specs for all predicate types: `#eq?`, `#not-eq?`, `#match?`, `#not-match?`, `#set!`, `#select-adjacent!`, `#has-type?`, `#lineage-from-name!`, `#not-has-parent?`, `#strip!`, multiple predicates.

Deliverables:

- `[x]` `Query#predicates_for_pattern(UInt32)` → `Array(Predicate)`.
- `[x]` `Predicate` with `name : String` and `args : Array(Arg)`.
- `[x]` `Predicate::Arg` with `type` (Capture/String) and `value : String`.
- `[x]` `Query#capture_name_for_id` and `Query#string_value_for_id` public accessors.
- `[x]` 15 TDD specs, all passing in fork and host project.
- `[x]` Host project `shard.yml` pointing to `branch: feat/query-predicate-processing`.

#### P7.2: PredicateEvaluator Module — Implemented

Implementation:

- `src/chiasmus/discovery/predicate_evaluator.cr` — `PredicateEvaluator` module with:
  - `evaluate_match_predicates` — evaluates all predicates for a query match, populates metadata/adjacent hashes.
  - Filter predicates: `eval_eq?`, `eval_not_eq?`, `eval_match?`, `eval_not_match?`.
  - Node-type predicates: `eval_has_type?`, `eval_has_parent?`, `eval_not_has_parent?`.
  - Metadata predicates: `eval_set!`, `eval_select_adjacent!`, `eval_lineage_from_name!`, `eval_strip!`.
  - Helpers: `doc_text`, `capture_text`, `capture_node`.

Deliverables:

- `[x]` All 11 codeium-parse predicate types implemented.
- `[x]` `#set!` sets key-value metadata on captures.
- `[x]` `#select-adjacent!` collects adjacent previous-sibling nodes.
- `[x]` `#lineage-from-name!` parses delimiter-based lineage paths.
- `[x]` `#strip!` strips characters from capture text.
- `[x]` `#match?` / `#not-match?` regex evaluation with rescue for invalid patterns.

#### P7.3: QueryExtractor Predicate Integration — Implemented

Implementation:

- `src/chiasmus/discovery/extractor.cr` — `QueryExtractor` extended with:
  - `predicate_queries` virtual method (default empty hash) for codeium-parse-style queries.
  - `process_predicate_query` — runs query with `PredicateEvaluator.evaluate_match_predicates`, extracts `@name`, `@doc`, `@codeium.parameters`, `@codeium.return_type` captures.
  - `extract_name_from_match` — resolves name from match captures.
- Backward-compatible: existing `queries` method unchanged.

Deliverables:

- `[x]` `predicate_queries` method with default empty return.
- `[x]` Predicate-aware match processing in `extract`.
- `[x]` Doc, params, return_type capture extraction.
- `[x]` Non-fatal query error handling.

#### P7.4: Enhanced Extractors With Codeium-Parse Queries — Implemented (7/9 extractors)

Implementation:

Enriched `predicate_queries` for each language with missing codeium-parse features:

| Language | New Kinds Added |
|----------|----------------|
| **Go** | `package`, `definition.type`, `reference.call`, `reference.call_sel`, `reference.class`, enriched `definition.function` (doc+params+return_type), enriched `definition.method` (doc+params+return_type) |
| **Java** | `package`, `definition.constructor`, enriched `definition.method` (doc+params) |
| **JavaScript** | `definition.constructor`, `definition.import`, `reference.call`, `reference.call_sel`, `reference.class` |
| **Python** | `definition.constructor`, `definition.import`, `reference.call`, `reference.call_attr` |
| **Ruby** | `definition.module`, `definition.import`, `reference.call`, `reference.call_sel` |
| **TypeScript** | `definition.module`, `definition.namespace`, `definition.constructor`, `definition.import`, `reference.call`, `reference.call_sel`, `reference.class` |
| **Crystal** | `definition.import` (require), `definition.module` (include/extend), `reference.call_sel` (dot calls), `reference.call` (bare calls), `reference.class` (Foo.new), `reference.call_op` (operators), `reference.call_imp` (&.method), `reference.call_idx` (obj[key]) |

Deliverables:

- `[x]` Go: 7 predicate query patterns.
- `[x]` Java: 3 predicate query patterns.
- `[x]` JavaScript: 6 predicate query patterns.
- `[x]` Python: 4 predicate query patterns.
- `[x]` Ruby: 4 predicate query patterns.
- `[x]` TypeScript: 7 predicate query patterns.
- `[x]` Crystal: 8 predicate query patterns (no upstream codeium-parse — written from grammar analysis).

#### P7.5: Remaining Extractors — Implemented

**Goal:** add extractors for languages codeium-parse covers but we don't yet.

Implementation:

- Added 9 grammar submodules (`vendor/grammars/tree-sitter-{lang}/`) for bash, c, cpp, c-sharp, dart, kotlin, perl, php, proto.
- Compiled shared libraries via `scripts/compile_new_grammars.cr` (handles cpp npm dep, php subdirectory, proto ABI 14, csharp hyphenated naming).
- Created 9 `QueryExtractor` subclasses in `src/chiasmus/discovery/extractors/`:

| Language | Extractor | Kinds covered |
|----------|-----------|---------------|
| bash | `BashExtractor` | `function` |
| c | `CExtractor` | `function`, `definition.import` |
| cpp | `CppExtractor` | `class`, `function`, `interface`, `definition.namespace`, `field` |
| csharp | `CSharpExtractor` | `class`, `interface`, `method`, `definition.namespace`, `definition.class` (struct/record), `definition.enum`, `definition.constructor`, `definition.destructor` |
| dart | `DartExtractor` | `class`, `function` |
| kotlin | `KotlinExtractor` | `class`, `function`, `definition.constructor`, `definition.import` |
| perl | `PerlExtractor` | `class`, `function`, `definition.import` |
| php | `PhpExtractor` | `class`, `interface`, `function`, `method`, `definition.namespace` |
| protobuf | `ProtobufExtractor` | `class` (message/enum/service), `function` (rpc), `definition.package`, `field` |

- Updated `grammar_batch_operations.cr`, `setup_grammars.cr`, and `Makefile` dist target for all 19 languages.
- Fixed `grammar_loader.cr` for csharp symbol (`tree_sitter_c_sharp`) and directory (`tree-sitter-c-sharp`) naming.
- Active golden specs: 15/15 languages pass (csharp working after loader fix).

Deliverables:

- `[x]` 9 grammar submodules added and compiled.
- `[x]` 9 new extractor implementations with query patterns.
- `[x]` CLI batch ops, setup script, and Makefile updated for 19 languages.
- `[x]` csharp grammar loader fix (symbol + directory naming).

#### P7.6: Class Fields Extraction — Implemented

Languages with field extraction (all grammars now vendored and compiled):
- `[x]` go — `field_declaration` capture (struct fields)
- `[x]` java — `field_declaration` + `formal_parameter` capture
- `[x]` javascript — `field_definition` capture
- `[x]` python — `assignment` capture in class body
- `[x]` typescript — `public_field_definition` + `property_signature` capture
- `[x]` cpp — `field_declaration_list` capture in class/struct specifier
- `[x]` c — field declarations via struct_specifier (same query as cpp)
- `[x]` protobuf — `message_body` / `enum_body` field captures

#### P7.7: Codeium-Parse Golden Output Parity — Implemented

**Goal:** verify that enhanced extractor output matches codeium-parse golden files.

Implementation:

- `spec/chiasmus/discovery/codeium_parse_golden_spec.cr` — 15 golden specs using `dsisnero/golden` shard.
- Golden files in `spec/testdata/codeium_parse/` for all 15 languages with extractors.
- Each spec parses the corresponding codeium-parse test file, runs the extractor, and compares sorted `kind: name` output.
- Golden update via `GOLDEN_UPDATE=1 crystal spec ...`.
- Fixed pre-existing `Platform.shared_library_extension` bug in `grammar_loader.cr`.
- Fixed Python class fields query to match actual tree-sitter grammar.
- Fixed csharp grammar loader (symbol `c_sharp`, directory `c-sharp` naming).

Deliverables:

- `[x]` 15 golden output parity specs covering all codeium-parse test files with extractors.
- `[x]` Golden reference data for 15 languages.
- `[x]` Crystal-native `Golden.require_equal` comparison with update support.

#### P7: Acceptance

- `[x]` Predicate parsing infrastructure in tree-sitter shard (15 specs).
- `[x]` `PredicateEvaluator` module handling all 11 codeium-parse predicate types.
- `[x]` `QueryExtractor` base class supports `predicate_queries` with predicate evaluation.
- `[x]` All 16 extractors implemented with predicate queries (7 enhanced + 9 new).
- `[x]` Class fields extraction for 8 languages (go, java, js, python, ts, c, cpp, protobuf).
- `[x]` Golden output parity: 15 specs, golden files for all languages.
- `[x]` 9 grammar submodules vendored and compiled (19 total grammars).
- `[x]` CLI batch ops, setup script, Makefile updated for 19 languages.
- `[x]` csharp grammar loader fix (symbol + directory naming).
- `[x]` All quality gates: format clean, lint 107 files/0 failures, spec 573 passing, 1 API-key pending.
- `[x]` `docs/development.md` with language-adding guide and 18-language inventory.
- `[x]` Crystal shard PR merged to main branch (dsisnero/crystal-tree-sitter#1).

### P6: Release Hardening — Completed

**Goal:** make the port reliable as a user-facing shard/CLI/server.

Results:

- `crystal tool format --check src spec` — clean, no formatting violations.
- `bin/ameba src spec` — 107 files inspected, 0 failures.
- `crystal spec` — 573 examples, 0 failures, 0 errors, 1 pending (requires DEEPSEEK_API_KEY).
- `._*` AppleDouble sidecars cleaned from working tree.
- `spec/tmp_cr_*.cr` scratch specs confirmed untracked (gitignored), kept local only.
- Inventory manifests: `typescript_port_inventory.tsv` (505 items), `typescript_source_parity.tsv`, `typescript_test_parity.tsv` — all clean.
- Conversion rules: 18 rules across 6 subsystems in `conversion_rules.tsv`.
- Prolog facts: 2,073 facts in `parity_facts.pl` with example queries.
- Intentional divergences: 37 documented items with crystal_refs and rationale notes.

Remaining intentional divergences explained:
- **Crig** replaces all upstream LLM adapters (Anthropic, OpenAI-compatible, mock) — 12 divergences.
- **crolog/SWI-Prolog** replaces Tau Prolog — 5 divergences.
- **bm25** Crystal shard replaces upstream BM25 — 5 divergences.
- **Manifest discovery** replaces Node.js dynamic module loading — 2 divergences.
- **tree_sitter** shard replaces upstream getNativeParser — 1 divergence.
- **Clojure WASM parser** deferred; source-form extractor used — 3 divergences.
- **Z3 solver** constructor config replaces global timeout constant — 1 divergence.

Acceptance:

- `[x]` `make format`, `make lint`, and `make test` pass.
- `[x]` Inventory checks pass.
- `[x]` Release notes can explain remaining intentional divergences without ambiguity.

## Implementation History (All Completed)

1. **P0 Vendor Refresh And Change Impact Tracking** — Implemented.
2. **P1 Dynamic Adapter Discovery** — Implemented.
3. **P2 Clojure Tree-Sitter Runtime Support** — Implemented with parser divergence.
4. **P3 Tree-Sitter Discovery And Inventory Quality** — Implemented.
5. **P3.1 Multi-Language Core Abstractions** — Implemented.
6. **P3.2 Remaining Languages + CLI Integration** — Implemented.
7. **P4 Prolog Fact Inventory And Conversion Rules** — Implemented.
8. **P5 MCP Transport-Level Harness** — Implemented.
9. **P6 Release Hardening** — Implemented.
10. **P7 Codeium-Parse Predicate Support** — Implemented (P7.1-P7.7 complete)

## Current Completion Criteria

- `[x]` No tracked inventory rows are `missing`.
- `[x]` No tracked inventory rows are `partial`.
- `[x]` Core MCP verify behavior, including Prolog batch queries, is ported.
- `[x]` Graph/session/solver behavior has direct Crystal specs.
- `[x]` Vendor pull drift can identify changed same-ID upstream items.
- `[x]` Node.js dynamic adapter discovery is an intentional divergence; Crystal adapters are compiled and registered explicitly.
- `[x]` Clojure runtime parser behavior is executable or explicitly deferred with parser-independent coverage.
- `[x]` Inventory can be exported to Prolog facts for conversion-rule audits (P4).
- `[x]` Tree-sitter-backed discovery for TypeScript with regex fallback and parser mode reporting (P3).
- `[x]` Multi-language discovery for 19 languages with SOLID abstractions (P3.1/P3.2/P7.5).
- `[x]` Non-blocking pipeline with fiber-per-file concurrency (P3.1).
- `[x]` MCP transport-level harness with in-memory transport specs (P5).
- `[x]` 573 specs, 0 failures. Format + lint clean. (P6/P7 updated).
- `[x]` Conversion rules and Prolog facts make intentional divergences queryable by subsystem (P4).
- `[x]` Tree-sitter shard patched with `Query#predicates_for_pattern` and `Predicate` types (P7.1).
- `[x]` `PredicateEvaluator` module handling all 11 codeium-parse predicate types (P7.2).
- `[x]` All 16 extractors enhanced/created with codeium-parse predicate queries (P7.3, P7.4, P7.5).
- `[x]` Class fields extraction for 8 languages (P7.6).
- `[x]` Golden output parity: 15 specs, golden files for all extractor languages (P7.7).
- `[x]` 9 grammar submodules vendored, compiled, and integrated into CLI/Makefile.
- `[x]` `docs/development.md` with language-adding guide and grammar inventory.
- `[x]` Crystal shard PR merged to main branch.

## Parity Plan Current State

P0-P21, P23 complete. 1204 specs, 0 failures. Lint 0 failures, format clean. The port is in parity maintenance.

## MCP Tools Feature Matrix

Upstream's 10 listed MCP tools are ported; the retired `chiasmus_learn` name is handled with a notice. Crystal adds 1 extra tool (`chiasmus_crig`).

| Tool | Upstream | Crystal | Source | Specs | Transport | Status |
|---|---|---|---|---|---|---|
| `chiasmus_verify` | ✓ | ✓ | `tools/verify.cr` | 14 | ✓ | Complete |
| `chiasmus_skills` | ✓ | ✓ | `tools/skills.cr` | 7 | — | Complete |
| `chiasmus_formalize` | ✓ | ✓ | `tools/formalize.cr` | 6 | — | Complete |
| `chiasmus_solve` | ✓ | ✓ | `tools/solve.cr` | 4 | — | Complete |
| `chiasmus_learn` | retired | retired | — | 2 | ✓ | Retired by upstream `803be29`: never listed; a call by name returns `chiasmus_learn was retired; use chiasmus_craft` and stores nothing. |
| `chiasmus_lint` | ✓ | ✓ | `tools/lint.cr` | 10 | — | Complete |
| `chiasmus_graph` | ✓ | ✓ | `tools/graph.cr` | 26 | ✓ | Complete |
| `chiasmus_map` | ✓ | ✓ | `tools/map.cr` | 0 | — | Complete |
| `chiasmus_search` | ✓ | ✓ | `tools/search.cr` | 7 | — | Complete |
| `chiasmus_craft` | ✓ | ✓ | `tools/craft.cr` | 12 | — | Complete |
| `chiasmus_review` | ✓ | ✓ | `tools/review.cr` | 0 | — | Complete |
| `chiasmus_crig` | — | ✓ | `tools/crig.cr` | 2 | — | Crystal-only |

**Legend:** Transport = MCP transport-level spec (in-memory harness). `—` = not yet wired (requires `MCPServer.current_server` mock).

## CLI/Targets Feature Matrix

| Binary | Upstream (npm) | Crystal | Source | Description |
|---|---|---|---|---|
| `chiasmus` | `npx chiasmus` (MCP server) | `bin/chiasmus` | `src/chiasmus.cr` | MCP stdio server entry point |
| `chiasmus-agent` | — | `bin/chiasmus-agent` | `src/chiasmus-agent.cr` | Crystal-only: interactive agent CLI |
| `chiasmus-grammar` | — | `bin/chiasmus-grammar` | `src/chiasmus_grammar.cr` | Tree-sitter grammar discovery + compilation |
| `chiasmus-discover` | — | `bin/chiasmus-discover` | `src/chiasmus_discover.cr` | Multi-language symbol discovery CLI |

## Graph Analyses Feature Matrix

Upstream exposes 16 graph analyses via `chiasmus_graph`. All ported.

| Analysis | Upstream | Crystal `analyses.cr` | Specs |
|---|---|---|---|
| `summary` | ✓ | ✓ | `analyses_spec.cr` |
| `callers` | ✓ | ✓ | ✓ |
| `callees` | ✓ | ✓ | ✓ |
| `reachability` | ✓ | ✓ | ✓ |
| `path` | ✓ | ✓ | ✓ |
| `impact` | ✓ | ✓ | ✓ |
| `dead-code` | ✓ | ✓ | ✓ |
| `cycles` | ✓ | ✓ | ✓ |
| `facts` | ✓ | ✓ | ✓ |
| `layer-violation` | ✓ | ✓ | `layer_violation_spec.cr` |
| `hubs` | ✓ | ✓ | `hubs_spec.cr`, `insights_spec.cr` |
| `bridges` | ✓ | ✓ | `insights_spec.cr` |
| `surprises` | ✓ | ✓ | `insights_spec.cr` |
| `communities` | ✓ | ✓ | `community_spec.cr` |
| `diff` | ✓ | ✓ | `diff_snapshot_spec.cr`, `graph_diff_spec.cr` |
| `entry-points` | ✓ | ✓ | `entry_points_spec.cr` |

**Note:** All 16 analyses fully wired and tested.

## Discovery Extractor Language Coverage

All 19 languages covered by upstream codeium-parse + Crystal extractor have working tree-sitter extractors.

| Language | Extractor | Kinds | Golden Test |
|---|---|---|---|
| bash | `BashExtractor` | function | ✓ |
| c | `CExtractor` | function, definition.import | ✓ |
| cpp | `CppExtractor` | class, function, interface, namespace, field | ✓ |
| csharp | `CSharpExtractor` | class, interface, method, namespace, enum, constructor, destructor | ✓ |
| crystal | `CrystalExtractor` | class, interface, enum, type, method, macro, const, lib, function, annotation, field, import, module, call_sel, call, class_ref, call_op, call_imp, call_idx | ✓ |
| dart | `DartExtractor` | class, function | ✓ |
| go | `GoExtractor` | class, interface, function, method, test, type, package, field, enriched fn/method | ✓ |
| java | `JavaExtractor` | class, enum, interface, function, method, const, constructor, package, field, enriched method | ✓ |
| javascript | `JavaScriptExtractor` | class, interface, function, method, type, const, test, constructor, import, call, call_sel, class_ref, field | ✓ |
| kotlin | `KotlinExtractor` | class, function, constructor, import | ✓ |
| perl | `PerlExtractor` | class, function, import | ✓ |
| php | `PhpExtractor` | class, interface, function, method, namespace | ✓ |
| protobuf | `ProtobufExtractor` | class, function, package, field | ✓ |
| python | `PythonExtractor` | class, interface, function, method, constructor, import, call, call_attr, field | ✓ |
| ruby | `RubyExtractor` | class, interface, method, module, import, call, call_sel | ✓ |
| rust | `RustExtractor` | class, interface, function, method, const | ✓ |
| scala | `ScalaExtractor` | class, interface, function | ✓ |
| typescript | `TypeScriptExtractor` | class, interface, function, method, type, const, test, module, namespace, constructor, import, call, call_sel, class_ref, field | ✓ |
| tsx | `TSXExtractor` | (delegates to TypeScript) | ✓ |

## Graph Walker Language Coverage

Per-language AST walkers for the `extract_graph` pipeline:

| Language | Walker File | Status |
|---|---|---|
| typescript | `walkers/javascript.cr` (generic `walk_node`) | Implemented |
| javascript | `walkers/javascript.cr` (generic `walk_node`) | Implemented |
| python | `walkers/python.cr` | Implemented |
| go | `walkers/go.cr` | Implemented |
| rust | `walkers/rust.cr` | Implemented (matched upstream 07bbf4a) |
| crystal | `walkers/crystal.cr` | Implemented |
| java | `walkers/java.cr` | Implemented |
| clojure | `walkers/clojure.cr` + `ClojureSourceExtractor` | Implemented (WASM parser divergence) |
| csharp | `walkers/csharp.cr` | Implemented (Crystal-native) |

### P18: Diff/Snapshot Analysis Wiring — Fixes Needed (2026-06-14)

**Goal:** complete the `save_snapshot` + `diff`/`against` wiring that P18 declared complete but left with three gaps.

**Problem:** `chiasmus_graph` snapshot save/load worked at the `GraphCache` level (cache.cr) but was never wired into the MCP tool handler. The `input_schema` didn't expose `cache` or `saveSnapshot`. Calling `chiasmus_graph(analysis="diff", against="baseline")` always returned `"diff requires a cache directory to load snapshots"` because `snapshot_cache_dir` was nil.

**Root cause:** Three missing pieces in the port:

| # | File | Missing | Upstream reference |
|---|------|---------|-------------------|
| 1 | `src/chiasmus/mcp_server/types.cr:421` | `GraphInput.saveSnapshot : String?` field | `analyses.ts:84` — `saveSnapshot?: string` |
| 2 | `src/chiasmus/mcp_server/tools/graph.cr:82-95` | `input_schema` missing `cache` and `save_snapshot` properties | `analyses.ts:80,84` — `cache?: CacheOptions` and `saveSnapshot?: string` |
| 3 | `src/chiasmus/graph/analyses.cr:145` | `graph.cr:33` passes `args.cache` but `run_analysis` never calls `GraphCache.save_snapshot()` after extraction | `analyses.ts:161-175` — calls `saveSnapshot(request.saveSnapshot, graph, request.cache)` |

**Upstream behavior** (`vendor/chiasmus/src/graph/analyses.ts:106-179`):

1. `runAnalysis(filePaths, request)` accepts `request.saveSnapshot?: string` and `request.cache?: CacheOptions`
2. After `extractGraph()` → if `request.saveSnapshot` is set AND `request.cache` is provided → `saveSnapshot(request.saveSnapshot, graph, request.cache)`
3. Guard: if `saveSnapshot == against` AND `analysis == "diff"` → reject with error (save would clobber baseline before diff)
4. Without `cache`, `saveSnapshot` produces a warning, not an error (graceful degradation)

**Fix plan (TDD):**

| Step | Test | Implementation |
|------|------|---------------|
| 1 | Red: `graph_diff_spec.cr` — test that diff with no cache returns meaningful error | Existing |
| 2 | Red: `graph tool` — pass `cache`+`saveSnapshot` → verify snapshot file exists on disk | New |
| 3 | Red: `graph tool` — pass `cache`+`against` → diff against saved snapshot works | New |
| 4 | Red: `graph tool` — pass `saveSnapshot==against` with analysis=`diff` → returns guard error | New |
| 5 | Green: add `saveSnapshot` to `GraphInput` | `types.cr:421` |
| 6 | Green: add `cache` and `saveSnapshot` to `input_schema` | `graph.cr:82` |
| 7 | Green: wire `save_snapshot` call in `run_analysis` | `analyses.cr:145` |
| 8 | Green: guard `saveSnapshot == against` for diff | `analyses.cr:145` |
| 9 | Refactor: verify all 16 analyses still pass downstream in chiasmus.cr | 1138 specs |

**Files to change:**
- `src/chiasmus/mcp_server/types.cr` — add `saveSnapshot` to `GraphInput`
- `src/chiasmus/mcp_server/tools/graph.cr` — add `cache`/`saveSnapshot` to `input_schema`, pass `saveSnapshot`
- `src/chiasmus/graph/analyses.cr` — wire `save_snapshot` call, guard same-name rejection
- `spec/chiasmus/graph/graph_diff_spec.cr` — TDD:
  - diff returns error without cache dir
  - diff returns error when snapshot not found
  - save + load round-trip works
  - save + diff against same snapshot is rejected
  - save then diff against saved snapshot succeeds

**Acceptance:**
- `[ ]` `save_snapshot="baseline"` with `cache="/tmp/cache"` creates `<cache>/default/snapshots/baseline.json`
- `[ ]` `analysis="diff"` + `against="baseline"` + `cache="/tmp/cache"` returns diff result
- `[ ]` `saveSnapshot="x"` + `against="x"` + `analysis="diff"` returns guard error
- `[ ]` All existing graph tests still pass
- `[ ]` 1138 chiasmus specs pass

## Maintenance Mode Runbook

### After `git submodule update --remote vendor/chiasmus`

```bash
SKILL_DIR="${CHIASMUS_PARITY_SKILL_DIR:-$HOME/.agents/skills/crystal_forge/skills/cross-language-crystal-parity}"

# 1. Materialize the current fact/planning bundle
"${SKILL_DIR}/scripts/plan_with_chiasmus.sh" . vendor/chiasmus typescript src
# Review plans/generated/parity/typescript/parity_summary.txt for match-status and drift counts

# 2. Run drift checks
"${SKILL_DIR}/scripts/check_port_inventory.sh" . plans/inventory/typescript_port_inventory.tsv vendor/chiasmus typescript
"${SKILL_DIR}/scripts/check_source_parity.sh" . plans/inventory/typescript_source_parity.tsv vendor/chiasmus typescript
"${SKILL_DIR}/scripts/check_test_parity.sh" . plans/inventory/typescript_test_parity.tsv vendor/chiasmus typescript

# 3. Run the fact-driven completion gate
"${SKILL_DIR}/scripts/check_completion_gate.sh" . plans/inventory/typescript_port_inventory.tsv vendor/chiasmus typescript src
"${SKILL_DIR}/scripts/check_completion_gate.sh" . plans/inventory/typescript_port_inventory.tsv vendor/chiasmus typescript src --query incomplete --format ids

# 4. Regenerate Prolog facts only if you still need ledger-only queries
ruby "${SKILL_DIR}/scripts/generate_inventory_facts.rb" \
  --inventory plans/inventory/typescript_port_inventory.tsv \
  --source plans/inventory/typescript_source_parity.tsv \
  --tests plans/inventory/typescript_test_parity.tsv \
  --rules plans/inventory/conversion_rules.tsv \
  > plans/inventory/parity_facts.pl

# 5. Run quality gates and adversarial signoff
make format && make test
"${SKILL_DIR}/scripts/verify_parity_adversarial.sh" . vendor/chiasmus typescript 'make test' '<upstream test command>'
```

### Drift Response

| Drift report | Action |
|---|---|
| `added` | Run `sync_port_inventory.rb`, then curate status/refs for the new source rows |
| `removed` | Remove stale row from inventory |
| `changed` | Review Crystal port for behavior update |
| `context_changed` | Low risk; review for new edge cases |
| Intentional divergence area changed | Review Crystal replacement subsystem |

### Inventory Invariants

- No tracked row has status `missing` or `partial`
- Every `ported`/`partial` row has non-empty `crystal_refs`
- `typescript_port_inventory.tsv` is the curated ledger — never auto-regenerated
- The curated ledger is source-focused; exhaustive test drift belongs in `typescript_test_parity.tsv`
- Legacy ledgers may stay on the 5-column format; new ledgers may use a
  header-driven schema with explicit `target_symbol` and `test_refs` columns so
  symbol mapping and test coverage do not have to hide in free-form `notes`
- `ruby scripts/upgrade_port_inventory.rb --input plans/inventory/typescript_port_inventory.tsv --in-place`
  is the supported migration path from legacy 5-column ledgers to the richer
  header-driven format
