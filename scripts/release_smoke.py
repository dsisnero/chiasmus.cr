#!/usr/bin/env python3
"""Exercise an unpacked Chiasmus release as a complete parity toolchain."""

from __future__ import annotations

import argparse
import csv
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

if __package__:
    from .release_manifest import MANIFEST_NAME, ManifestError, platform_parts
    from .test_porting_cli_workflows import Driver, sha256, verify_update, verify_workflow, write_json
else:
    from release_manifest import MANIFEST_NAME, ManifestError, platform_parts
    from test_porting_cli_workflows import Driver, sha256, verify_update, verify_workflow, write_json


SOURCES = {
    "java": ("Widget.java", "class Widget { int size() { return 1; } }\n"),
    "go": ("widget.go", "package sample\ntype Widget struct{}\ntype Mode int\nfunc (w Widget) Size() int { return 1 }\n"),
}
CRYSTAL = "class Widget\n  def size : Int32\n    1\n  end\nend\n"


def success_message(language: str) -> str:
    return f"{language} - Crystal release smoke passed"


def advertises_porting(root: Path) -> bool:
    manifest = root / MANIFEST_NAME
    if not manifest.exists():
        return False
    try:
        capabilities = json.loads(manifest.read_text(encoding="utf-8"))["capabilities"]
        porting = capabilities.get("porting", [])
        if not isinstance(porting, list):
            raise ValueError("capabilities.porting must be an array")
    except (AttributeError, KeyError, TypeError, ValueError) as error:
        raise RuntimeError(f"Invalid toolchain manifest capabilities: {error}") from error
    return "cli-v1" in porting


def resolve_tools(root: Path, platform: str) -> dict[str, str]:
    root = root.resolve(strict=True)
    if not root.is_dir():
        raise RuntimeError(f"package root is not a directory: {root}")
    grammar_dir = root / "grammars"
    try:
        resolved_grammar_dir = grammar_dir.resolve(strict=True)
    except FileNotFoundError as error:
        raise RuntimeError(f"package grammar directory is missing: {grammar_dir}") from error
    if (not resolved_grammar_dir.is_relative_to(root) or not resolved_grammar_dir.is_dir()
            or not any(path.is_file() for path in resolved_grammar_dir.rglob("*"))):
        raise RuntimeError(f"package grammar directory is missing or empty: {grammar_dir}")

    suffix = ".exe" if platform.startswith("windows-") else ""
    tools = {}
    names = ["discover", "facts", "parity", "plan", "complete"]
    if advertises_porting(root):
        names.append("porting")
    for name in names:
        candidate = root / f"chiasmus-{name}{suffix}"
        try:
            executable = candidate.resolve(strict=True)
        except FileNotFoundError as error:
            raise RuntimeError(f"package executable is missing: {candidate}") from error
        if not executable.is_relative_to(root) or not executable.is_file():
            raise RuntimeError(f"package executable does not resolve to a file inside the package: {candidate}")
        if (os.name != "nt" and not platform.startswith("windows-")
                and not os.access(executable, os.X_OK)):
            raise RuntimeError(f"package executable is not executable: {candidate}")
        tools[name] = str(executable)
    return tools


def check_cli_options(help_output: dict[str, str]) -> None:
    required = {
        "discover": ("--cache-dir", "--surface", "--format"),
        "facts": ("--cache-dir", "--declarations-out"),
        "parity": ("--source-declarations", "--target-declarations", "--bundle-dir", "--cache-dir"),
    }
    for tool, options in required.items():
        missing = [option for option in options if option not in help_output[tool]]
        if missing:
            raise RuntimeError(f"{tool} is missing required release options: {', '.join(missing)}")


def run(command: list[str], env: dict[str, str], cwd: Path,
        output: Path | None = None, expected_code: int = 0) -> str:
    result = subprocess.run(command, env=env, cwd=cwd, capture_output=True, text=True, check=False, timeout=180)
    if result.returncode != expected_code:
        raise RuntimeError(f"{' '.join(command)} failed ({result.returncode}): {result.stderr}")
    if output:
        output.write_text(result.stdout, encoding="utf-8")
    return result.stdout


