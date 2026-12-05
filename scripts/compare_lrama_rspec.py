#!/usr/bin/env python3
"""Compare the pinned Lrama regex manifest with static RSpec discovery."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys


REVISION = "6e5d75d9679195e0973e87b7d0736da0dfb6549c"
VERSION = "v0.8.0-193-g6e5d75d9"
MANIFEST = "plans/inventory/ruby_test_parity.tsv"
MANIFEST_REVISION = "99926df4d813360fc5a2efe892bdfa36dc842057"
MANIFEST_SHA256 = "84e35f09aa57d166b47754f3e399ff1ca4fa8eb7cfd30eb13af5afd6cbee3375"
PROVIDER = "chiasmus.rspec"
HELPER_ID = "spec/lrama/integration_spec.rb::test::test_parser"
REVIEWED_REGEX_ONLY = {
    HELPER_ID: {"line": 28, "reason": "The regex recognized a def test_ helper inside an example group."},
}


def git(source: Path, *args: str) -> str:
    return subprocess.run(
        ["git", "--no-optional-locks", "-C", str(source), *args], check=True, capture_output=True,
        encoding="utf-8", timeout=30,
    ).stdout


def manifest_ids(manifest: str) -> set[str]:
    ids = set()
    for line in manifest.split("\n"):
        if not line or line.startswith("#"):
            continue
        fields = line.split("\t")
        test_id = fields[0]
        if len(fields) != 4 or "::test::" not in test_id or test_id in ids:
            raise ValueError(f"invalid or duplicate manifest ID {test_id!r}")
        ids.add(test_id)
    return ids


def load_baseline(repo: Path) -> tuple[Path, set[str], set[str]]:
    manifest = (repo / MANIFEST).read_bytes()
    if sha256(manifest).hexdigest() != MANIFEST_SHA256:
        raise ValueError(f"expected {MANIFEST} with SHA-256 {MANIFEST_SHA256}")
    ids = manifest_ids(manifest.decode("utf-8"))
    if len(ids) != 453:
        raise ValueError("the pinned regex baseline must contain 453 unique test IDs")

    source = repo / "lrama"
    if git(source, "rev-parse", "HEAD").strip() != REVISION:
        raise ValueError(f"expected the lrama submodule at {REVISION}")
    if git(source, "status", "--porcelain=v1", "--untracked-files=no", "--", "*.rb"):
        raise ValueError("tracked Ruby files differ from the pinned Lrama checkout")
    files = set(git(source, "ls-files", "-z", "--", "*.rb").split("\0")) - {""}
    return source, ids, files


def run_discovery(binary: Path, source: Path) -> tuple[dict, int]:
    environment = os.environ.copy()
    environment.pop("CHIASMUS_CACHE_DIR", None)
    command = [str(binary.resolve()), "--language", "ruby", "--dir", str(source),
               "--parser", "tree-sitter", "--surface", "tests", "--format", "json"]
    result = subprocess.run(
        command, capture_output=True, encoding="utf-8", env=environment, timeout=120,
    )
    if result.returncode not in (0, 2):
        raise ValueError(f"discovery exited {result.returncode}: {result.stderr.strip()}")
    try:
        return json.loads(result.stdout), result.returncode
    except json.JSONDecodeError as error:
        raise ValueError(f"discovery did not emit valid JSON: {result.stderr.strip()}") from error


def occurrence(candidate: dict) -> dict:
    metadata = candidate["metadata"]
    span = candidate["span"]
    return {
        "line": span["start_line"],
        "byte_column": span["start_column"],
        "description": metadata["description"],
        "description_kind": metadata["description_kind"],
        "dynamic_context": metadata.get("dynamic_context") == "true",
        "owner": candidate.get("owner"),
    }


def compare(baseline: set[str], files: set[str], discovery: dict, exit_code: int) -> dict:
    if any(discovery[key] != value for key, value in (
        ("schema_version", 1), ("surface", "tests"), ("parser_mode", "tree-sitter"),
    )):
        raise ValueError("expected tests-only tree-sitter discovery JSON (schema version 1)")

    reports = discovery["test_reports"]
    paths = {report["file_path"] for report in reports}
    if not files or paths != files or len(reports) != len(files):
        raise ValueError(f"discovery scope differs from the pinned Ruby files: "
                         f"missing={sorted(files - paths)}, extra={sorted(paths - files)}")

    statuses = Counter()
    diagnostic_counts = Counter()
    limitations = []
    versions = set()
    by_id = defaultdict(list)
    for report in sorted(reports, key=lambda row: row["file_path"]):
        path = report["file_path"]
        status = report["status"].lower()
        if report["language"] != "ruby" or status not in ("ok", "partial"):
            raise ValueError(f"discovery report for {path} has status {status}")
        statuses[status] += 1
        providers = report["providers"]
        if len(providers) != 1 or providers[0]["descriptor"]["id"] != PROVIDER:
            raise ValueError(f"expected the RSpec provider for {path}")
        provider = providers[0]
        if provider["status"].lower() != status:
            raise ValueError(f"RSpec provider and report statuses disagree for {path}")
        versions.add(provider["descriptor"]["version"])
        for candidate in provider["candidates"]:
            by_id[f'{path}::test::{candidate["name"]}'].append(occurrence(candidate))
        for diagnostic in provider["diagnostics"]:
            code = diagnostic["code"]
            diagnostic_counts[code] += 1
            if code not in ("test_id_collision", "rspec_scope_excluded"):
                entry = {"file": path, "code": code, "message": diagnostic["message"]}
                if span := diagnostic.get("span"):
                    entry.update(line=span["start_line"], byte_column=span["start_column"])
                if metadata := diagnostic.get("metadata"):
                    entry["metadata"] = metadata
                limitations.append(entry)

    if len(versions) != 1:
        raise ValueError("discovery used multiple RSpec provider versions")
    if exit_code != (2 if statuses["partial"] else 0):
        raise ValueError(f"discovery exit {exit_code} disagrees with its report statuses")

    ids = set()
    for item in discovery["items"]:
        test_id = item["id"]
        if (item["kind"] != "test" or item["scope"] != "test" or test_id in ids
                or test_id != f'{item["file"]}::test::{item["name"]}'):
            raise ValueError(f"invalid or duplicate discovered ID {test_id!r}")
        ids.add(test_id)
    if ids != by_id.keys():
        raise ValueError("projected IDs disagree with RSpec occurrences")
    named_occurrences = sum(map(len, by_id.values()))
    if diagnostic_counts["test_id_collision"] != named_occurrences - len(ids):
        raise ValueError("collision diagnostics disagree with RSpec occurrences")

    common = sorted(baseline & ids)
    regex_only = [{"id": test_id, **REVIEWED_REGEX_ONLY.get(test_id, {"reason": None})}
                  for test_id in sorted(baseline - ids)]
    native_only = []
    collisions = []
    truncated = []
    interpolated = []
    for test_id, occurrences in sorted(by_id.items()):
        occurrences.sort(key=lambda row: (row["line"], row["byte_column"]))
        name = test_id.split("::test::", 1)[1]
        if test_id not in baseline:
            native_only.append({"id": test_id, "occurrences": occurrences})
        if len(occurrences) > 1:
            distinct_descriptions = {row["description"] for row in occurrences}
            reason = ("repeated description in one file" if len(distinct_descriptions) == 1
                      else "different descriptions share the projected legacy name")
            collisions.append({"id": test_id, "reason": reason, "occurrences": occurrences})
        for row in occurrences:
            if row["description_kind"] == "interpolated":
                interpolated.append({"id": test_id, **row})
            if row["description"] != name:
                truncated.append({"id": test_id, **row})

    return {
        "schema_version": 1,
        "baseline": {
            "repository": "ruby/lrama", "revision": REVISION, "version": VERSION, "parser": "regex",
            "source_root": "lrama", "manifest": MANIFEST, "manifest_sha256": MANIFEST_SHA256,
            "manifest_revision": MANIFEST_REVISION,
            "include_paths": ["."], "exclude_patterns": [], "ruby_files": len(files),
        },
        "candidate": {
            "parser": "tree-sitter", "provider": PROVIDER, "provider_version": versions.pop(),
            "exit_code": exit_code, "report_statuses": dict(statuses),
            "diagnostic_counts": dict(diagnostic_counts),
        },
        "counts": {
            "regex_ids": len(baseline), "candidate_ids": len(ids), "matching_ids": len(common),
            "regex_only_ids": len(regex_only), "candidate_only_ids": len(native_only),
            "named_occurrences": named_occurrences, "colliding_ids": len(collisions),
            "colliding_occurrences_beyond_first": named_occurrences - len(ids),
            "quote_truncated_ids": len({row["id"] for row in truncated}),
            "quote_truncated_occurrences": len(truncated), "interpolated_occurrences": len(interpolated),
            "dynamic_context_occurrences": sum(row["dynamic_context"] for rows in by_id.values() for row in rows),
        },
        "matching_ids_sha256": sha256("".join(f"{test_id}\n" for test_id in common).encode()).hexdigest(),
        "regex_only": regex_only,
        "candidate_only": native_only,
        "collisions": collisions,
        "quote_truncated_occurrences": truncated,
        "interpolated_occurrences": interpolated,
        "limitations": sorted(limitations, key=lambda row: (
            row["file"], row.get("line", 0), row.get("byte_column", 0), row["code"], row["message"],
        )),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lrama_repo", type=Path, help="Lrama.cr checkout with its pinned lrama submodule")
    parser.add_argument("--discover", type=Path, required=True, help="Path to the Chiasmus discovery binary")
    args = parser.parse_args()
    try:
        source, ids, files = load_baseline(args.lrama_repo.resolve())
        binary = args.discover.resolve(strict=True)
        binary_sha256 = sha256(binary.read_bytes()).hexdigest()
        discovery, exit_code = run_discovery(binary, source)
        report = compare(ids, files, discovery, exit_code)
        report["candidate"]["binary_sha256"] = binary_sha256
    except (OSError, ValueError, TypeError, KeyError, AttributeError, subprocess.SubprocessError) as error:
        print(f"comparison failed: {error}", file=sys.stderr)
        return 1

    print(json.dumps(report, indent=2, ensure_ascii=True, sort_keys=True))
    return int(bool(report["candidate_only"] or any(row["reason"] is None for row in report["regex_only"])))


if __name__ == "__main__":
    sys.exit(main())
