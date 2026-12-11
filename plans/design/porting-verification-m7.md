# M7 verification decisions

**Status:** complete, 2026-12-10. The [M7 checkpoint](../porting-module-m7.md)
owns signoff. M8 will add assessment and guarded completion; M7 does not assign
`ported` or reinterpret imported claims as newly executed evidence.

## Explicit verification

Verification uses an explicitly configured service with a project reader,
execution runner and receipt store. Profiles identify the source and target
roots, declared input closure, checks, test selections, executable/tool version,
literal arguments, public environment, working directory, timeout and output
bounds. Reading a project or constructing a profile does not execute commands.
Ledger notes and reference strings are never interpreted as commands.

The declared closure includes source, implementation, test and configuration
files. When exact dependencies are unknown, the profile must conservatively
declare the relevant workspace inputs. Missing required files fail before
execution. The service captures file bytes into private staging roots and runs
the configured command against those captured inputs. Receipts describe that
snapshot rather than assuming a changing live checkout was stable.

Requests address an exact inventory ID and project revision. Fingerprints bind
the baseline, captured contents, selected checks/tests, profile schema and
version, declared tool version and executable contents, runner identity and
relevant explicit configuration. Profile/environment data intended for receipts
must be non-secret. The process environment is cleared and rebuilt from declared
values; ambient credentials and shell configuration do not become inputs.

## Execution and collection

The process runner is separately required. It uses direct executable/argument
vectors, concurrent bounded stdout/stderr capture, a finite execution budget,
cancellation and a concurrency limit. Its supported native backend establishes
a process group before the tool starts so cancellation and timeout can terminate
descendants retaining output pipes. Unsupported platform capabilities return
an explicit outcome rather than falling back to weaker cleanup.

A successful exit is insufficient. The configured collection contract is a
strict versioned JSON report of actual selected test IDs and collected,
executed, passed and skipped counts. The engine checks exact selection binding,
consistent counts and positive execution. Missing collection is unknown;
malformed/mismatched/truncated collection is invalid; zero execution is empty.
None produces passing execution evidence. Failed startup, nonzero execution,
timeout and cancellation remain distinct results.

For example, stdout from the trusted collector can be:

```json
{"version":1,"tests":[{"id":"focused-case","collected":1,"executed":1,"passed":1,"skipped":0}]}
```

Diagnostics belong on stderr. A record is required for every requested
selection, with no extra IDs or duplicate/unknown fields. Counts are
nonnegative, `executed <= collected`, `passed <= executed` and
`skipped == collected - executed`. Passing evidence requires positive execution,
all executed tests passing and no skipped tests. Selection granularity is
recorded as case, file or suite; the collector owns the meaning of each exact
selection ID and may aggregate parameterized cases under one ID.

The profile and its runner/report producer are trusted configuration. A passing
receipt establishes the declared checks on the captured inputs, rather than
universal behavior equivalence. Imported status and references remain separate
claims; ordinary M6 edits cannot manufacture executed verification receipts.

The optional process backend supports macOS 10.15+ and glibc Linux 2.29+ using
`posix_spawn`, `SETPGROUP` and `posix_spawn_file_actions_addchdir_np`. Windows,
musl and Android execution return `Unsupported`; the portable contracts remain
available. macOS runtime behavior is tested here; the Linux branch additionally
passes an x86_64 Linux-target semantic compile, not a Linux runtime test.
Runner fingerprints bind backend/policy version, platform, architecture,
concurrency and cleanup allowance. Commands have a finite execution budget
and a one-second cleanup allowance; cancellation also applies while queued.

This backend executes trusted local commands; it is not an operating-system
sandbox. Literal arguments may intentionally refer to external host paths, and
a command can detach from its process group. Profiles must declare relevant
workspace dependencies and select tools with an appropriate environment.
Executable contents and modes are observed before and after execution; this
detects ordinary changes but does not kernel-pin executable bytes against an
adversarial replacement-and-restore race. Captured workspace bytes are staged
and rechecked separately. Changes to captured files invalidate the run; checks
should put generated outputs outside their declared input closure.

## Receipts, persistence and freshness

Receipts retain actual invocations and selections, bounded output, outcomes,
counts and input/tool/profile/result fingerprints. Collections are defensively
copied. The portable API does not acquire a DB dependency.

Durable receipts use a separately selected, versioned SQLite sidecar bound to
the project identity. M6 project databases stay at schema version 1. Opening
the evidence store must not silently create, migrate or rewrite the project
store or curated TSV. Receipt publication is atomic and immutable; restart
reads the same stored evidence.