def isolated_environment(root: Path, scratch: Path) -> dict[str, str]:
    environment = {key: value for key, value in os.environ.items()
                   if not key.startswith(("CHIASMUS_", "XDG_", "PORTING_", "TREE_SITTER_MANAGER_"))}
    for key, name in (("HOME", "home"), ("USERPROFILE", "home"),
                      ("XDG_CONFIG_HOME", "config"), ("XDG_CACHE_HOME", "cache"),
                      ("XDG_DATA_HOME", "data"), ("XDG_STATE_HOME", "state"),
                      ("XDG_RUNTIME_DIR", "runtime"), ("APPDATA", "config"),
                      ("LOCALAPPDATA", "cache"), ("TMPDIR", "tmp"),
                      ("TMP", "tmp"), ("TEMP", "tmp")):
        directory = scratch / name
        directory.mkdir(mode=0o700, exist_ok=True)
        environment[key] = str(directory)
    environment["XDG_CONFIG_DIRS"] = environment["XDG_CONFIG_HOME"]
    environment["XDG_DATA_DIRS"] = environment["XDG_DATA_HOME"]
    environment["CHIASMUS_GRAMMAR_DIR"] = str(root / "grammars")
    return environment


def check_discovery(text: str, expected: set[str], *, expected_ids: frozenset[str] = frozenset()) -> None:
    rows = [line.split("\t") for line in text.splitlines()
            if line.strip() and not line.startswith("#")]
    if not rows or any(len(row) != 5 or row[4] != "parser=tree-sitter" for row in rows):
        raise RuntimeError("discovery lacks tree-sitter provenance")
    names = {row[0].rsplit("::", 1)[-1] for row in rows}
    if not expected <= names:
        raise RuntimeError(f"discovery missing expected symbols: {expected - names}")
    ids = {row[0] for row in rows}
    if not expected_ids <= ids:
        raise RuntimeError(f"discovery missing expected IDs: {expected_ids - ids}")


def check_declarations(path: Path, expected: set[str]) -> None:
    declarations = [declaration for line in path.read_text(encoding="utf-8").splitlines()
                    if line.strip() for declaration in json.loads(line)["declarations"]]
    if not declarations or any(item.get("extraction_method") != "tree_sitter_ast"
                               for item in declarations):
        raise RuntimeError(f"{path.name} lacks tree-sitter provenance")
    if not expected <= {item["name"] for item in declarations}:
        raise RuntimeError(f"{path.name} missing expected declarations")


def report_rows(path: Path) -> list[dict[str, str]]:
    content = "\n".join(line for line in path.read_text(encoding="utf-8").splitlines()
                        if line.strip() and not line.startswith("#"))
    return list(csv.DictReader(io.StringIO(content), delimiter="\t"))


def check_reports(report: Path, language: str) -> None:
    mappings = report_rows(report / "maps.tsv")
    surfaces = report_rows(report / "surfaces.tsv")
    method = "Size" if language == "go" else "size"
    for source_name, target_name in (("Widget", "Widget"), (f"Widget.{method}", "Widget.size")):
        matches = [row for row in mappings if row.get("source_name") == source_name
                   and row.get("target_name") == target_name and row.get("status") == "matched"
                   and row.get("source_id") not in (None, "", "-")
                   and row.get("target_id") not in (None, "", "-")]
        if len(matches) != 1:
            raise RuntimeError(f"{language} missing matched mapping {source_name} -> {target_name}")
        if source_name != "Widget":
            mapping = matches[0]
            if not any(row.get("source_id") == mapping["source_id"]
                       and row.get("target_id") == mapping["target_id"]
                       and row.get("status") == "surface_match"
                       and row.get("source_arity") == row.get("target_arity") == "0"
                       for row in surfaces):
                # Return type names differ without conversion rules (int vs Int32).
                raise RuntimeError(f"{language} missing zero-arity surface match for {source_name}")
    for name in ("maps.pl", "port-concepts.jsonl"):
        if not (report / name).read_text(encoding="utf-8").strip():
            raise RuntimeError(f"{language} reconciliation wrote empty {name}")


