# M1: standalone porting boundary

**Status:** complete, 2026-12-03; committed with the implementation and checks.
Parent roadmap: [porting module extraction](porting-module.md).

## Implemented boundary

`src/porting.cr` loads two useful existing components:

- `Porting::Naming` in `src/porting/naming.cr`: existing token, qualified-name,
  owner and simple-name normalization.
- `Porting::Rules` in `src/porting/reconciliation/rules.cr`: existing YAML rule
  records (`Rename`, `Consolidate`, `Side`, `RuleSet`) and `Normalizer`.

The implementations moved rather than being copied. The duplicate naming
implementation formerly embedded in `src/chiasmus/parity.cr` is removed.
Old `src/chiasmus/parity/naming.cr` and `rules.cr` require the new code and expose
module aliases, including the same nested rule/config/enum types.

Canonical Crystal reflection/debug type names now use `Porting::Rules`; legacy
constants alias those exact types. YAML field serialization, unknown YAML field
round-trips, matching rules and public CLI/projection contracts remain unchanged.
No ledger mutation, verified completion, provider registry or RSpec API is added.

This is a local extension. No curated TypeScript rows reference the moved naming
or rule files/symbols, so no inventory rows need rewriting. Upstream source/test
manifests, parser mode, kind vocabulary and existing input identities are intact.

## Independent consumer and enforced dependency check

`make test-porting` runs:

1. Python regressions proving rejected transitive foreign imports and rejected
   compiled `Chiasmus`, `Crig` and `MCP` namespaces.
2. `scripts/verify_porting_boundary.py`, which creates a fresh project containing
   only `src/porting.cr`, its source tree and a checked-in consumer fixture.
   It discards ambient Crystal source paths/options, sets lookup to the copied
   module plus compiler-discovered stdlib, then compiles and runs the consumer.
3. The independent `spec/porting` examples, requiring stdlib `spec` and the new
   entrypoint rather than the application spec helper.

The consumer has no `lib/` or Chiasmus source tree. Its compile-time guard rejects
application namespaces; runtime assertions exercise YAML metadata round-tripping,
normalization, rename precedence and consolidation. This core uses stdlib
`set`/`yaml`, including YAML's native libyaml dependency, without installed shards.
Linux/macOS CI invokes this gate before installing application shards.

## Characterization evidence

- Four new standalone naming/rules specs failed while `src/porting.cr` was absent
  and passed after extraction.
- Boundary namespace regressions were observed failing before the compile-time
  guard, then passing with it. The caller-search-path case proves isolation
  through a transitive `require`, not just a source-text import check.
- `spec/chiasmus/porting_compatibility_spec.cr` passes new rule records and enum
  types through legacy aliases, checks unknown YAML metadata, stable source/target
  IDs, exact mapping TSV, and legacy incomplete status/exit for an untested symbol.
  Expected CLI output was verified against pre-change installed binaries.
- Existing naming, rules, mapping, identity, completion and CLI assertions remain
  in place; no prior expectations were weakened.

## Gate record

Baseline: lint 169 files; 1,653 examples, zero failures/errors/pending.
Final gates: lint 172 files; 1,658 examples, zero failures/errors/pending;
no-codegen server build; standalone boundary regressions/consumer plus four
standalone specs; release workflow contract (11 tests) all pass.
Strict inventory/ref validation passes for all 867 items, plus source parity 867
and test parity 1,603, using the canonical skill and cached native v0.3.4 backend.
This checks the existing vocabulary; it does not migrate downstream parsers.

The initial full rerun exhausted the system temporary volume. Relocating runtime
temporary projects inside the checkout's ignored `.crystal-cache` directory also
invalidated scanner/repository-isolation expectations. The ordinary SSD temporary
directory then exposed exFAT permission and AppleDouble behavior in three existing
tests. The passing final run uses a disposable APFS image on the SSD, mounted
outside Git/ignored directories, with compiler caches in the workspace. No tests
or assertions were weakened. The temporary image is detached after verification.

## Next

Implement M2 from the parent roadmap:
the shared discovery context/coordinator, explicit outcomes and provider contract.
M3 then implements static RSpec support. Transactional `update_id`, verification
and guarded `complete(id)` remain later phases.
