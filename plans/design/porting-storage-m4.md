# M4 storage evaluation

## Decision

The format-neutral inventory API supports read-only legacy TSV and a versioned
JSON document. JSON is the portable format for new read artifacts. Crystal's
standard library can preserve a present null, an omitted key and an explicit
string in the same schema, including within extension objects. Existing curated
TSV remains authoritative pending explicit migration. M4 adds no dependency or
compiler-floor change. [Crystal 1.20.2 JSON API](https://crystal-lang.org/api/1.20.2/JSON.html)

Choose canonical fields for correctness and deterministic reproduction. Store the
exact ID, subject and recorded decision alongside references, optional evidence
references, baseline, declared scope and provenance. The legacy adapter retains
the old cells for a lossless compatibility round trip. Missing evidence stays
missing, and an imported decision carries its recorded provenance. Verification
requires its own receipt and criteria.

Keep Prism as a candidate for a separately required adapter for typed joins,
filters and immutable Parquet snapshots. Require the export path to preserve
schema, baseline, producer and row identity through a complete write/read cycle.
The evaluated Parquet file holds the schema metadata in its footer, and the
current Prism read API discards it from the returned frame. An adapter needs to
read and validate the footer explicitly or bind the file to a versioned manifest
with those fields and a digest. Use an explicit presence column wherever a
nullable typed field needs to distinguish omission from null. Keep arbitrary
legacy cells as strings and retain nested extensions as a JSON payload until a
typed projection's schema covers them. [Arrow columnar format](https://arrow.apache.org/docs/format/Columnar.html)
[Apache Parquet file layout](https://parquet.apache.org/docs/file-format/)

Prototype a SQLite row store first for M6 authoritative writes. Its transaction
and unique-key primitives cover the row, evidence and receipt commit boundary.
Adoption depends on a tested transaction adapter and a deployment decision for
standalone users. JSON documents, Arrow IPC and Parquet can all serve as exports
of a committed revision. [SQLite transaction control](https://sqlite.org/lang_transaction.html)
[SQLite atomic commit](https://www.sqlite.org/atomiccommit.html)

## Fixture and reproducibility

The probe read the 867 live rows of
[`typescript_port_inventory.tsv`](../inventory/typescript_port_inventory.tsv)
at Chiasmus `794b1a352b7c2bdfde810f61ec35ceb0f4a03f11`, upstream submodule
`e3e8aa54d200f97507514d205b3bfb156aa70150`. The 147,560-byte TSV hash was
`1c712a9b277d63b93ca8100379a9ee076644abf465d1aaf7e7ae23ead19c77cc`.
The isolated fixture adds review values of null, `"unknown"`, omitted and `""`
to the first four rows. It adds nested evidence and arbitrary legacy strings
such as `"0007"` to the first row and two synthetic aliases for exact-ID joins.
A separate Parquet fixture deliberately has the same source ID at two ordinals.
The probe's envelope and aliases are local to the evaluation. The M4 standalone
specs exercise the production JSON schema.

From the Chiasmus checkout, use Python 3.11+ and a Prism checkout at the reviewed
revision with its own `lib/` populated:

```sh
python3 -B scripts/evaluate_porting_storage.py /absolute/path/to/prism
```

The wrapper runs the JSON, CSV and SQLite checks, then compiles the Crystal
probe with only Prism, its installed shards and Crystal's standard library on
the import path. The binary, compiler cache and all generated files live in a
temporary directory. It checks the original TSV bytes again at the end. The
reproduction used macOS arm64, Crystal 1.22.3, Shards 0.20.0, Python 3.15.2 and
the Python SQLite library version 3.54.1. The SQLite probe tests the engine
through Python and the existing Crystal driver still needs a transaction test
in M6.

| Evaluated source | Revision and compiler floor |
| --- | --- |
| `dsisnero/prism` v0.2.0 | Local `33dc6baf5f5aad832f526405b52a1d27bb3dee6f`, Crystal ≥ 1.22.2. This checkout is 31 commits ahead of and 31 behind its local `origin/main`. The earlier reviewed `290e6f3b7c7788b22e2e18e03df465ef8beca1ef` has the same manifest and lock. |
| `dsisnero/arrow-cr` v0.1.0 | `4cea6a11ee8bbf838254b3f5a2f0b6aead131f47`, Crystal ≥ 1.22.0. |
| `dsisnero/parquet-cr` v0.1.0 | `25a889e2975859130b8b522cf5c5ecf63c81d1d8`, Crystal ≥ 1.22.0. The locked codec dependencies are `snappy` 0.2.0, `flint` 0.1.1, `zinc` 0.2.1 and `brotli` 0.3.0. |
| Existing Crystal SQLite binding | `dsisnero/crystal-sqlite3` v0.22.0 at `0f06a9de2c373e73496e25ed29f1a38f006d1003`, with `db` v0.14.0. Chiasmus already links SQLite for its graph and other caches. |
| Chiasmus and portable API | Advertised Crystal ≥ 1.20.2. JSON and the standalone read path require only Crystal's standard library. |

The installed Arrow and Parquet `src/` and `shard.yml` files matched the
corresponding local Shards Git-cache archives byte for byte. The Prism commit
and lock were evaluated from the local checkout. Its public availability and
other deployment targets still need verification before pinning an adapter.

If an optional adapter is prototyped in a separate project, its local dependency
entry can be explicit:

```yaml
dependencies:
  prism:
    path: /absolute/path/to/prism
```

The probe above uses the reviewed source/import paths directly and installs
nothing. Chiasmus `shard.yml` and `shard.lock` remain unchanged. A published
adapter should replace the local path with a verified immutable revision after
the compiler-floor decision.

## Results

| Candidate | Fixture result | API and deployment fit |
| --- | --- | --- |
| CSV or existing TSV | CSV preserved sampled IDs and serialized missing, null and empty to the same cell. A typed envelope or additional presence fields would be needed to distinguish these states. | Existing TSV has adoption and reviewable diffs in the current workflow. Keep its legacy adapter and preserve arbitrary cells without inference. |
| JSON document | The complete envelope matched on read, including exact IDs, all legacy cells, omitted vs null fields and nested evidence. | Crystal maintains and documents the APIs in its standard library. The document gives human-readable interchange and needs a full parse or an index for queries. Transaction publication would require additional protocol. |
| SQLite typed columns and text payload | Round-tripped every row and schema/baseline metadata. The ordered filter recovered all 549 `ported` IDs and the exact join recovered both aliases. The unique ID constraint rejected an inserted duplicate and the enclosing transaction rolled back the prior row update. | DDL, indexes and `ORDER BY` cover structured queries. Chiasmus links SQLite today and bundles `sqlite3.dll` in its Windows release. A standalone transactional adapter needs the native runtime and the driver. [SQLite transaction control](https://sqlite.org/lang_transaction.html) |
| Prism and Arrow IPC/Parquet | IPC preserved the full Arrow schema, field types and values. Zstd Parquet preserved typed fields, row order, arbitrary JSON payload, and a native nullable list containing `[1, null]`, `[]` and null. The footer schema preserved custom metadata. `Prism.read_parquet` returned a metadata-free frame. Both rows of a duplicate-ID pair survived. | Projection and predicate pushdown plus exact typed joins fit analytical queries. The local guides cover these APIs and the dependency snapshots are pre-1.0. A standalone adapter needs a separately reviewed revision and compiler floor. |

Prism's optimized plan read `source_id`, `status` and `ordinal`, pushed the
`status = "ported"` predicate, and returned only `source_id` and `ordinal`.
Sorting by the stored ordinal matched all 549 filtered IDs in source order.
An exact-ID join and final ordinal/alias sort matched both fixture aliases.
The duplicate-ID fixture sorted by ID and ordinal, preserving both occurrences.
Curated ID uniqueness is an inventory constraint and a snapshot can represent
more than one source occurrence with the same legacy ID.

| Generated artifact | Bytes |
| --- | ---: |
| JSON fixture document | 230,371 |
| SQLite database | 380,928 |
| Arrow IPC frame | 312,394 |
| Zstd Parquet frame, row groups of 128 | 71,370 |
| Debug Crystal probe executable | 25,472,312 |

The frames duplicate some keys in typed columns and in each row's JSON payload.
The database stores typed keys and all row payloads. The CSV projects four fields
and occupies 59,899 bytes. These sizes describe this fixture, layout and build.
On this Mac, `otool -L` reported OpenSSL, zlib, GMP and PCRE2 for the Prism probe
in addition to the libraries seen in a minimal Crystal JSON build. The linkage
report contained no native Arrow or Parquet library. The results cover byte
sizes and round-trip behavior on one compiler version and platform. Reads use
the evaluated Crystal libraries throughout. The probe records no throughput or
latency data.

## Transaction work for M6

- Validate the requested revision, evidence digests and operation ID while
  holding a write transaction. Commit the updated row, revision and receipt in
  the same database. Store a canonical request digest with the unique operation
  ID. An identical retry returns the stored receipt and a conflicting reuse
  fails. Retain old revisions or their audit history according to the ledger
  policy. Publish any derivative snapshot against the committed revision.
- Test two writers, stale revisions, retries, interruption, database reopen
  and disk errors using the final Crystal adapter on the target filesystems,
  including the repository's removable-volume setup if it will host ledger
  state. Evaluate journal and durability settings for those filesystems. WAL
  requires same-host access and compatible shared-memory semantics.
  [SQLite write-ahead logging](https://sqlite.org/wal.html)
- If Parquet generations become the authoritative store, write each generation
  to a new path and validate and durably flush the file and receipt before
  publishing an atomic manifest. Interprocess locking must cover the revision
  comparison and manifest publication. Exercise recovery of orphan generations,
  stale writers and interrupted publication. Prism's file writer opens the
  supplied path for replacement and finishes with a footer. The generation and
  publication protocol would live in the adapter.
- Compare the complete legacy and candidate inventories before any migration,
  including exact IDs, aliases, decisions, ordering, declared scope, legacy
  cells, evidence and its provenance. Keep this separate from parser or identity
  changes.
