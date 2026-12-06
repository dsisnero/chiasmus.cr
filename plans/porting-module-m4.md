# M4: portable identity and inventory reads

**Status:** complete, 2026-12-05; committed with implementation and checks.
Parent roadmap: [porting module extraction](porting-module.md).

## Canonical model

The new schema is designed for reproducibility rather than copying legacy
columns. Existing external IDs remain exact keys; changing fields does not
authorize an identity, parser or vocabulary migration.

```json
{
  "schema_version": 1,
  "baseline": {
    "source_revision": "e3e8aa5",
    "parser_mode": "tree-sitter"
  },
  "scope": {"include_paths": ["src"], "exclude_patterns": []},
  "kinds": ["class"],
  "rows": [{
    "id": "src/a.ts::class::A",
    "subject": {"kind": "class", "language": "typescript", "name": "A"},
    "decision": {"recorded_status": "ported", "notes": "recorded implementation claim"},
    "references": [{"role": "implementation", "scheme": "workspace-path", "locator": "src/a.cr"}],
    "metadata": {"future": null}
  }]
}
```

An optional `source_manifest_sha256` records an actual 64-digit digest. Unknown baseline,
language, name, scope and evidence remain unspecified; the loader does not infer
them from filenames or interpret a recorded decision as verification. References
have explicit role, scheme and opaque locator values. Evidence references are
locators, not successful test receipts. M7/M8 own verification and completion.
Unknown nonblank statuses and extension fields survive reads and exports.

`Porting::Inventory` defines read-only rows, schema, provenance, snapshots,
diagnostics and a `LedgerStore` interface. `FileStore` resolves its explicit path
once and returns `Channel(ReadResult)`; pure adapters decode synchronously.
Results expose either a complete validated snapshot or a typed failure. The
snapshot preserves source order, offers exact-ID lookup and resolves only
explicit reviewed aliases. Duplicate row IDs, conflicting aliases, cycles,
missing alias targets and row shadowing cannot become a successful indexed read.
Content provenance hashes the bytes actually read; physical source paths are
diagnostic context, not identity inputs.

For an explicitly selected file format:

```crystal
store = Porting::Inventory::FileStore.new(path, Porting::Inventory::Format::JSON)
case result = store.read.receive
when Porting::Inventory::ReadSuccess
  row = result.snapshot.resolve?(id)
  # row.try(&.decision.recorded_status) is a recorded claim.
when Porting::Inventory::ReadFailure
  puts result.diagnostic.message
end
```

`JSONDocument.export` returns serialized bytes and performs no file write.
Generated exports reject invalid UTF-8 and non-finite numbers with a typed
`Inventory::Invalid` error. No API in M4 marks a row complete or commits changes.

## Identity boundary

`Porting::DeclarationIdentity` owns the existing `decl:v1` and `occ:v1` hashing;
`Porting::PortConceptIdentity` owns pure reviewed concept hashing. Matching and
semantic review remain in the hosted reconciliation layer. `Identity::LegacyID`
preserves exact opaque keys, with explicitly historical component views.
`Identity::SourceScope` provides the existing plan/completion lookup policy;
it does not rewrite stored row IDs.

`Porting::Span` is the single coordinate value used by discovery and graph
adapters. `Graph::Span.from_node` is supplied by the native adapter without a
Tree-sitter import in the portable core. Graph identity entrypoints remain
aliases with the same v1 hash vectors and serialization. Canonical Crystal type
names now live in `Porting`; serialized fields and IDs remain unchanged.
The narrow stdlib SHA-256 implementation still links system libcrypto.

## Compatibility and storage

The legacy row type and inventory projection move into the portable module;
`Chiasmus::Parity::InventoryRow` remains an alias and `Loader.read_inventory`
delegates. Its historical whitespace, error and positional behavior stays
intact, including the seven-column notes quirk. The separate strict adapter uses
declared column headers correctly and preserves raw columns/comments/line endings
for archival export. It does not guess semantics for unknown comments or
automatically read machine-local discovery sidecars.

On the unchanged 867-row ledger, the old ordered compatibility projection has
SHA-256 `d74cac112f5be051c9e63e20befd71ee56bdc23d23d5f88dbda585f6f005a5ab`.
Statuses are 549 `ported`, 105 `intentional_divergence` and 213 `missing`.
Strict canonical reads preserve recorded decisions while exposing actual notes
from the declared notes column. This is an opt-in API difference, not a fix
applied silently to current CLI output.

JSON v1 supports structured metadata, explicit null versus omitted fields, and
an optional checked legacy archive for reversible TSV import/export. Native
documents and programmatically created snapshots have explicit export contracts;
raw archives cannot contradict the row projection. Number representation and
ordering have distinct contracts: imported native JSON exports its exact bytes,
including high-precision decimal spellings. Typed `JSON::Any` views use
`Int64`/`Float64`, with out-of-range input rejected; they do not provide arbitrary
precision arithmetic. Programmatic exports use fixed schema-field order, sort
free-form object keys recursively and retain array and row order. This is
deterministic serialization of those typed
values, not a claim of RFC 8785 canonicalization. A later write adapter must
define any numeric-schema migration before rewriting an imported document.
The snapshot's byte digest remains independent of its physical source path.
`legacy_header` and each row's `legacy_columns` expose unknown named columns
without assigning new meaning to them.
No mutable store, implicit migration or transaction guarantee is introduced.

[The storage decision](design/porting-storage-m4.md) records reproducible probes
of all 867 rows with JSON, SQLite and Prism Arrow/Parquet. JSON is the portable
read/interchange adapter; SQLite is the first proposed M6 write prototype.
Prism remains an optional analytical/snapshot adapter requiring a reviewed
revision and compiler floor. No main dependency or advertised Crystal version
changes. Existing curated TSVs remain authoritative.

## Gates and next work

Baseline: lint 175 files; 1,700 specs, zero failures/errors/pending.
Final gates: lint 182 files; 1,722 specs, zero failures/errors/pending;
no-codegen server build; 34 standalone specs, isolated consumer and two dependency
regressions; 46 Python comparison/release tests. Focused checks include 97 hosted
identity/compatibility specs and all 60 MCP transport integration examples.
Strict inventory/ref validation passes for 867 items, source parity for 867 and
test parity for 1,603 using the installed skill and cached native v0.3.5 backend.
The storage probe passed its full fixture twice, with no dependency installation.
The final required gates were rerun after the external SSD disconnected and
remounted; no assertions or runtime limits were weakened.

Validation also made three existing MCP snapshot fixtures deterministic: snapshot
save intentionally returns before persistence, so tests now await the existing
cache flush acknowledgement before direct reads/diffs and temporary-directory
cleanup. Both diff fixtures assert the baseline exists. The existing controlled
pending/ready recovery scenario remains unchanged; no production snapshot
semantics or assertions were weakened.

This is a local extension. Curated TypeScript rows, generated manifests,
downstream regex policies and existing external IDs are unchanged. M5 next
extracts reconciliation behind portable inputs. M6 implements recoverable,
revision-checked writes; M7/M8 implement evidence and guarded completion.