def check_ruby_facts(binary: str, environment: dict[str, str], scratch: Path) -> None:
    source = scratch / "ruby"
    source.mkdir()
    (source / "worker.rb").write_text(
        "module Demo\n  class Worker\n    def run\n    end\n\n    def self.build\n    end\n  end\nend\n",
        encoding="utf-8",
    )
    facts = run(
        [binary, "--language", "ruby", "--dir", "ruby",
         "--cache-dir", str(scratch / "cache" / "extraction")],
        environment, scratch,
    )
    expected = {
        "defines('ruby/worker.rb', 'Demo', interface, 1, 9).",
        "defines('ruby/worker.rb', 'Worker', class, 2, 8).",
        "defines('ruby/worker.rb', run, method, 3, 4).",
        "defines('ruby/worker.rb', build, method, 6, 7).",
        "qualified_name('ruby/worker.rb', run, 'Worker.run').",
        "qualified_name('ruby/worker.rb', build, 'Worker.build').",
    }
    missing = expected - set(facts.replace("ruby\\worker.rb", "ruby/worker.rb").splitlines())
    if missing:
        raise RuntimeError(f"Ruby facts missing expected clauses: {', '.join(sorted(missing))}")


def check_rspec_output(stdout: str, status: str, examples: list[str],
                       diagnostics: dict[str, int]) -> dict:
    path = "spec/account_spec.rb"
    try:
        result = json.loads(stdout)
        report, = result["test_reports"]
        provider, = report["providers"]
        items = result["items"]
        if (result["schema_version"], result["surface"], result["parser_mode"]) != (1, "tests", "tree-sitter"):
            raise RuntimeError("RSpec discovery returned an unexpected JSON schema or parser")
        if (report["file_path"], report["language"], report["status"], provider["status"]) != (path, "ruby", status, status):
            raise RuntimeError("RSpec discovery returned an unexpected file or status")
        if provider["descriptor"] != {"id": "chiasmus.rspec", "version": "1", "language": "ruby", "surface": "tests"}:
            raise RuntimeError("RSpec discovery lacks the expected versioned provider")
        projected = list(dict.fromkeys(examples))
        rows = [(item["id"], item["kind"], item["scope"], item["file"]) for item in items]
        if rows != [(f"{path}::test::{name}", "test", "test", path) for name in projected]:
            raise RuntimeError("RSpec discovery returned unexpected test IDs")
        candidates = provider["candidates"]
        if ([candidate["name"] for candidate in candidates] != examples
                or [candidate["span"]["start_line"] for candidate in candidates] != list(range(2, 2 + len(examples)))
                or [item["span"] for item in items] != [candidates[examples.index(name)]["span"] for name in projected]):
            raise RuntimeError("RSpec discovery failed to preserve example occurrences and spans")
        findings = provider["diagnostics"]
        if (len(findings) != len(diagnostics)
                or {finding["code"]: finding["span"]["start_line"] for finding in findings} != diagnostics):
            raise RuntimeError("RSpec discovery returned unexpected diagnostics")
    except (IndexError, KeyError, TypeError, ValueError) as error:
        raise RuntimeError(f"RSpec discovery returned malformed JSON: {error}") from error
    return result


def check_rspec_discovery(binary: str, environment: dict[str, str], scratch: Path) -> None:
    for fixture, status, expected_code, examples, diagnostics in (
        ("complete", "ok", 0, ["opens"], {}),
        ("partial", "partial", 2, ["opens", "opens", "changes #{kind}"],
         {"test_id_collision": 3, "rspec_dynamic_description": 4}),
    ):
        root = scratch / "rspec" / fixture
        spec = root / "spec"
        spec.mkdir(parents=True)
        declarations = "".join(f'  it("{name}") {{}}\n' for name in examples)
        (spec / "account_spec.rb").write_text('RSpec.describe("Account") do\n' + declarations + "end\n",
                                             encoding="utf-8")
        command = [binary, "--language", "ruby", "--dir", str(root), "--parser", "tree-sitter",
                   "--surface", "tests", "--format", "json"]
        result = check_rspec_output(run(command, environment, scratch, expected_code=expected_code),
                                    status, examples, diagnostics)
        command += ["--cache-dir", str(scratch / "cache" / "extraction")]
        for _ in range(2):
            cached = check_rspec_output(run(command, environment, scratch, expected_code=expected_code),
                                        status, examples, diagnostics)
            if cached != result:
                raise RuntimeError("RSpec discovery changed through the shared cache")


