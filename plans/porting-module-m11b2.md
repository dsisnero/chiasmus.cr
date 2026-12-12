# M11b2 handoff: standalone parser lifecycle and configuration

**Status: complete (2026-12-12).** Read [parity.md](parity.md), [M11b](porting-module-m11b.md)
and the completed backend decisions before implementation.

## Deliverable and required audit

Expose the reusable parser/language lifecycle independently of Chiasmus graph
adapters and user-global configuration. Reuse M11a native discovery and the
existing external grammar runtime rather than creating a second parser pipeline.
M11b1's opaque persistent cache does not close this parser dependency boundary.

Before coding, audit `graph/parser{,_service,_environment,_language_resolver}.cr`,
`AdapterRegistry` and the external manager's lifetime contracts. Decide the
smallest complete capability, split feature-sized deliveries if necessary and
update the live roadmap before source edits.

## Ordered checklist

1. Run baseline gates and capture extension/logical/grammar resolution, error and
   timeout details, grammar selection and native/borrowed-tree behavior.
2. Supply explicit portable language/provider registration and grammar/config
   inputs. Keep existing hosted defaults and entrypoints compatible; standalone
   use must not import graph types/adapters or implicitly create user config.
3. Move shared service behavior once with synchronized lifecycle ownership and
   asynchronous typed results. Preserve request coalescing, parser/tree ownership,
   unsupported capabilities and bounded execution.
4. Characterize waiter completion during setup failure, cancellation, clear-cache,
   shutdown and restart with deterministic barriers. The audit found shutdown
   clears pending-request collections: test terminal delivery and ownership
   before choosing how to extract or repair that behavior. Keep any prerequisite
   repair separately committed and avoid silently losing callers.
5. Verify extension precedence for external registry, hosted adapters and Scheme/
   Racket/Common Lisp compatibility. New namespace ownership must preserve cache
   identities and configured provider/grammar invalidation.
6. Build independent minimal consumers with only declared optional native shards;
   reject application/undeclared dependencies and keep the stdlib core intact.
7. Run full, portable, native/cache, build, Python and strict ref/parity gates;
   refresh docs and commit each completed feature atomically.

## Boundaries

Typed graph/facts/cache projections remain M11b3; general graph analysis stays
hosted. Standalone command/configuration and skill adoption remain M11c, release
M12. No vendor bump, live ledger or identity/parser/kind migration, global install
or untracked issue-note changes.

## Audited implementation sequence

Baseline passes lint 252 files, all 1,825 examples and strict inventory/ref 867,
source 867, tests 1,603 with cached native v0.3.5. Pre-change captures retain
extension order, logical/grammar pairs, Ruby parse/tree/borrowed discovery,
unsupported/missing/timeout error details and existing parser/provider identity.

1. Commit a prerequisite hosted lifecycle repair separately: detach and terminally
   cancel pending language waiters on clear/shutdown; prevent old loader success
   or failure from populating caches or removing/notifying fresh same-key waiters.
   Rotate parse-runner cache ownership and fence supported-list cache publication.
   Already-admitted parse/support work may finish to its original caller but
   cannot republish into a new generation. Buffer terminal channels; a closed
   abandoned waiter cannot break sibling delivery. Async setup exceptions become
   typed failures while direct init/sync parse retain existing exceptions and
   serialized initialization semantics. Use deterministic collaborator barriers.
2. Move the repaired service once into an optional parser backend with explicit
   language bindings, prebuilt grammar directory and native ownership. Hosted
   resolver/environment/gateway preserve adapter precedence, manager/XDG defaults
   and compatibility entrypoints. Standalone defaults never search global grammar
   state, auto-download or create user configuration. Reuse pinned native loading
   and M11a borrowed-tree discovery rather than an alternate parser pipeline.

The external manager is process-global and initializes its cache root once;
constructing pretend independent managed instances cannot provide isolation.
A root-isolated offline prebuilt-grammar gateway uses explicit library paths;
managed setup remains a hosted or explicitly injected capability.

## Prerequisite repair evidence

The hosted lifecycle repair passes 24 focused parser/concurrency examples (six
new deterministic cases), lint 252 files, full 1,831 examples with zero failures/
errors/pending, server no-codegen and strict inventory/ref 867. Source/test
parity remain 867/1,603 with cached native v0.3.5. No assertions were weakened.
The pre-change probe reproduces old waiters timing out and a fresh waiter/cache
receiving the old resolver's result after both clear and shutdown. The repair
keeps synchronous setup/parse exceptions, gives asynchronous setup failures typed
results and permits already-admitted parse/support work to finish only for its
original caller/cache ownership.

[Parser decisions](design/porting-parser-m11b2.md) record the repair semantics and
implemented explicit standalone boundary. Repair commit `f03e408` precedes the
completed and verified move below.

## Completed backend and evidence

`require "porting/parser"` exposes per-service explicit language registrations,
prebuilt grammar directories and the repaired service. Hosted subclasses retain
manager/XDG/adapter defaults while artifact/outcome/builder/runner values are
shared aliases. Invalid normalized registrations fail explicitly; configuration
and cache/list getters are defensive snapshots. Standalone construction neither
searches global grammar state nor installs grammars or writes user configuration.

Final gates pass: lint 255 files; full 1,833 examples with zero failures/errors/
pending; 52 focused parser/lifecycle/concurrency/adapter/parallel examples;
core standalone 97 examples and two rejection tests; native, extraction-cache
and parser isolated consumers with two rejection tests each; server no-codegen;
46 Python checks; strict inventory/ref 867, source 867, test 1,603 with cached
native v0.3.5. Exact pre/post hosted extension, alias/precedence, native tree/IDs
and unsupported/missing/timeout details match. No assertions were weakened.

`make verify-porting-repo` parses real `src/porting/naming.cr` with no syntax
errors, discovers 45 declarations from the borrowed tree, reads all 867 inventory
rows, proves cold/warm temporary caching and checks the ledger hash unchanged.
This is repeatable local API verification; the unified CLI remains M11c.

Two service refs/names move to the shared implementation; IDs/kinds/status and
divergence policy stay unchanged. M11a discovery's separate grammar/query cache
is unchanged: alternate per-profile discovery/facts integration belongs to
[M11b3](porting-module-m11b3.md), which is next. M11b/M11 remain incomplete.
