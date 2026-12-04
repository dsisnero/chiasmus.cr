# P86: Ruby facts and parity evidence repair

Status: complete; committed atomically with the P86 implementation and specs.

The lrama.cr report reproduced cached Chiasmus v0.3.4 scanning 182 Ruby files
without definition facts. Graph extraction lacked a Ruby walker and fell through
to handlers for different AST node types. Ruby classes, modules, instance and
singleton methods now produce graph definitions with full declaration spans.
The extraction cache version changes from 6 to 7 so persisted empty results are
recomputed. Native discovery IDs and kinds remain unchanged.

## Scope and evidence

- Fresh facts extraction over `../lrama.cr/lrama` produces 1,160 definitions.
  All 1,140 native discovery declaration IDs are present without renaming.
  The additional 20 IDs are setter/operator methods, which the discovery queries
  do not capture. This does not regenerate or expand the downstream ledger.
- Reconciliation against `../lrama.cr/src` produces 396 matched, 531 ambiguous,
  and 233 unmapped source rows. These are structural observations, not behavioral
  signoff. Ruby typed sidecars, calls, imports, and exports are outside this fix.
- An old CLI wrote an empty Ruby extraction cache; the fixed CLI recomputed two
  fixture definitions from the same cache, then returned identical facts on reuse.
- The installed canonical Crystal Forge Ruby curated set omitted `interface`,
  dropping all 195 native module declarations. Commit `57c8615` in
  `/Users/dominic/.agents/skills/crystal_forge` adds that kind alongside all
  historical Ruby kinds and a passing filter regression. The kind audit now
  retains all 1,140 declarations (3 kinds), ignoring 3,237 auxiliary rows.
- `chiasmus-complete --query status` returns `no_evidence` and exit 2 when neither
  complete nor incomplete items exist. Reachability and inventory ID scope are
  unchanged. List queries retain their existing success semantics.
- Empty maps summaries include `evidence=no_source_definitions`. Parity bundle
  cache version 2 invalidates previously cached empty summaries.

## Inventory and downstream policy

These CLIs are local extensions; no TypeScript inventory rows change. No parser
migration or regex vocabulary/scope/ID changes were made. The three lrama Ruby
TSVs retain their pre-repair SHA-256 values:

| Manifest | SHA-256 |
|---|---|
| ruby_port_inventory.tsv | 9b92f7cf143f341e22fd290b466252a61ba5de9c257e9d005847f324f95daa23 |
| ruby_source_parity.tsv | ccbb6be44a292b11fa5cb61beb42195bbc8d610594e9db15da60381106c654bf |
| ruby_test_parity.tsv | 84e35f09aa57d166b47754f3e399ff1ca4fa8eb7cfd30eb13af5afd6cbee3375 |

## Gates

Baseline lint passed. Baseline tests ran 1,647 examples with zero failures and
two errors: the completion fixture required retired `plan_with_chiasmus.sh` from
the installed parity skill. The fixture now uses local CLI generation
while retaining artifact comparisons and concurrent process checks. Its focused
42-example suite passes and evaluates 377 incomplete rows, rather than passing
on empty evidence. An existing unsupported-file test now uses `.unknown` because
Ruby is supported. Cached CLI regression calls copy their argument arrays because
Crystal OptionParser consumes them in place.

Focused Ruby facts tests passed (4 examples); native Ruby/Rust discovery CLI
contracts passed (5 examples). Each defect regression was observed failing before
its fix. TypeScript inventory (867), source (867) and test (1,603) drift checks
pass with `PARITY_DISCOVERY_BACKEND=chiasmus-tree-sitter`. The active roadmap was
split to meet the installed skill's 200-line/16KB gate; historical phase content
is preserved in [parity-history.md](parity-history.md).

Final gates on 2026-12-01: `make lint` (169 files, 0 failures), `make test`
(1,653 examples, 0 failures/errors/pending), and `crystal build --no-codegen
src/chiasmus.cr` pass. The full test run used permission for existing localhost
HTTP fixtures. All three TypeScript parity gates pass. Existing cached v0.3.4
release binaries remain unchanged. The source repair is included in v0.3.5
release preparation. Tagged builds, archive smoke tests, and publication are
tracked in the [parity plan](parity.md). Native tree-sitter RSpec discovery remains
unsupported. Keep the downstream RSpec inventory on regex discovery.

Release preparation on 2026-12-03 passes `make lint` (169 files), `make test`
(1,653 examples, zero failures/errors/pending), no-codegen server build, and
11 workflow / 10 manifest / 16 archive smoke unit tests. The release manifest
now advertises extraction-cache schema 7. Packaged Ruby smoke checks module,
class, instance method and singleton method definitions and full spans; it
rejects the old cached v0.3.4 binary and passes the patched local binary.

Release verification on 2026-12-03: [v0.3.5](https://github.com/dsisnero/chiasmus.cr/releases/tag/v0.3.5)
is published from `ff7e0ca`; Linux, macOS and Windows archive smoke checks and
publication passed in [run 47183619418](https://github.com/dsisnero/chiasmus.cr/actions/runs/47183619418).
This closes the release prerequisite. Native RSpec work now follows M1–M3 in
[the porting module roadmap](porting-module.md), with regex inventories retained
until an explicit migration.