def check_planning(tool, environment: dict[str, str], scratch: Path) -> None:
    fixture = scratch / "planning"
    fixture.mkdir()
    source_id = "src/api.ts::function::smoke"
    facts = fixture / "source.pl"
    facts.write_text("defines('src/api.ts', smoke, function, 1, 0).\nentry_point(smoke).\n",
                     encoding="utf-8")
    inventory = fixture / "inventory.tsv"
    parity = fixture / "parity.tsv"
    for complete in (False, True):
        status = "ported" if complete else "missing"
        inventory.write_text(
            "# source_id\tkind\tstatus\tcrystal_refs\ttarget_symbol\ttest_refs\tnotes\n"
            f"{source_id}\tfunction\t{status}\tsrc/api.cr:1\tsmoke\tspec/api_spec.cr:1\t-\n",
            encoding="utf-8",
        )
        parity.write_text(
            "# parser_mode=fixture\n"
            "# source_id\tkind\tinventory_status\tmatch_status\tconfidence\tcrystal_name\t"
            "crystal_kind\tcrystal_path\tbasis\tstructural_status\tstructural_details\tnotes\n"
            f"{source_id}\tfunction\t{status}\tmatched\t100\tsmoke\tfunction\t"
            "src/api.cr\texplicit\tstructural_match\t-\t-\n", encoding="utf-8",
        )
        ranked = json.loads(run(
            [tool("plan"), "rank", "--facts", str(facts), "--inventory", str(inventory),
             "--parity-report", str(parity), "--format", "json"], environment, scratch))
        if not any(row.get("name") == "smoke" and row.get("file") == "src/api.ts"
                   for row in ranked.get("reports", [])):
            raise RuntimeError("plan rank omitted fixture symbol")
        command = [tool("complete"), "--inventory", str(inventory), "--source-facts", str(facts),
                   "--parity-report", str(parity), "--root", str(fixture)]
        result = run(command, environment, scratch, expected_code=0 if complete else 2)
        expected = {"status": "complete" if complete else "incomplete",
                    "complete_count": str(int(complete)), "incomplete_count": str(int(not complete))}
        if dict(line.split("\t") for line in result.splitlines() if line.strip()) != expected:
            raise RuntimeError("complete returned incorrect status/counts")
        for query in ("complete", "incomplete"):
            result = run(command + ["--query", query, "--format", "ids"], environment, scratch)
            wanted = [source_id] if (query == "complete") == complete else []
            if result.splitlines() != wanted:
                raise RuntimeError(f"complete --query {query} returned incorrect IDs")


def check_porting_capabilities(output: str, process_supported: bool) -> None:
    commands = {"inventory", "refresh", "reconcile", "plan", "discover", "typed",
                "initialize", "update", "migrate"}
    if process_supported:
        commands.update(("verify", "check", "complete"))
    try:
        envelope = json.loads(output)
        result = envelope["result"]
        if (envelope["version"], envelope["command"], result["protocol_version"], result["capability"]) != (
            1, "capabilities", 1, "porting.cli-v1",
        ):
            raise ValueError("unexpected Porting capability protocol")
        for name in ("native_discovery", "typed_extraction", "sqlite", "process_backend"):
            if result[name] is not True:
                raise ValueError(f"missing packaged backend {name}")
        if result["process_verification"] is not process_supported:
            raise ValueError("incorrect platform process verification capability")
        if sorted(result["commands"]) != sorted(commands):
            raise ValueError("incorrect packaged command set")
    except (KeyError, TypeError, ValueError) as error:
        raise RuntimeError(f"Porting capabilities: {error}") from error


