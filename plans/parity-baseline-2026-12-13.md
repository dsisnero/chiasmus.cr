# Historical Chiasmus gate snapshot — 2026-12-13

This preserves the pre-Ruby-coverage gate narrative from the live plan.
Current status is in [the parity plan](parity.md).

**Baseline gates (2026-12-13, M12b):** `make lint` passes (270 files); `make test` passes
(1,833 examples, 0 failures/errors/pending); no-codegen server build passes.
`make test-porting` passes the isolated consumer, dependency rejection tests and
97 standalone specs; the optional native gate passes two rejection tests and
an isolated consumer with exact native/regex/failure outputs and 19 signatures.
The optional cache gate passes two rejection tests, legacy schema/raw-row replay,
input/directory capture, concurrent writers, lease/shutdown and contention checks.
The optional parser gate passes two rejection tests, isolated configurations and
reset/timeout/ownership checks. The typed gate passes two rejection tests and
four-language JSONL/facts/surfaces/cache/isolation checks. Real-repo smoke finds
45 native items, 7 typed declarations, 5 surfaces, 19 declaration-fact rows and
867 ledger rows, proves cold/warm caching and leaves source/ledger unchanged.
All 13 planner artifacts and seven pre/post discovery CLI cases remain byte-identical. Twenty-six SQLite adapter specs pass on normal local temporary
storage and the external SSD, including independent writers, pre/post-COMMIT
process aborts, receipt restart, guarded completion and reviewed baseline migration. The native process backend
runs on macOS; its Linux branch passes a semantic compile. Strict inventory/ref validation passes (867 items), plus
source parity 867 and test parity 1,603 with `chiasmus-tree-sitter` (cached v0.3.5).
Python comparison/release tests (46) and existing bundle/cache fixtures pass.
Package export/workflow contracts add 14 passing tests (60 combined), plus actionlint.
Real Shards path and cold/offline local-Git installs pass; installed optional
profiles pass backend/CLI fixtures and all 123 standalone/storage specs. Local
optional installs use explicit path overrides; CI resolves pinned profiles online.
The platform/floor matrix is authored and validated, not remotely executed.
The independent CLI gate passes five build variants, two rejection probes, strict
scopes/Ruby RSpec, typed cache replay and the actual fixture workflow. Both repo
smokes pass. Crystal Forge `89597f1` passes 44 Python tests, existing Ruby suites
(24 runs/191 assertions) and the actual CLI workflow through a separate complete
manifest-verified local bundle; no immutable release cache was replaced.
The full suite uses normal system temporary storage; it requires localhost
fixture binding outside the sandbox. No assertions were weakened.
No TypeScript inventory rows, parser choice, dependency manifest or identity scheme changed.
Configured-only Ruby selector ordering is corrected; legacy queries remain unchanged.
[v0.3.5](https://github.com/dsisnero/chiasmus.cr/releases/tag/v0.3.5) is published
([archive workflow](https://github.com/dsisnero/chiasmus.cr/actions/runs/47183619418)).
It fixes Ruby facts; the new RSpec provider is local and awaits release. Existing pinned
or offline v0.3.4 caches need an explicit toolchain update.
