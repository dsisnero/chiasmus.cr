# M11b2 handoff: standalone parser lifecycle and configuration

**Status: not started.** Read [parity.md](parity.md), [M11b](porting-module-m11b.md)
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