def check_porting_native(driver: Driver, grammar_dir: Path, extension: str) -> None:
    grammar = grammar_dir / f"libtree-sitter-crystal.{extension}"
    if not grammar.is_file():
        raise RuntimeError(f"packaged Crystal grammar missing: {grammar}")
    logical = "src/widget.cr"
    source = driver.root / "source" / logical
    source.parent.mkdir()
    (source.parent / "excluded.cr").write_text("class Excluded; end\n", encoding="utf-8")
    source.write_text("class Widget\n  def size(value : Int32) : Int32\n    value\n  end\nend\n", encoding="utf-8")
    before = sha256(source)
    config = {
        "version": 1,
        "source_root": "source",
        "target_root": "target",
        "inventory": {"format": "json", "path": "old.json"},
        "native": {
            "parser": "tree-sitter",
            "registrations": [{"extension": ".cr", "logical_language": "crystal", "grammar_language": "crystal"}],
            "grammar_directories": {"crystal": str(grammar_dir)},
            "scope": {"root": "source", "language": "crystal", "include_paths": ["src", logical],
                      "exclude_patterns": ["src/excluded.cr"]},
            "typed_cache": {"directory": "typed-cache", "repo_key": "fixture"},
        },
    }
    configured = write_json(driver.root / "native.json", config)
    row = driver.run("inventory", {"id": "exact"}, config=configured)["row"]
    assert row["id"] == "exact" and row["decision"]["recorded_status"] == "missing", row
    discovery = driver.run("discover", config=configured)
    assert discovery["parser_mode"] == "tree-sitter", discovery
    assert {item["file"] for item in discovery["items"]} == {logical}, discovery
    assert any(item["name"] == "Widget.size" for item in discovery["items"]), discovery
    cold, = driver.run("typed", config=configured)["files"]
    warm, = driver.run("typed", config=configured)["files"]
    assert cold.pop("cache_hit") is False and warm.pop("cache_hit") is True, (cold, warm)
    assert cold == warm and cold["path"] == logical, (cold, warm)
    assert cold["discovery_items"] == discovery["items"], cold
    assert any(item["name"] == "size" and item["return_type"]["name"] == "Int32"
               for item in cold["surfaces"]), cold
    assert "signature(" in cold["declaration_facts"], cold
    assert (driver.root / "typed-cache/fixture/graph-cache.sqlite3").is_file()
    assert sha256(source) == before, "Porting modified fixture source"


def check_porting_without_process(driver: Driver) -> None:
    old = driver.root / "old.json"
    new = driver.root / "new.json"
    before = sha256(old), sha256(new)
    driver.run("inventory", exit_status=1, code="missing_store")
    refresh = driver.run("refresh")["proposal"]
    assert refresh["retirements"] == ["move"] and refresh["additions"] == ["destination"], refresh
    revision = driver.run("initialize", {"store": "project", "seed": "old.json"})["revision"]
    assert revision["number"] == 0, revision
    revision = verify_update(driver, revision)
    row = driver.run("inventory", {"id": "exact"})["row"]
    assert row["decision"] == {"recorded_status": "partial", "notes": "edited"}, row
    structural = driver.run("reconcile")
    assert structural["status"] == "analyzed" and structural["mappings"][0]["status"] == "matched", structural
    units = driver.run("plan")["units"]
    assert len(units) == 1 and units[0]["state"] == "blocked", units

    request = {"id": "exact", "expected_revision": revision}
    for command, payload in (
        ("verify", dict(request, check_ids=["suite"])),
        ("check", {"id": "exact"}),
        ("complete", dict(request, operation_id="complete", evidence="a" * 64, dry_run=False)),
    ):
        driver.run(command, payload, exit_status=3, code="capability_unavailable")
    assert driver.run("inventory")["revision"] == revision
    assert (sha256(old), sha256(new)) == before, "Porting modified reviewed fixture inputs"
    assert not (driver.root / "receipts").exists() and not list((driver.root / "stage").iterdir())


