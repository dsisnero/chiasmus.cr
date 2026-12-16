# RSpec source-occurrence inventory

This is a local Porting extension; no TypeScript parity rows change.

## Problem and contract

The configured Ruby scan of `../lrama.cr/lrama` rejected the complete source
scope: the readiness probe recorded 142 name collisions plus dynamic-context,
interpolated-description and anonymous-example diagnostics. Distinct lexical
examples must remain separate inventory rows, without evaluating Ruby or claiming
that every runtime-generated example has been enumerated.

Configured discovery now uses RSpec provider version 2. It inventories each
recognized source occurrence, reserves literal names before generating collision
suffixes, retains source spans/owners/original descriptions, and preserves unique
literal IDs. Dynamic/anonymous and duplicate names receive byte-based identities.
Moving source bytes can change those identities; status migration requires review.
The default library provider and legacy discovery APIs retain version 1 behavior.

Only known runtime limitations in the source-mode RSpec provider may accompany a
successful scan. Parser failures, DSL aliases, identity collisions, unknown
provider diagnostics and unexplained partial reports still fail. Runtime coverage
is always uncertified. See the [CLI contract](../docs/PORTING-CLI.md#ruby-test-source-inventories).

## Reproduction and evidence

Use a version-1 config with `source_root` pointing to `lrama.cr/lrama`, a Ruby
registration/grammar, and native source scope `include_paths: ["."]` with no
exclusions. Run `bin/chiasmus-porting discover --config <config>`.

The complete scan covers 182 Ruby files and returns 5,192 declarations, including
604 distinct test source occurrences. All 60 dynamic-context, 54 dynamic-description,
10 anonymous-example and 3 dynamic-group diagnostics remain visible. Runtime
expansion is not performed; one declaration in a loop is one inventory row.

The sibling app was compiled against this checkout using a temporary dependency
lookup. `discover` returns the same 604 tests; `baseline --include-tests` preserves
all 604 in 1,744 canonical rows; `audit --include-tests` reports no missing/stale
rows or errors. Its full-backend suite passes 40 examples. The app shard pin and
all lrama ledgers, statuses and scope remain unchanged. Scratch probe outputs
are under the sibling app's ignored `temp/rspec-fix/`.

## Gates

- `make lint` passes.
- Provider/coordinator/cache/CLI regressions pass; the full suite includes the
  final fail-closed and static-coverage assertions.
- `make test-porting-cli` passes all five standalone build profiles and the
  fixture verification/completion/migration/planning workflow.
- `make test` passes: 1,859 examples, no failures/errors, one existing
  `DEEPSEEK_API_KEY`-dependent pending example.
- `make build-porting` passes; capabilities report `porting.cli-v1` with native,
  SQLite and process backends enabled.
