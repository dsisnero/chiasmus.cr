# Chiasmus Crystal Parity Plan

## Where we are

**Current focus:** the [porting module roadmap](porting-module.md) and
[design](design/porting-module.md) are recorded; implementation has not started.
Build a standalone-capable `Porting` module under `src/porting/`, with extensible
test discovery and deterministic ledger/verification/completion APIs. Next work
is M1, the dependency boundary and contract fixtures, in `plans/porting-module.md`.
Keep downstream regex inventories active until a reviewed parser migration.

**Gates (2026-12-03):** `make lint` passes (169 files); `make test` passes
(1,653 examples, 0 failures/errors/pending); `crystal build --no-codegen
src/chiasmus.cr` passes. TypeScript inventory 867, source parity 867 and test parity
1,603 pass with `PARITY_DISCOVERY_BACKEND=chiasmus-tree-sitter`. Local socket tests
need an execution context that permits binding localhost. Release contracts pass
(11 workflow, 10 manifest, 16 smoke tests); packaged schema matches cache v7.
The Ruby archive smoke rejects v0.3.4 and passes the patched local binary.
[v0.3.5](https://github.com/dsisnero/chiasmus.cr/releases/tag/v0.3.5) is published:
Linux, macOS and Windows archive jobs and publication passed in
[run 47183619418](https://github.com/dsisnero/chiasmus.cr/actions/runs/47183619418).
That release fixes Ruby facts; native RSpec discovery remains unsupported.
Existing pinned/offline v0.3.4 caches need an explicit toolchain update.
Planning changes below are documentation only; runtime gates describe `ff7e0ca`.

**Next up** (take the first unchecked item):

1. [ ] Implement M1 from [the module roadmap](porting-module.md): independently
   compilable contracts/leaf logic, dependency checks and compatibility fixtures.
2. [ ] Continue M2/M3 there: one discovery augmentation coordinator, then an RSpec
   static provider with an ID-by-ID regex comparison. Parser migration and runtime
   example collection remain separate decisions. M4–M12 cover the remaining engine.
3. [ ] Port upstream's lazy embedding-dimension discovery (`tryDimension` in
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
  The canonical Crystal Forge Ruby kind fix shipped in `v1.13.1` (`57c8615`).
  Skill and binary toolchain versions are distinct; published caches are immutable.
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
[the completed Ruby tooling repair](ruby-tooling-repair.md). The active
[module roadmap](porting-module.md) owns the next porting/discovery work;
embedding-dimension discovery remains a separate Chiasmus backlog item.

## Porting module separation (planning complete; implementation pending)

[Roadmap and phase gates](porting-module.md) cover discovery/framework providers,
identity, ledgers, reconciliation, verification, completion, planning, skill
adoption and eventual shard extraction. [Design and ownership map](design/porting-module.md)
define the one-way dependency boundary and proposed `update_id` / `complete`
semantics. No source code, IDs, inventory rows or parser choices changed.

## Completed phases and reference material

[Preserved phase history, inventory checkpoints, feature matrices, and grammar
coverage](parity-history.md) contains the completed P0–P85 evidence and older
inventory snapshots. It is historical; use this handoff and the curated ledger
for current state. No completed phase was rewritten during the split.
