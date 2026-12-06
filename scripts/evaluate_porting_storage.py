#!/usr/bin/env python3
"""Compare storage primitives using the curated TypeScript ledger read-only."""

import argparse
from contextlib import closing
import csv
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent.parent
LEDGER = ROOT / "plans/inventory/typescript_port_inventory.tsv"


def verify(condition, label):
    if not condition:
        raise RuntimeError(label)


def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def ledger_fixture(source):
    # This envelope gives each candidate the same inputs. The Porting JSON adapter
    # owns its production schema and is covered by the standalone specs.
    header, *lines = source.decode("utf-8").splitlines()
    columns = header.removeprefix("# ").split("\t")
    rows = [dict(zip(columns, line.split("\t"), strict=True))
            for line in lines if line and not line.startswith("#")]
    ids = [row["source_id"] for row in rows]
    verify(len(ids) == len(set(ids)), "fixture requires unique curated IDs")
    ported = [row["source_id"] for row in rows if row["status"] == "ported"]
    rows[0]["review"] = None
    rows[1]["review"] = "unknown"
    rows[3]["review"] = ""
    rows[0]["evidence"] = {"checks": [{"marker": "évidence\tline\n", "ok": True}, None]}
    rows[0]["legacy columns"] = {"external score": "0007", "literal null": "null",
                                 "empty": "", "literal false": "false"}
    return {"schema_version": 1,
            "baseline": {"ledger_sha256": hashlib.sha256(source).hexdigest(),
                         "fixture_provider": "curated-tsv"},
            "rows": rows,
            "aliases": [{"source_id": ported[-1], "alias": "sample:last"},
                        {"source_id": ported[0], "alias": "sample:first"}]}


def verify_delimited(path, rows):
    fields = ("source_id", "kind", "status", "review")
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    with path.open(newline="", encoding="utf-8") as stream:
        restored = list(csv.DictReader(stream))
    verify([row["source_id"] for row in restored] ==
           [row["source_id"] for row in rows], "CSV ID round trip")
    verify([row["review"] for row in restored[:4]] == ["", "unknown", "", ""],
           "ordinary CSV serializes null, absent and empty as one value")


def verify_sqlite(path, document):
    rows = document["rows"]
    aliases = {row["source_id"]: row["alias"] for row in document["aliases"]}
    ported = [row["source_id"] for row in rows if row["status"] == "ported"]
    metadata = {key: document[key] for key in ("schema_version", "baseline")}
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("CREATE TABLE ledger (ordinal INTEGER PRIMARY KEY, source_id TEXT UNIQUE "
                   "NOT NULL, status TEXT NOT NULL, payload TEXT NOT NULL)")
        db.execute("CREATE TABLE aliases (source_id TEXT PRIMARY KEY NOT NULL, alias TEXT NOT NULL)")
        db.execute("CREATE TABLE metadata (payload TEXT NOT NULL)")
        db.execute("INSERT INTO metadata VALUES (?)", (encode(metadata),))
        db.executemany("INSERT INTO ledger VALUES (?, ?, ?, ?)",
                       [(ordinal, row["source_id"], row["status"], encode(row))
                        for ordinal, row in enumerate(rows)])
        db.executemany("INSERT INTO aliases VALUES (?, ?)", aliases.items())

    with closing(sqlite3.connect(path)) as db:
        restored = db.execute("SELECT payload FROM ledger ORDER BY ordinal")
        verify([json.loads(payload) for payload, in restored] == rows, "SQLite payload round trip")
        restored = db.execute("SELECT payload FROM metadata").fetchone()
        verify(json.loads(restored[0]) == metadata, "SQLite metadata round trip")
        matching = db.execute("SELECT source_id FROM ledger WHERE status = ? ORDER BY ordinal", ("ported",))
        verify(matching.fetchall() == [(source_id,) for source_id in ported], "SQLite ordered filter")
        joined = db.execute("SELECT ledger.source_id, alias FROM ledger JOIN aliases USING (source_id) "
                            "WHERE status = ? ORDER BY ordinal", ("ported",))
        verify(joined.fetchall() == [(source_id, aliases[source_id]) for source_id in ported
                                     if source_id in aliases], "SQLite ordered join")
        try:
            with db:
                db.execute("UPDATE ledger SET status = ? WHERE ordinal = 0", ("probe",))
                db.execute("INSERT INTO ledger VALUES (?, ?, ?, ?)",
                           (len(rows), rows[0]["source_id"], "probe", "{}"))
        except sqlite3.IntegrityError as error:
            verify(error.sqlite_errorname == "SQLITE_CONSTRAINT_UNIQUE", "SQLite ID constraint")
        else:
            raise RuntimeError("SQLite accepted a duplicate curated ID")
        status = db.execute("SELECT status FROM ledger WHERE ordinal = 0").fetchone()
        verify(status == (rows[0]["status"],), "SQLite rolled back the preceding update")


def verify_prism(project, prism):
    env = os.environ.copy()
    env.pop("CRYSTAL_PATH", None)
    env.pop("CRYSTAL_OPTS", None)
    env["CRYSTAL_CACHE_DIR"] = str(project / "cache")
    default_path = subprocess.check_output(["crystal", "env", "CRYSTAL_PATH"],
                                           cwd=project, env=env, text=True).strip()
    stdlib = next(Path(entry) for entry in default_path.split(os.pathsep)
                  if Path(entry).is_absolute() and (Path(entry) / "prelude.cr").is_file())
    env["CRYSTAL_PATH"] = os.pathsep.join(map(str, (prism / "src", prism / "lib", stdlib)))
    subprocess.run(["crystal", "build", str(ROOT / "scripts/evaluate_porting_storage_prism.cr"),
                    "-o", "prism-probe"], cwd=project, env=env, check=True)
    subprocess.run([str(project / "prism-probe")], cwd=project, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("prism", type=Path, help="Prism checkout with its own installed shards")
    prism = parser.parse_args().prism.resolve()
    verify((prism / "src/prism.cr").is_file(), f"Prism source missing from {prism}")
    verify((prism / "lib/parquet-cr/src/parquet-cr.cr").is_file(),
           f"Prism's Parquet dependency missing from {prism / 'lib'}")
    source = LEDGER.read_bytes()
    document = ledger_fixture(source)

    with tempfile.TemporaryDirectory(prefix="porting-storage-") as directory:
        project = Path(directory)
        json_path = project / "ledger.json"
        json_path.write_text(encode(document), encoding="utf-8")
        verify(json.loads(json_path.read_bytes()) == document, "JSON document round trip")
        verify_delimited(project / "ledger.csv", document["rows"])
        verify_sqlite(project / "ledger.sqlite", document)
        print(f"{len(document['rows'])} source IDs, {len(source)} legacy TSV bytes", flush=True)
        print(f"Ledger SHA-256 {document['baseline']['ledger_sha256']}", flush=True)
        print("CSV sampled four columns and collapsed absent, null and empty review", flush=True)
        print(f"SQLite {sqlite3.sqlite_version} verified row and baseline round trips, "
              "filter, join, duplicate constraint and transaction rollback", flush=True)
        verify_prism(project, prism)
        for name in ("ledger.json", "ledger.csv", "ledger.sqlite", "ledger.arrow",
                     "ledger.parquet", "prism-probe"):
            print(f"{name} {(project / name).stat().st_size} bytes")
    verify(LEDGER.read_bytes() == source, "curated ledger changed during probe")


if __name__ == "__main__":
    main()
