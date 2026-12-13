#!/usr/bin/env python3
"""Run the standalone workflow through real subprocesses and isolated fixture stores."""

import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def write_json(path, content):
    path.write_text(json.dumps(content, indent=2) + "\n", encoding="utf-8")
    return path


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def reference(role, path):
    return {"role": role, "locator": path, "scheme": "path"}


def artifact(path):
    return {"path": path.name, "sha256": sha256(path)}


def row(identity, name, status, refs=()):
    return {
        "id": identity,
        "subject": {"kind": "method", "name": name},
        "decision": {"recorded_status": status},
        "references": list(refs),
    }


def manifest(revision, rows):
    return {
        "schema_version": 1,
        "baseline": {
            "source_revision": revision,
            "source_manifest_sha256": hashlib.sha256(revision.encode()).hexdigest(),
            "parser_mode": "regex",
            "parser_version": "1",
            "tool": "fixture",
            "tool_version": "1",
        },
        "scope": {"include_paths": ["src"], "exclude_patterns": []},
        "kinds": ["method"],
        "rows": rows,
    }


def declaration(identity, name):
    return {"id": identity, "name": name, "kind": "method", "file": "fixture", "signature": "()"}


def fixture(root, *, process_fixture=True):
    for directory in ("source", "target", "stage", "elsewhere"):
        (root / directory).mkdir()
    (root / "source/work.txt").write_text("fixture source\n", encoding="utf-8")
    (root / "target/work.txt").write_text("fixture target\n", encoding="utf-8")
    references = [reference("implementation", "work.txt"), reference("test", "collector.sh")]
    old = write_json(root / "old.json", manifest("old", [
        row("exact", "work", "missing", references),
        row("move", "renamed", "partial"),
    ]))
    new = write_json(root / "new.json", manifest("new", [
        row("exact", "work", "missing"),
        row("destination", "renamed", "missing"),
    ]))
    write_json(root / "source.entities.json", {"version": 1, "entities": [declaration("exact", "work")]})
    write_json(root / "target.entities.json", {"version": 1, "entities": [declaration("target", "work")]})
    (root / "rules.yml").write_text("version: 1\n", encoding="utf-8")

    selection = {"id": "suite", "granularity": "suite"}
    target = dict(references[0], path="work.txt", root="target")
    test = dict(references[1], path="collector.sh", root="target")
    policy = {
        "digest_version": 1,
        "id": "exact",
        "version": "1",
        "source_paths": ["work.txt"],
        "targets": [target],
        "requirements": [
            {"criterion": "reviewed_mapping", "check_id": "suite", "selection": selection},
            {"criterion": "executed_test", "check_id": "suite", "selection": selection, "link": test},
        ],
    }
    configuration = {
        "version": 1,
        "source_root": "source",
        "target_root": "target",
        "inventory": {"format": "sqlite", "path": "store"},
        "workflow": {
            "policies": [policy],
            "refresh": {"old_manifest": artifact(old), "new_manifest": artifact(new)},
            "planning": {
                "scope": ["exact"],
                "reconciliation": {"source": "source.entities.json", "target": "target.entities.json", "rules": "rules.yml"},
            },
        },
    }

    if process_fixture:
        tests = {"id": "suite", "collected": 1, "executed": 1, "passed": 1, "skipped": 0}
        (root / "target/collector.sh").write_text(
            "printf '%s\\n' '" + json.dumps({"version": 1, "tests": [tests]}) + "'\n",
            encoding="utf-8",
        )
        check = {
            "id": "suite",
            "tool": {"executable": "/bin/sh", "version": "fixture"},
            "argv": [{"value": "collector.sh", "root": "target"}],
            "selections": [selection],
            "environment": {},
            "working_root": "target",
            "working_path": ".",
            "timeout_nanoseconds": 5_000_000_000,
            "output_limit": 8192,
            "collection_protocol": 1,
        }
        profile = {
            "digest_version": 1,
            "id": "fixture",
            "version": "1",
            "inputs": [
                {"root": "source", "role": "source", "path": "work.txt"},
                {"root": "target", "role": "target", "path": "work.txt"},
                {"root": "target", "role": "test", "path": "collector.sh"},
            ],
            "checks": [check, dict(check, id="fails", argv=[{"value": "-c"}, {"value": "exit 7"}])],
        }
        configuration["workflow"]["verification"] = {
            "receipts": "receipts", "work_directory": "stage", "profile": profile,
        }
    return configuration


