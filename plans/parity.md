# Chiasmus Crystal Parity Plan

## Where we are

**Current focus:** P86 complete: Ruby definition facts, native Ruby/Rust kind
contracts, and explicit no-evidence completion. The [repair record](ruby-tooling-repair.md)
contains scope, cache migration and lrama reproduction evidence. No parser migration
or downstream regex ledger changes occurred.

**Gates (2026-12-01):** `make lint` passes (169 files); `make test` passes
(1,653 examples, 0 failures/errors/pending); `crystal build --no-codegen
src/chiasmus.cr` passes. TypeScript inventory 867, source parity 867 and test parity
1,603 pass with `PARITY_DISCOVERY_BACKEND=chiasmus-tree-sitter`. Local socket tests
need an execution context that permits binding localhost. Cached release v0.3.4
binaries are unchanged; rebuild or update the toolchain to consume the source fix.

**Next up** (take the first unchecked item):

1. [ ] Port upstream's lazy embedding-dimension discovery (`tryDimension` in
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
  On 2026-12-01 all three TypeScript gates passed using cached Chiasmus `v0.3.4`.
  The canonical Crystal Forge Ruby kind fix is local commit `57c8615`; release
  toolchain caches are immutable and were not replaced.
- `bin/chiasmus` is a local artifact, not a supported release binary: after a
  SWI-Prolog upgrade it fails to load (`libswipl.10.dylib` vs an installed
  `swi-prolog 11`). Run `make build` before using it for end-to-end checks.
- The skill library at `~/.config/chiasmus/skill_templates.json` is user state:
  a locally crafted template changes `chiasmus_skills` counts. Specs that count
  templates construct the server with an isolated `chiasmus_home` (P85).
- `plans/inventory/*.metadata.json` is machine-local (absolute discovery paths)
  and gitignored; only the TSVs are tracked.

## Current inventory and implementation status

P85 reconciled the TypeScript source ledger at `e3e8aa5` (upstream `0.1.40`):
867 source declarations and 1,603 tests. The curated ledger and generated
manifests remain in [inventory/](inventory/). Crig and crolog substitutions remain
intentional divergences recorded per row. Discovery, facts, reconciliation and
completion CLIs are local extensions and do not add TypeScript inventory rows.

## Completed tooling repair (P86)

The lrama.cr report identifies empty Ruby definition facts from cached v0.3.4,
a downstream curated Ruby filter dropping native `interface` declarations, and
vacuous completion on zero applicable items. Preserve the downstream regex
vocabulary, scope, and IDs; parser migration requires separate review.

Implementation detail and verification are recorded in
[the completed Ruby tooling repair](ruby-tooling-repair.md). Next work is the
embedding-dimension item above, starting in `src/chiasmus/search/engine.cr`.

## Completed phases and reference material

[Preserved phase history, inventory checkpoints, feature matrices, and grammar
coverage](parity-history.md) contains the completed P0–P85 evidence and older
inventory snapshots. It is historical; use this handoff and the curated ledger
for current state. No completed phase was rewritten during the split.
