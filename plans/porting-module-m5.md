# M5: portable reconciliation services

**Status:** complete, 2026-12-10; committed with implementation and checks.
Parent roadmap: [porting module extraction](porting-module.md).

## Portable inputs and policy

`Porting::Reconciliation` consumes ordered, defensively copied declaration
snapshots. Each `Entity` supplies an exact opaque ID, raw name, kind, file,
optional qualified name and optional signature. `Containment` carries the
existing parent/child name evidence. This is the minimum matching projection;
the Chiasmus graph and semantic IR remain hosted rather than being duplicated.
`Chiasmus::Parity::Reconcile.snapshot` adapts existing facts and composes their
historical IDs. The portable service never parses opaque IDs to infer names.

The existing canonical-name, owner, inherited-member/arity, consolidation and
exact-kind tie-break algorithms moved once into the portable core. Existing
mapping order and ambiguity behavior remain available through graph adapters.
Rules and type maps are copied directly into call-local semantic settings
without a YAML serialization round trip; extension metadata cannot override
typed settings.

`Porting::PortDom` owns the existing surface enums, records and signature parser.
`Graph::PortDom` retains its graph/IR wrapper, lowering and classification, with
aliases for the moved leaves. `Porting::Surface.compare` takes typed method
arrays and preserves the low-level compatibility policy: last duplicate ID wins,
and status is arity-based while normalized return mismatch is reported separately.
The original best-effort signature parser, including its nested-arrow limitation,
is retained. Parser correction is a separate behavior change.

## Strict read-only service

```crystal
report = Porting::Reconciliation.reconcile(source, target, rules, inventory)
```

The service combines mapping, surface comparison and inventory joins. It reads
no files, runs no commands and changes no ledger state. Its report copies all
input/output collections and exposes mappings, surfaces, divergences, diagnostics
and an explicit status:

| Status | Meaning |
| --- | --- |
| `Analyzed` | The supplied data was analyzed without input limitations; structural gaps may still exist. |
| `Partial` | Findings have incomplete/conflicting input or inventory identity evidence. |
| `NoEvidence` | The source contains no definitions, including a supported empty snapshot. |
| `Failed` | Required declaration identity is invalid or known normalization behavior prevents analysis. |

These statuses do not verify behavior, extraction completeness or implementation
completion. Producers supply explicit snapshots; later baseline/evidence phases
bind those inputs to discovery capabilities and verification receipts.

The strict service diagnoses duplicate entity and method IDs, unknown or
noncallable method IDs, missing method surfaces and absent/blank signatures.
It suppresses definitive surface findings for conflicting/unknown inputs. A
known `()` signature and explicitly supplied typed parameters `[]` are valid
zero-argument evidence; omitted signatures do not become zero-argument proof.
A supplied method list is authoritative, with missing callable entries diagnosed.
Blank entity IDs, kinds or display names fail before producing partial findings.
The legacy multibyte-prefix normalization exception remains unchanged in the
low-level API; the strict service returns `Failed` with a typed diagnostic.

Inventory joins consume M4's canonical schema. Exact row IDs take precedence,
then explicit reviewed aliases. Name fallback uses only an explicit
`subject.name`, with caller-supplied owner hints applied to both exact-name and
canonical-name matches. Multiple remaining source candidates are an ambiguous
binding with no selected source/target ID. An unmatched opaque key without a
declared name/alias remains `unresolved_identity`, not proof of a missing port.
No name/path is guessed from a row ID or its references. Recorded decisions
remain unverified claims.

## Compatibility and reports

`reconcile_legacy` preserves the graph/ledger compatibility policy, including
historical inventory name/file views and first-candidate status precedence.
Legacy `Reconcile`, `Surface`, `InventoryJoin`, `PortConcepts` and CLI entrypoints
forward to the portable implementations. File/configuration loading, caches and
artifact publication remain Chiasmus responsibilities.

`Porting::Reconciliation::Reports` owns the existing TSV and Prolog projections
and bundle rendering; portable `PortConcepts` owns the reviewed correspondence
JSONL projection and exact typed-alias lookup. A `port:v1` concept still requires
an explicit rename rule plus unique semantics and target use. Structural name
matches do not become reviewed correspondences. Prolog's existing `complete/1`
query is an explicitly retained structural compatibility policy; it is not the
planned receipt-backed `complete(id)` command.

Bundle computation now reconciles once and renders all artifacts from that
report. Populated, empty-source and no-inventory fixtures compare maps,
surfaces, divergences, Prolog and port-concept JSONL bytes against a CLI built in
an isolated source tree from `3bc693e`. All 14 emitted artifacts match exactly.
Checked-in goldens normalize only the supplied rules-path header. The same
goldens cover individual formats, uncached bundles and cold/warm bundle reuse.
An absent inventory emits four artifacts; an inventory emits five, including stale
divergence cleanup through the existing adapter.

Canonical Crystal type names for moved records now use `Porting`; legacy
constructors and enum JSON retain their aliases. One intentional hardening:
the engine reads immutable kind/status vocabulary. Legacy array/hash constants
retain names, values and types as compatibility views, but mutating them no
longer reconfigures matching policy. Configuration belongs in explicit rules.

## Evidence and next work

Baseline: lint 182 files; 1,722 specs, zero failures/errors/pending.
Final gates: lint 189 files; 1,753 examples with zero failures/errors/pending;
56 standalone specs, isolated consumer and two dependency-boundary regressions;
no-codegen server build; 46 Python comparison/release tests. Strict inventory/ref
validation passes for 867 rows, source parity for 867 and test parity for 1,603
with the installed skill and cached native v0.3.5 backend. No manifests were
regenerated. The final fresh CLI matches all 14 frozen-baseline artifacts;
checked-in bundle/format/cache fixtures and standalone service regressions pass.
The required gates were reverified on 2026-12-10 before committing the resumed work.

Characterization includes ordered mapping tuples, owner precedence, overload
collisions, inherited arity guards, Unicode and legacy exception behavior,
enum JSON, nil/zero/typed surface distinctions, exact aliases, owner hints,
ambiguous/unresolved inventory identities, immutable collections and concurrent
requests. Regressions reproduced owner-hint bypass and arbitrary first-match
selection in the new join path before their fixes. Legacy fixtures remain intact.

This is a local extension with no TypeScript inventory row changes, parser or
kind migration, new dependencies, ledger writes or stronger completion claims.
M6 next implements revision-checked, recoverable `update_id` transactions;
M7/M8 add evidence verification and guarded completion.