class Driver:
    def __init__(self, root, full, core=None, *, env=None, process_fixture=True):
        self.root = root
        self.full = full
        self.core = core
        self.env = env
        self.config = write_json(root / "porting.json", fixture(root, process_fixture=process_fixture))

    def run(self, command, request=None, *, core=False, config=None, exit_status=0, code=None):
        config = self.config if config is None else config
        argv = [(self.core or self.full) if core else self.full, command, "--config", str(config)]
        if request is not None:
            request_path = write_json(self.root / "request.json", dict(request, version=1))
            argv += ["--request", str(request_path)]
        process = subprocess.run(argv, cwd=self.root / "elsewhere", env=self.env, text=True, capture_output=True, timeout=30)
        assert process.returncode == exit_status, (argv, process.returncode, process.stdout, process.stderr)
        if exit_status == 0:
            assert not process.stderr, process.stderr
            envelope = json.loads(process.stdout)
            assert envelope["version"] == 1 and envelope["command"] == command, envelope
            assert envelope["config_sha256"] == sha256(config), envelope
            return envelope["result"]
        assert not process.stdout, process.stdout
        envelope = json.loads(process.stderr)
        assert envelope["version"] == 1 and envelope["command"] == command, envelope
        if code is not None:
            assert envelope["error"]["code"] == code, envelope
        return envelope["error"]


def verify_update(driver, revision):
    update = {"id": "exact", "expected_revision": revision, "operation_id": "update", "patch": {"status": "partial", "notes": "edited"}}
    preview = driver.run("update", dict(update, dry_run=True))
    assert json.loads(preview["after_json"])["decision"] == {"recorded_status": "partial", "notes": "edited"}
    assert driver.run("inventory")["revision"] == revision
    updated = driver.run("update", dict(update, dry_run=False))
    assert updated == driver.run("update", dict(update, dry_run=False))
    driver.run("update", dict(update, operation_id="stale", dry_run=False), exit_status=1, code="revision_conflict")
    revision = updated["after_revision"]
    driver.run("update", dict(update, expected_revision=revision, operation_id="forged", patch={"status": "ported"}, dry_run=False),
               exit_status=1, code="invalid_patch")
    return revision


