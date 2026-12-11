# M7 handoff: executed verification and evidence

**Status: not started.** Follow [parity.md](parity.md) for the current gate and
commit state. M6's [transaction decisions](design/porting-transactions-m6.md)
describe the ordinary edit API; its receipts are not verification evidence.
The [module design](design/porting-module.md#completion-is-an-executable-policy)
and [roadmap](porting-module.md) own the verification and later completion scope.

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
