# Documentation Index

## Start Here

- [../README.md](../README.md): project overview, binaries, MCP tools, and quick start
- [../CHANGELOG.md](../CHANGELOG.md): shipped changes by release
- [../AGENTS.md](../AGENTS.md): repo-level engineering and concurrency rules
- [resuming.md](resuming.md): new-session checklist, clean baseline, and environment quirks

## Core Docs

- [ARCHITECTURE.md](ARCHITECTURE.md): runtime layers, server design, graph pipeline, solver flow, and concurrency model
- [DEVELOPMENT.md](DEVELOPMENT.md): setup, local workflows, grammar management, and release flow
- [TESTING.md](TESTING.md): test structure, focused runs, and release verification
- [CODING-GUIDELINES.md](CODING-GUIDELINES.md): Crystal and porting conventions
- [PR-WORKFLOW.md](PR-WORKFLOW.md): pull-request expectations and review checklist
- [RELEASES.md](RELEASES.md): release preparation, tags, and published artifacts
- [adding_additional_language.md](adding_additional_language.md): extending grammar and discovery support

## Reference Material

- [../plans/parity.md](../plans/parity.md): curated parity roadmap
- [../plans/porting-module.md](../plans/porting-module.md): staged extraction of the deterministic porting engine
- [../plans/design/porting-module.md](../plans/design/porting-module.md): proposed module boundary, discovery extensions, ledger commands and verification evidence
- [../plans/inventory/](../plans/inventory/): source, test, and port inventory artifacts
- [../shards_issues/](../shards_issues/): upstream shard and dependency issue notes
- [chiasmus-snapshot-code-flow.md](chiasmus-snapshot-code-flow.md): graph snapshot/save/diff call flow
- [snapshot-performance-analysis.md](snapshot-performance-analysis.md): snapshot write-path measurements
- [crig-graph-analysis.md](crig-graph-analysis.md): graph analysis through the Crig boundary
- [parity-rule-data.md](parity-rule-data.md): conversion-rule data used by the inventory tooling
- [PORTING-CLI.md](PORTING-CLI.md): standalone configured porting commands and guarded workflow
- [PORTING-PACKAGE.md](PORTING-PACKAGE.md): independent source-package export, Shards installation and optional profiles
- [swi_prolog/README.md](swi_prolog/README.md): SWI-Prolog reference notes used during integration work

## Useful Entry Points In The Codebase

- `src/chiasmus.cr`: shared CLI/runtime entry
- `src/chiasmus_cli.cr`: MCP server executable
- `src/chiasmus/llm/types.cr`: provider and model resolution
- `src/chiasmus/server_factory.cr`: environment-backed server construction
- `src/chiasmus/mcp_server/server.cr`: tool registration, healthcheck, and transport wiring
- `src/chiasmus/review.cr`: review-plan builder
- `src/chiasmus/graph/`: parsing, extraction, graph algorithms
- `src/chiasmus/formalize/`: template-driven formalization flow
- `src/chiasmus/search/`: semantic-search indexing and retrieval

## Binaries

- [CLI-BINARIES.md](CLI-BINARIES.md): every executable — purpose, synopsis, options, exit codes
- `chiasmus`: MCP server (stdio / streamable HTTP)
- `chiasmus-agent`: interactive graph-aware formal-solving CLI
- `chiasmus-grammar`: tree-sitter grammar manager
- `chiasmus-discover`: declaration enumeration for parity manifests
- `chiasmus-facts`: layer-A Prolog fact extraction
- `chiasmus-parity`: curated-ledger parity report + reconciliation/diff formats
- `chiasmus-plan`: port planner over source facts
- `chiasmus-complete`: completion gate over the curated ledger
- `chiasmus-porting`: standalone inventory, extraction and evidence-checked workflow