def verify_workflow(driver):
    root = driver.root
    project_seed = {"store": "project", "seed": "old.json", "completion": True, "reviewed_migration": True}

    if driver.core is not None:
        driver.run("initialize", project_seed, core=True, exit_status=3, code="capability_unavailable")
    driver.run("inventory", exit_status=1, code="missing_store")
    refresh = driver.run("refresh", core=True)
    assert refresh["proposal"]["retirements"] == ["move"]
    assert refresh["proposal"]["additions"] == ["destination"]
    config = json.loads(driver.config.read_text(encoding="utf-8"))
    tampered = copy.deepcopy(config)
    tampered["workflow"]["refresh"]["new_manifest"]["sha256"] = "0" * 64
    tampered_path = write_json(root / "tampered.json", tampered)
    driver.run("refresh", config=tampered_path, core=True, exit_status=1, code="invalid_baseline")
    assert not (root / "store").exists() and not (root / "receipts").exists()

    revision = driver.run("initialize", project_seed)["revision"]
    assert revision["number"] == 0
    driver.run("initialize", project_seed, exit_status=1, code="store_exists")
    driver.run("verify", {"id": "exact", "expected_revision": revision, "check_ids": ["suite"]},
               exit_status=1, code="missing_store")
    assert not (root / "receipts").exists()
    assert driver.run("initialize", {"store": "receipts"})["revision"] == revision

    revision = verify_update(driver, revision)

    failed = driver.run("verify", {"id": "exact", "expected_revision": revision, "check_ids": ["fails"]},
                        exit_status=1, code="verification_failed")["details"]
    assert not failed["eligible"]
    assert len(failed["evidence_sha256"]) == 64
    assert failed["receipt"]["checks"][0]["status"] == "execution_failed"
    missing = driver.run("check", {"id": "exact", "evidence": failed["evidence_sha256"]})
    assert not missing["eligible"]
    assert any(
        item["criterion"] == "verification" and item["status"] == "unmet"
        for item in missing["assessment"]["findings"]
    ), missing
    driver.run("check", {"id": "unknown"}, exit_status=1, code="missing_id")
    result = driver.run("verify", {"id": "exact", "expected_revision": revision, "check_ids": ["suite"]})
    evidence = result["evidence_sha256"]
    assert result["eligible"] and len(evidence) == 64
    checked = driver.run("check", {"id": "exact", "evidence": evidence})
    assert checked["eligible"] and all(item["status"] == "satisfied" for item in checked["assessment"]["findings"])

    structural = driver.run("reconcile")
    assert structural["status"] == "analyzed" and structural["mappings"][0]["status"] == "matched"
    plan = driver.run("plan", {"evidence": {"exact": evidence}})
    assert plan["units"][0]["state"] == "satisfied"
    assert plan == driver.run("plan", {"evidence": {"exact": evidence}})
    assert driver.run("plan")["units"][0]["state"] == "blocked"

    complete = {"id": "exact", "expected_revision": revision, "operation_id": "complete", "evidence": evidence}
    (root / "target/work.txt").write_text("changed before certification\n", encoding="utf-8")
    driver.run("complete", dict(complete, dry_run=False), exit_status=1, code="completion_rejected")
    assert driver.run("inventory")["revision"] == revision
    (root / "target/work.txt").write_text("fixture target\n", encoding="utf-8")
    preview = driver.run("complete", dict(complete, dry_run=True))
    assert json.loads(preview["after_json"])["decision"]["recorded_status"] == "ported"
    assert driver.run("inventory")["revision"] == revision
    completed = driver.run("complete", dict(complete, dry_run=False))
    assert completed["evidence_sha256"] == evidence
    assert completed == driver.run("complete", dict(complete, dry_run=False))
    assert driver.run("check", {"id": "exact"})["eligible"]
    revision = completed["after_revision"]

    (root / "target/work.txt").write_text("changed after proof\n", encoding="utf-8")
    stale = driver.run("check", {"id": "exact", "evidence": evidence})
    assert not stale["eligible"]
    assert any(
        item["criterion"] == "verification" and item["status"] == "stale" and item["freshness"]["reason"] == "inputs_changed"
        for item in stale["assessment"]["findings"]
    ), stale
    assert driver.run("plan", {"evidence": {"exact": evidence}})["units"][0]["state"] == "blocked"

    migration = {
        "old_id": "move",
        "new_id": "destination",
        "proposal_sha256": refresh["proposal_sha256"],
        "reviewer": "fixture reviewer",
        "basis": "Compared the retired and added declarations",
        "mappings": [{"old_id": "move", "new_id": "destination"}],
        "expected_revision": revision,
        "operation_id": "publish",
    }
    driver.run("migrate", dict(migration, proposal_sha256="1" * 64, dry_run=False), exit_status=1, code="invalid_migration")
    preview = driver.run("migrate", dict(migration, dry_run=True))
    assert preview["plan"]["proposal"] == refresh["proposal"]
    assert driver.run("inventory")["revision"] == revision
    migrated = driver.run("migrate", dict(migration, dry_run=False))
    assert migrated == driver.run("migrate", dict(migration, dry_run=False))
    assert driver.run("inventory", {"id": "destination"})["row"]["decision"]["recorded_status"] == "partial"
    driver.run("inventory", {"id": "move"}, exit_status=1, code="missing_id")

    config["workflow"]["planning"]["scope"] = ["move"]
    retired_config = write_json(root / "retired.json", config)
    error = driver.run("plan", config=retired_config, exit_status=1, code="unknown_scope")
    assert any(diagnostic["code"] == "retired_identity" for diagnostic in error["details"]["diagnostics"]), error
    config["inventory"] = {"format": "json", "path": "old.json"}
    config["workflow"]["planning"]["scope"] = ["exact"]
    read_only_config = write_json(root / "read_only.json", config)
    assert driver.run("plan", core=True, config=read_only_config)["units"][0]["state"] == "blocked"
    if driver.core is not None:
        driver.run("verify", {"id": "exact", "expected_revision": revision, "check_ids": ["suite"]},
                   core=True, exit_status=3, code="capability_unavailable")
    bad_fields = copy.deepcopy(config)
    bad_fields["workflow"]["planning"]["scoop"] = ["exact"]
    bad_fields_config = write_json(root / "bad_fields.json", bad_fields)
    driver.run("plan", core=True, config=bad_fields_config, exit_status=2, code="invalid_configuration")
    write_json(root / "source.entities.json", {"version": 1, "entities": []})
    report = driver.run("reconcile", core=True, config=read_only_config,
                        exit_status=1, code="reconciliation_unavailable")["details"]
    assert report["status"] == "no_evidence" and not report["mappings"], report
    config["workflow"]["planning"]["scope"] = []
    empty_config = write_json(root / "empty.json", config)
    driver.run("plan", core=True, config=empty_config, exit_status=2, code="invalid_scope")
    assert sha256(root / "old.json") == config["workflow"]["refresh"]["old_manifest"]["sha256"]
    assert sha256(root / "new.json") == config["workflow"]["refresh"]["new_manifest"]["sha256"]
    assert not list((root / "stage").iterdir()), "Verification staging leaked"


def main():
    full, core = (str(Path(binary).resolve()) for binary in sys.argv[1:])
    with TemporaryDirectory(prefix="porting workflow %+ ") as directory:
        verify_workflow(Driver(Path(directory), full, core))
    print("Porting CLI workflow passed for fixture verification, completion, migration and planning")


if __name__ == "__main__":
    main()
