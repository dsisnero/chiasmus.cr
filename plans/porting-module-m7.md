# M7: executed verification and evidence

**Status: complete in this feature commit, 2026-12-10.** Follow [parity.md](parity.md) for the current gate and
commit state. M6's [transaction decisions](design/porting-transactions-m6.md)
describe the ordinary edit API; its receipts are not verification evidence.
The [module design](design/porting-module.md#completion-is-an-executable-policy)
and [roadmap](porting-module.md) own the verification and later completion scope.
The [M7 decisions](design/porting-verification-m7.md) record the implemented
execution, collection, snapshot and sidecar-storage contract. Resume with
[the M8 handoff](porting-module-m8.md).

## Concrete deliverable

Implement explicitly configured verification profiles, a bounded execution
adapter and immutable, provenance-bearing verification receipts. Tests/spec-path
references, structural matches, imported `ported` claims and ordinary update
receipts cannot satisfy executed verification. M8 owns `check` and guarded
`complete`; do not add a `ported` transition in M7.

## Ordered checklist

1. Read the current portable project contracts and optional SQLite adapter,
   plus reconciliation's strict diagnostics. Preserve the stdlib-only core and
   all legacy CLI/bundle fixtures. Run the repo's required baseline gates.
2. Specify typed profiles and outcomes before execution: selected checks/tests,
   explicit project roots, argument vectors, environment policy, timeouts,
   output bounds and concurrency limits. Reading/discovering a project must
   never execute a command. Do not infer commands from imported ledger text.
3. Bind a verification request to the exact identity, project revision,
   baseline, selected source/target/test/configuration contents and tool/profile
   versions. Define deterministic digest encodings and missing-input outcomes.
4. Implement a separately selected runner with bounded work and concurrent
   stdout/stderr draining, explicit process lifetime and typed start, timeout,
   execution and collection failures. An exit code of zero alone cannot prove
   that relevant tests were collected and run. Treat unknown collection as
   missing evidence; an empty test run is not passing verification evidence.
5. Record the actual invocation, selection, tool versions, results and digests
   in immutable receipts. Define persistence and freshness checks before
   adopting receipts as evidence, including source, target, tests, profile,
   tool and concurrent ledger changes. Make any store format/version change
   explicit; never silently migrate an M6 store or the curated TSV.
6. Characterize success, failure, zero/unknown collection, stale inputs,
   cancellation/timeout, output pressure, concurrent requests and restart.
   Use fixture executables and barriers rather than network services or
   timing-only sleeps. Ordinary patches must still be unable to fabricate
   verification evidence, skip/divergence decisions or completion receipts.
7. Run the required full, standalone, native-adapter, Python and strict parity
   gates, refresh the live handoff and commit the complete feature atomically.

## Boundaries to preserve

- Existing TypeScript manifests and the curated TSV stay authoritative. This
  module work is a local extension, with no TypeScript row or parser migration.
- `require "porting"` must not acquire DB/SQLite, Chiasmus, Crig, MCP or solver
  dependencies. The optional native store remains separately required.
- M6 exact-ID writes, project-wide revision checks, retry digests and atomic
  row/history/receipt recovery stay intact. Verification is not ordinary editing.
- Legacy structural completion and recorded status remain readable claims.
  M8 will define the transactional evidence-checked completion transition.
- Do not bundle a release, skill installation or downstream adoption into M7.
- `issues/chiasmus-1.md` is user working material; leave it untouched and unstaged.

## Implementation and evidence

`Porting::Verification::Verifier` consumes an explicit project reader, runner,
receipt store and staging work directory. The portable entrypoint adds typed
profiles, input/tool fingerprints, strict collection, immutable receipts and
read-only freshness. `verify` addresses an exact ID/revision and selected check
IDs, stages declared inputs, runs configured commands and checks staged/live
inputs afterward. Neither verification nor freshness changes recorded status.

`require "porting/verification/process"` separately selects the native
process-group runner: literal argv, cleared public environment, bounded
concurrency and output, timeout, queued/running cancellation, group termination
and bounded drain cleanup. The backend supports macOS 10.15+ and glibc Linux
2.29+; unsupported platforms return an explicit outcome. Runtime tests ran on
macOS; the x86_64 Linux native branch passes a semantic compile only.

`require "porting/verification/sqlite"` selects an immutable receipt sidecar,
bound to a project identity under its own schema version 1. M6 ledger schema 1
is unchanged. Shared SQLite connection/durability helpers remain one
implementation; M6 recovery behavior is preserved. The sidecar atomically stores
full receipt JSON under its digest, validates consistency and survives restart.

Collection must report exact requested selection IDs with positive execution,
consistent counts, all executed tests passing and none skipped. Exit-zero,
unknown/empty/malformed collection and imported success flags cannot substitute
for this contract. Profiles and collectors are trusted configuration. Literal
host-path arguments, externally updated tool binaries and detached process
groups have the limits documented in [the decisions](design/porting-verification-m7.md).
This runner is not a hostile-code sandbox or a universal equivalence proof.

Final gates pass: lint 204 files; full suite 1,778 examples with no failures,
errors or pending; 72 standalone examples plus isolated consumer and two
negative dependency tests; nine native SQLite examples on normal temporary
storage and the external SSD outside the checkout; server no-codegen; 46 Python
checks; strict inventory/ref 867, source 867 and tests 1,603 with native cached
v0.3.5; diff/roadmap checks. Existing localhost fixtures require the full suite
to run outside the sandbox. No assertions were weakened, and all existing
reconciliation/bundle and M6 transaction/recovery tests pass.

The new specs cover actual command selection/environment/staging, bounded
stdout/stderr, invalid collection/configuration, startup and process lifetime,
active and queued cancellation, freshness after every declared input class,
ledger changes during execution, concurrent requests, durable receipt restart
and invalid/foreign/schema-mismatched records. Boundary fixtures now reject
optional spawn bindings and verification backends from the portable entrypoint.
This is a local extension: no TypeScript rows, live ledger, dependencies,
compiler floor, parser or identity schemes changed. M8 next adds read-only
assessment and transactional evidence-checked completion.
