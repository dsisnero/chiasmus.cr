# M3: static RSpec discovery

**Status:** complete, 2026-12-04; committed with implementation and checks.
Parent roadmap: [porting module extraction](porting-module.md).

## Provider policy

`Chiasmus::Discovery::Providers::RSpec` implements M2's generic augmenter
contract using the borrowed Ruby tree. Descriptor `chiasmus.rspec`, version `1`,
is installed in the default hosted pipeline. Each call owns its traversal state;
no Ruby interpreter, RSpec gem, target imports or project execution is needed.

The explicit default scope is `**/*_spec.rb`, matched against a normalized logical
path. Pipeline option `rspec.test_glob` selects a different glob, including shared
support files when requested. Outside-scope files return an `ok` empty RSpec
report with `rspec_scope_excluded` provenance. The shared extraction adapter
accepts `discovery_path:` so a CLI scan uses the same logical path through direct
and cached execution; that path participates in cache identity. IDs and report
file paths remain adapter-owned and relocate on warm cache hits.

The reviewed syntax follows RSpec's own
[example/group definitions](https://github.com/rspec/rspec-core/blob/main/lib/rspec/core/example_group.rb)
and [shared-group API](https://github.com/rspec/rspec-core/blob/main/lib/rspec/core/shared_example_group.rb).
It recognizes literal RSpec groups and examples, their conventional aliases,
static pending declarations, and shared definitions/references. Bare example
calls require a lexical group context. Comments, string contents, foreign
receivers and deferred example/hook/helper/method bodies do not become tests.
Explicit `self` calls within groups are recognized. A blank configured scope
fails explicitly instead of becoming a successful empty scan.

Candidates retain source spans, group ownership and lexical metadata. Existing
line-start bare `it` names use the historical raw regex projection after AST
validation. The old projection stops at either quote; the full source description
is preserved separately. No group prefix, escape decoding or ID migration is
introduced. All distinct occurrences remain visible, including declarations
whose legacy IDs collide. The adapter diagnoses suppressed duplicate rows and
returns partial coverage rather than silently reporting a complete scan.

Dynamic descriptions/groups, generated or conditional declarations, forwarded
blocks, explicit RSpec DSL alias configuration, shared references and unnamed
examples carry structured diagnostics and limitations.
Shared definitions remain templates and are not expanded at reference sites.
Static declaration counts do not certify runtime example counts or selection.
The provider's lexical status metadata is not a runtime result. Syntax errors
cannot become a successful empty in-scope scan.

`Porting::Discovery::Diagnostic` now accepts optional spans and copied metadata;
the original two-argument constructor and old JSON remain readable. Ruby shares
graph/discovery extraction caching with other supported languages. Its typed
declaration export remains explicitly unsupported. Provider versions, resolved
options and logical path scope invalidate discovery payloads; partial/failed
results remain retryable. The global extraction-cache schema is unchanged.
The hosted unified result retains an empty typed compatibility placeholder for
Ruby; callers must consult `FileExtraction::TYPED_LANGUAGES` rather than treating
that placeholder as typed coverage. The typed facts CLI continues to reject Ruby.

## Pinned lrama comparison

The untouched regex baseline contains 453 IDs across 40 test files, with SHA-256
`84e35f09aa57d166b47754f3e399ff1ca4fa8eb7cfd30eb13af5afd6cbee3375`.
The upstream is `ruby/lrama` at
`6e5d75d9679195e0973e87b7d0736da0dfb6549c`, with 182 tracked Ruby files.

`scripts/compare_lrama_rspec.py` verifies that pin, manifest hash and exact scanned
file set before comparing IDs. It rejects failed/unsupported reports, validates
partial exit status and collision provenance, and reports every difference in
JSON. Its unit tests use synthetic data, so CI needs no neighboring checkout.
The checked-in [comparison report](porting-module-m3-comparison.json) records
the compiled binary hash, exact matching-ID hash, every collision/truncated
occurrence and the diagnosed static limitations.
Uncached and relocated reports match byte for byte; cold/warm cache reports also
match. The 28 partial file results are retried rather than reused as complete
cache entries.

| Observation | Result |
| --- | ---: |
| Exact matching IDs | 452 |
| Regex-only IDs | 1 |
| Native-only IDs | 0 |
| Named static occurrences | 594 |
| Colliding legacy IDs | 55 |
| Extra occurrences beyond unique IDs | 142 |
| Quote-truncated legacy IDs / occurrences | 18 / 53 |
| Interpolated example descriptions | 54 |
| Generated/conditional example declarations | 60 |
| Unnamed example declarations | 10 |
| Dynamic group descriptions | 3 |

The sole regex-only row is
`spec/lrama/integration_spec.rb::test::test_parser`, an ordinary `def test_`
helper with arguments at line 28. It is not an RSpec example declaration. Its
ledger status is untouched. Existing names with quote truncation are preserved,
not silently corrected. Collisions and dynamic cases make the native tests-only
scan exit 2 with useful partial evidence; count similarity cannot authorize a
parser migration.

Reproduce after building a fresh binary:

```bash
python3 -B scripts/compare_lrama_rspec.py ../lrama.cr --discover .crystal-cache/m3-chiasmus-discover
```

## Gates and packaging

Baseline: lint 174 files and 1,683 specs, zero failures/errors/pending.
Final gates: lint 175 files; 1,700 specs with zero failures/errors/pending;
no-codegen server build; 12 standalone specs, isolated consumer and two boundary
regressions; 46 Python comparison/release tests. The final release-mode binary
passed isolated packaged-layout RSpec smoke using a copied Ruby grammar, for
static/partial direct and cold/warm cached runs. Focused provider specs pass
all nine examples, and the hosted integration group passes 26.

Strict inventory/ref validation passes for 867 items, source parity for 867,
and test parity for 1,603, using the installed skill and cached native v0.3.5
`chiasmus-tree-sitter` backend. No manifests were regenerated.

The first integrated run found a stale M2 fixture expecting no default Ruby
provider and an EOF shutdown timeout during concurrent builds. The fixture now
explicitly injects a pipeline without test providers, retaining its unsupported
assertion. Both shutdown scenarios passed with the exact cached binary in
isolation, then the full suite passed with other builds finished. No shutdown
code, assertions or timeouts changed.

Next-release manifests advertise `discover.test-reports` and
`discover.rspec-static`; archive verification requires them. Release smoke tests
exercise source IDs, occurrence spans, partial diagnostics and direct/cached
JSON equality using the package's Ruby grammar. Local smoke does not establish
Linux/Windows archive results; those remain release-matrix gates.

## Next

M4 separates identity and inventory loading behind format-neutral storage APIs
and evaluates Prism/Arrow/Parquet with lossless legacy import/export and a
transaction strategy. No curated ledger, source/test manifest, downstream parser
policy or existing identity is migrated by M3. Regex inventories remain active.
