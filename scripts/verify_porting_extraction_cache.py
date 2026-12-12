#!/usr/bin/env python3
"""Exercise the optional extraction cache with only its declared dependencies."""

from contextlib import closing
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile

SOURCES = ("bundle_cache.cr", "extraction_cache.cr")
SHARDS = ("sqlite3", "db")
FIXTURES = Path("spec/testdata/porting/extraction_cache")
ROW_FIELDS = "path, content_hash, origin_path, payload, size"


def verify(repo):
    with tempfile.TemporaryDirectory(prefix="porting-extraction-cache-") as directory:
        project = Path(directory)
        env = os.environ.copy()
        env.pop("CRYSTAL_PATH", None)
        env.pop("CRYSTAL_OPTS", None)
        env["CRYSTAL_CACHE_DIR"] = str(project / "crystal-cache")
        default_path = subprocess.check_output(
            ["crystal", "env", "CRYSTAL_PATH"], cwd=project, env=env, text=True
        )
        stdlib = next(
            (Path(entry) for entry in default_path.strip().split(os.pathsep)
             if Path(entry).is_absolute() and (Path(entry) / "prelude.cr").is_file()),
            None,
        )
        if stdlib is None:
            raise RuntimeError("Could not locate the Crystal standard library")

        source = project / "src"
        porting = source / "porting"
        porting.mkdir(parents=True)
        for filename in SOURCES:
            shutil.copyfile(repo / "src/porting" / filename, porting / filename)
        ignore = shutil.ignore_patterns("._*")
        shutil.copytree(repo / "src/porting/extraction_cache", porting / "extraction_cache", ignore=ignore)
        local_shards = project / "lib"
        for name in SHARDS:
            shutil.copytree(repo / "lib" / name / "src", local_shards / name / "src", ignore=ignore)

        fixture = repo / FIXTURES
        shutil.copyfile(fixture / "consumer.cr", project / "consumer.cr")
        cache_dir = project / "cache"
        legacy_dir = cache_dir / "legacy"
        legacy_dir.mkdir(parents=True)
        baseline = json.loads((fixture / "legacy_rows.json").read_text(encoding="utf-8"))
        legacy_path = legacy_dir / "graph-cache.sqlite3"
        with closing(sqlite3.connect(legacy_path)) as db, db:
            db.execute(baseline["ddl"])
            db.execute(f"PRAGMA user_version = {int(baseline['schema'])}")
            db.executemany(
                f"INSERT INTO cache_entries ({ROW_FIELDS}, saved_at_ms) VALUES (?, ?, ?, ?, ?, 1)",
                baseline["entries"],
            )

        env["CRYSTAL_PATH"] = os.pathsep.join(map(str, (source, local_shards, stdlib)))
        subprocess.run(
            ["crystal", "run", "consumer.cr", "--", str(cache_dir)],
            cwd=project, env=env, capture_output=True, check=True,
        )
        current_path = cache_dir / "current" / legacy_path.name
        for name, db_path in (("captured legacy", legacy_path), ("standalone", current_path)):
            with closing(sqlite3.connect(db_path)) as db:
                schema, = db.execute("PRAGMA user_version").fetchone()
                ddl, = db.execute("SELECT sql FROM sqlite_master WHERE name='cache_entries'").fetchone()
                entries = [list(row) for row in db.execute(f"SELECT {ROW_FIELDS} FROM cache_entries ORDER BY path")]
            if {"schema": schema, "ddl": ddl, "entries": entries} != baseline:
                raise RuntimeError(f"{name} schema or raw cache rows differ from pre-extraction capture")


if __name__ == "__main__":
    try:
        verify(Path(__file__).resolve().parent.parent)
        print("Standalone extraction cache read and reproduced the legacy rows")
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or b"").decode())
        sys.exit(error.returncode)
    except (OSError, RuntimeError, sqlite3.Error) as error:
        sys.exit(f"Standalone extraction cache check failed: {error}")