Freshness is a read-only comparison against current project identity/revision,
baseline, relevant source/target/test/configuration bytes, profile and tool
inputs. The service checks for changes during a run as well. M8 must recheck
freshness when consuming evidence; a receipt is not a promise that files will
remain unchanged after verification returns.

`Receipt#evidence?` describes only the explicitly selected checks in that
receipt. It does not imply that every check in the profile was selected. M8 must
validate required selection coverage and policy as well as current freshness.
Stored result status and collection are recomputed from execution records,
rather than trusting independently serialized success flags. Malformed captured
base64, capture limits, hashes, versions and foreign project bindings fail
validation. Stdout/stderr samples are base64-encoded so arbitrary process bytes
can round-trip without invalid UTF-8 JSON.

## Library entrypoints

`require "porting"` includes portable profiles, outcomes, the verifier and the
explicitly ephemeral `MemoryReceiptStore`. It does not import the process
backend, spawn bindings or SQLite. Native execution requires
`require "porting/verification/process"`; persistence requires
`require "porting/verification/sqlite"`.

Construct `Profile` from explicit `Input`, `Check`, `Tool`, `Argument` and
`Selection` values. Directory inputs conservatively include every regular file
below them. Empty inputs, symlink traversal and nonregular files fail preflight.
Source, target and test inputs must be declared; configuration files can be
declared when applicable. Source/target input paths are normalized relative
paths; roots, executable and staging work directory are absolute.

`Argument.new(value)` is literal. `Argument.new(path, Root::Source)` or
`Root::Target` resolves inside the staged root. Each check chooses an explicit
working root/path. The staging directory must sit outside both declared roots.

`SQLiteReceiptStore.seed(directory, project_id)` claims a new explicit sidecar
directory; `open(directory, project_id)` requires an existing initialized store.
The fixed filename is `verification.sqlite3`, with its own application ID and
schema version 1. Both return `Channel(Outcome(SQLiteReceiptStore))`. The store
uses DELETE journals, FULL synchronization and M6's bounded busy handling.
An immutable receipt is appended under its SHA-256 key in one SQLite write;
identical appends are idempotent. Fetch verifies content and record consistency.
Opening an M6 ledger as a receipt store fails without creating a sidecar there.

With an explicit `profile`, `runner`, `project` and `receipts`:

```crystal
service = Porting::Verification::Verifier.new(project, runner, receipts,
  work_directory: "/absolute/temporary-work")
revision = project.read.receive.value!.revision
receipt = service.verify("exact-id", profile, expected_revision: revision,
  check_ids: ["required-check"]).receive.value!
freshness = service.freshness(receipt.sha256, profile).receive.value!
```

`verify` returns a receipt for attempted executions, including unsuccessful
results; preflight/storage failures use typed `Outcome` failures. `freshness`
loads the authoritative stored receipt and executes no commands. It distinguishes
missing receipt, ledger, profile, tool and input changes, unavailable inputs and
fresh inputs. Neither method edits ledger status. Commands are run sequentially
within a verification request; a runner-wide semaphore bounds simultaneous
processes across overlapping requests.

## Evidence

Final gates pass: lint 204 files; full suite 1,778 examples with zero failures,
errors or pending; standalone 72 examples, isolated consumer and two negative
dependency tests; native SQLite 9 examples on normal local temporary storage
and a fresh external-SSD temporary directory outside the checkout; server
no-codegen build; 46 Python comparison/release tests; strict inventory/ref 867,
source 867 and tests 1,603 with cached v0.3.5 `chiasmus-tree-sitter`; roadmap and
diff checks. The full suite needs localhost access for its existing HTTP fixtures.

Characterization covers literal argv and cleared environment, immutable receipt
views, positive exact selections, zero/unknown/invalid/skipped/failed collection,
invalid profiles and enums, missing/empty/traversing/symlink inputs, bounded pipe
pressure, startup failure, timeout and descendant cleanup after normal exit,
running and queued cancellation, live edits and a ledger-change barrier during
execution. The queued-cancellation test also runs its command with a fresh
token to prove the readiness marker would be written if executed. Sidecar tests
cover concurrent requests, separate-process restart, schema rejection, project
binding and corrupted result/base64 rejection. All M6 recovery assertions remain.

This is a local extension with no TypeScript row, parser, live ledger or identity
migration. Resume with [M8 assessment and guarded completion](../porting-module-m8.md).