def check_packaged_porting(binary: str, platform: str, grammar_dir: Path,
                           environment: dict[str, str], scratch: Path) -> None:
    system, _, extension = platform_parts(platform)
    process_supported = system != "windows"
    check_porting_capabilities(run([binary, "capabilities"], environment, scratch), process_supported)
    project = scratch / "porting-project"
    project.mkdir()
    driver = Driver(project, binary, env=environment, process_fixture=process_supported)
    try:
        check_porting_native(driver, grammar_dir, extension)
        if process_supported:
            verify_workflow(driver)
        else:
            check_porting_without_process(driver)
    except (AssertionError, KeyError, TypeError, ValueError) as error:
        raise RuntimeError(f"Packaged Porting workflow failed: {error}") from error
    print("packaged Porting release smoke passed")


def smoke(root: Path, platform: str) -> None:
    tools = resolve_tools(root, platform)
    tool = tools.__getitem__
    with tempfile.TemporaryDirectory(prefix="chiasmus-release-smoke-") as temporary:
        scratch = Path(temporary).resolve()
        environment = isolated_environment(Path(tools["discover"]).parent, scratch)
        help_output = {name: run([tool(name), "--help"], environment, scratch)
                       for name in ("discover", "facts", "parity", "plan", "complete")}
        check_cli_options(help_output)
        if "porting" in tools:
            check_packaged_porting(tool("porting"), platform, root.resolve() / "grammars", environment, scratch)
        parity_cache_args = ["--cache-dir", str(scratch / "cache" / "parity")]
        check_planning(tool, environment, scratch)
        check_ruby_facts(tool("facts"), environment, scratch)
        print("ruby facts release smoke passed")
        check_rspec_discovery(tool("discover"), environment, scratch)
        print("RSpec discovery release smoke passed")
        target = scratch / "crystal"
        target.mkdir()
        (target / "widget.cr").write_text(CRYSTAL, encoding="utf-8")
        for language, (filename, content) in SOURCES.items():
            source = scratch / language
            source.mkdir()
            (source / filename).write_text(content, encoding="utf-8")
            discovered = run(
                [tool("discover"), "--language", language, "--dir", str(source), "--parser", "tree-sitter",
                 "--cache-dir", str(scratch / "cache" / "extraction")],
                environment, scratch,
            )
            method = "Size" if language == "go" else "size"
            expected_ids = frozenset({"widget.go::type::Mode"}) if language == "go" else frozenset()
            check_discovery(discovered, {"Widget", f"Widget.{method}"}, expected_ids=expected_ids)
            report = scratch / f"{language}-report"
            report.mkdir()
            source_facts = report / "source.pl"
            target_facts = report / "target.pl"
            source_declarations = report / "source.jsonl"
            target_declarations = report / "target.jsonl"
            for lang, directory, facts, declarations in (
                (language, source, source_facts, source_declarations),
                ("crystal", target, target_facts, target_declarations),
            ):
                run(
                    [tool("facts"), "--language", lang, "--dir", str(directory),
                     "--declarations-out", str(declarations),
                     "--cache-dir", str(scratch / "cache" / "extraction")],
                    environment, scratch,
                    facts,
                )
                if not facts.stat().st_size or not declarations.stat().st_size:
                    raise RuntimeError(f"{lang} facts or typed declarations are empty")
                check_declarations(declarations, {"Widget", "size" if lang == "crystal" else method})
            run(
                [tool("parity"), "--source-facts", str(source_facts),
                 "--crystal-facts", str(target_facts),
                 "--source-declarations", str(source_declarations),
                 "--target-declarations", str(target_declarations),
                 "--bundle-dir", str(report)] + parity_cache_args,
                environment, scratch,
            )
            check_reports(report, language)
            print(success_message(language))

        rust = scratch / "rust"
        rust.mkdir()
        rust_source = "\n".join(
            f"pub fn f_{index}(x: usize) -> usize {{ x + {index} }}"
            for index in range(10_000)
        )
        (rust / "large.rs").write_text(rust_source, encoding="utf-8")
        discovered = run(
            [tool("discover"), "--language", "rust", "--dir", str(rust), "--parser", "tree-sitter"],
            environment, scratch,
        )
        check_discovery(discovered, {"f_0", "f_9999"})
        print("rust release smoke passed")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("--platform", required=True)
    arguments = parser.parse_args()
    try:
        smoke(arguments.root, arguments.platform)
    except (ManifestError, OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"release smoke: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
