# M11 handoff: standalone backends and CLI/skill adoption

**Status: not started.** Read [parity.md](parity.md) first, then the
[module roadmap](porting-module.md) and the completed phase decisions.

## Concrete deliverable

Make the implemented porting workflow usable through explicit standalone
backends and command adapters. Preserve existing Chiasmus consumers and public
formats while moving shared extraction primitives once. Shard publication remains
M12; a standalone entrypoint that still requires the application cannot close M11.

## Ordered checklist

1. Run baseline gates and audit direct/transitive dependencies for discovery,
   parser/grammar lifecycle, extraction, facts projections and cache adapters.
   Identify a bounded backend seam; split this phase into feature-sized commits
   if that audit reveals independent delivery units. Update the live roadmap
   before implementing the first unit.
2. Capture existing native/cache/CLI output artifacts and failure semantics.
   Preserve identities, kinds, scope and static-framework behavior. Keep parser
   ownership, concurrent waiter coalescing and cache invalidation explicit.
3. Move neutral primitives into a portable optional backend once. Keep general
   Chiasmus graph analysis, MCP, LLMs, search and solvers hosted. Both applications
   consume the same implementation; do not copy parser/cache pipelines.
4. Expose implemented discovery, inventory, verification, completion, reviewed
   migration and planning capabilities through a standalone command adapter.
   Use explicit project configuration and capability errors. Native/process
   dependencies remain optional and absent from the stdlib-only core import.
5. Retain forwarding compatibility for existing Chiasmus commands and document
   the transition. Run byte-equivalence fixtures for legacy modes; give new
   contracts versioned machine-readable output and actionable failure codes.
6. Inspect canonical Crystal Forge wrappers before adapting them. Invoke current
   installed parity scripts rather than copying them. Keep downstream regex
   inventories active until a separately reviewed parser/identity migration.
   Coordinate external repository changes explicitly; this checkout's milestone
   cannot claim installed skill adoption from an uncommitted local patch.
7. Exercise independent minimal consumers, overlapping calls, parser/cache failure,
   cancellation, unsupported capabilities and the complete fixture-only workflow.
   Preserve M6–M10 recovery, evidence, identity and planning assertions.
8. Run full, standalone, native adapter, Python and strict parity gates; document
   platform/dependency limits, refresh the handoff and commit each completed
   feature atomically before starting its successor.

## Boundaries

- No upstream/vendor bump, live ledger migration or changed identity/parser policy.
- No shard publication or release until M12's independent CI/archive gates.
- Do not install user-global tools or modify external skills merely to demonstrate
  the core dependency boundary.
- Leave `issues/chiasmus-1.md` untouched and unstaged.
