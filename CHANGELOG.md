# Changelog

All notable changes to this project are documented in this file.

The format is based on Keep a Changelog, and the project uses semantic version tags.

## [Unreleased]

### Added

- Shared Porting APIs and the configured `chiasmus-porting` command for discovery,
  inventories, reconciliation, executed verification, guarded completion, reviewed
  migration and work planning. The separate `dsisnero/porting` app depends on
  Chiasmus and delegates to this implementation.
- Explicit native, SQLite and process capabilities, isolated prebuilt grammars,
  typed declarations/facts/surfaces and persistent cache selection.
- Manifest-verified release packaging builds the standalone command from an
  exported engine archive. Independent source-package and archive matrices gate
  publication; legacy tools and manifests remain compatible.

### Fixed

- Configured native query errors for Java/Go/Ruby and Windows scope path handling;
  legacy query behavior, curated identities and parser policy are preserved.
- Parser waiter/reset ownership and snapshot retry ordering under overlapping
  requests.

## [0.3.5] - 2026-12-03

### Fixed

- `chiasmus-facts` emits Ruby class, module, instance method, and singleton
  method definitions. The graph cache is versioned so previously empty Ruby
  scans are recomputed. Native tree-sitter discovery still lacks RSpec examples.
  Existing RSpec inventories should keep regex discovery.
- `chiasmus-complete --query status` reports `no_evidence` and exits with
  status 2 when no applicable items exist. Empty parity maps report
  `evidence=no_source_definitions`.
- `chiasmus_search` batches embedding requests, applies per-request and overall
  deadlines, and caches completed batches. Searches can return ranked partial
  results with a coverage warning if the corpus exceeds the search budget.
- Ollama discovery allows more time for a busy server, distinguishes unreachable
  endpoints from missing models, and reports implicit hosted-provider fallback.

### Changed

- Reconciled the TypeScript parity inventories with upstream 0.1.40 and migrated
  resolvable Crystal references to symbol-level IDs. The parity workflow docs
  use the current installed Crystal Forge tooling.

## [0.3.4] - 2026-11-18

### Fixed

- Keep discovery IDs relative to the scan root on Windows, with forward slashes in nested paths.

## [0.3.3] - 2026-11-18

The release workflow stopped at the Windows archive smoke test. Release
`v0.3.4` includes these changes.

### Added

- Go tree-sitter discovery emits `type` IDs for named types and aliases. Existing struct, interface, and enriched type IDs remain compatible.
- Optional content-addressed caching for complete parity bundle reports, allowing unchanged inputs to reuse prior reconciliation results through the shared SQLite cache.

### Fixed

- `chiasmus_craft` no longer stores a template when the solver reports an error for its `test=true` example; it returns `created: false`, the solver message in `errors`, and leaves the name available for a corrected template. `sat`, `unsat`, `unknown`, and a Prolog query without answers still store.

### Changed

- Vendored TypeScript source advanced from upstream 0.1.37 (`1ba3cba`) to 0.1.40 (`e3e8aa5`); the craft behavior above is the only port-relevant delta.
- Release smoke checks now preflight packaged tool identities, executability, and parity-toolchain inputs across platform builds; runtime library prerequisites and remaining release signoff checks are documented.

### Removed

- `chiasmus_learn`, its handler, the template learner, and promotion state are retired. The tool is no longer listed; a call by that name returns `chiasmus_learn was retired; use chiasmus_craft` and stores nothing. `chiasmus_skills` metadata no longer reports `promoted`.

## [0.3.2] - 2026-10-17

### Fixed

- Keep the discovery parser alive throughout native tree-sitter parsing in optimized builds, preventing a crash on large Rust sources such as the pinned `regex-automata` tree.
- Include a large-Rust discovery case in platform release smoke tests so future archives cannot publish with this regression.

## [0.3.1] - 2026-10-17

### Added

- Manifest-verified discovery, facts, parity, planning, and completion toolchain archives for Linux, macOS, and Windows, with bundled grammars and archive smoke tests.
- Typed declaration extraction and cached parity reconciliation for Java, Crystal, Go, and Rust, including inline Rust test discovery.
- Repo-local parity configuration support under `.chiasmus/config.yml`, including vendor/target path equivalence rules and shared atomic file writes for repo config persistence.
- Snapshot metadata headers in `chiasmus-facts` output plus focused specs for cached facts, parity snapshots, planner snapshots, completion artifacts, and repo-config startup behavior.
- Pure embedding-resolution helpers on `SearchTool` so provider selection can be asserted without invoking live embedding clients during tests.
- Focused MCP path-validation specs covering directory rejection and unwritable graph-cache fallback for `chiasmus_graph` and `chiasmus_map`.

### Changed

- `chiasmus-plan`, `chiasmus-parity`, and `chiasmus-complete` now reload cached `CodeGraph` snapshots from emitted facts files instead of rebuilding graph state from Prolog text alone.
- Parity matching now preserves qualified names, honors explicit `target_symbol` aliases, and can normalize source/target path layouts through repo parity configuration.
- Repo docs now point parity workflows at the installed `cross-language-crystal-parity` skill scripts instead of stale repo-local copies.
- `chiasmus_graph` and `chiasmus_map` now reject directory entries in `files` with a direct argument-validation error that tells callers to pass concrete source files.
- Watcher specs now synchronize on observed watcher state instead of relying on fixed sleeps, which makes file-create and file-modify assertions deterministic under load.

### Fixed

- MCP server startup now ensures the repo-local `.chiasmus/` directory exists without seeding parity settings into repos that are not using parity workflows.
- `chiasmus-complete` status and incomplete queries now share the same snapshot-backed parity inputs and exit cleanly under process-level and in-memory specs.
- Graph extraction now falls back to uncached extraction when the SQLite graph cache is unavailable or unwritable, instead of collapsing MCP requests into `Channel is closed`.
- Search embedding-provider specs no longer hang or touch real provider paths when validating environment-driven provider selection.
- Watcher unit and watcher/cache integration specs no longer race initial scans or grammar bootstrap during file-system event assertions.

## [0.3.0] - 2026-06-28

### Added

- Dedicated binaries for the MCP server, discovery, grammar management, parity reporting, and the interactive agent CLI.
- In-memory MCP healthcheck support for validating `initialize` plus `tools/list` without spawning an external client.
- Async execution boundaries across MCP tool paths for verification, graph analysis, discovery, and skill persistence.
- Semantic code search backed by extracted graph data and embedding providers.
- Structured review-plan generation through `chiasmus_review`.
- Grammar-management workflows for install, compile, update, cleanup, and batch operations.

### Changed

- MCP startup now degrades gracefully when no LLM backend is configured instead of failing the whole server.
- Default LLM configuration now resolves to the DeepSeek provider family unless the model implies a different provider.
- Review plans now formalize real problem statements, preserve delta-review context, and generate more actionable phase instructions.
- The server version is derived from `shard.yml` so the shard version, startup banner, and CLI `--version` stay aligned.

### Fixed

- MCP tool dispatch now respects cancellation boundaries and server-scoped state.
- No-LLM server setup now refreshes correctly from environment-backed configuration when LLM-dependent tools become available.
- Bounded file reads and async error propagation are preserved across discovery, graph, and parity entry points.
- Formalize and solve fallbacks now behave correctly when only the non-LLM template path is available.
