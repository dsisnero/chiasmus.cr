#!/usr/bin/env python3
"""Exercise actual standalone CLI binaries without the application dependency tree."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


NATIVE_SHARDS = ("tree_sitter", "tree-sitter-manager", "dir-walk")
SQLITE_SHARDS = ("sqlite3", "db")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def invoke(binary, command, *arguments, cwd, status=0, error=None, env=None):
    completed = subprocess.run(
        [str(binary), command, *map(str, arguments)], cwd=cwd, env=env,
        capture_output=True, text=True, check=False,
    )
    assert completed.returncode == status, (completed.args, completed.returncode, completed.stdout, completed.stderr)
    if error:
        assert not completed.stdout, completed.stdout
        envelope = json.loads(completed.stderr)
        assert envelope["error"]["code"] == error, envelope
    else:
        assert not completed.stderr, completed.stderr
        envelope = json.loads(completed.stdout)
    assert envelope["version"] == 1 and envelope["command"] == command, envelope
    return envelope


def grammar_directory(repo, language):
    root = Path(os.environ.get("PORTING_DISCOVERY_GRAMMAR_DIR") or repo / "grammars")
    for library in sorted(root.rglob(f"libtree-sitter-{language}.*")):
        if library.suffix in (".dylib", ".so", ".dll"):
            return library.resolve().parent
    raise RuntimeError(f"No prebuilt {language} grammar in {root}")


def run_fixture(repo, root, env, core, native, full):
    source = root / "configuration" / "root"
    source.mkdir(parents=True)
    fixture_inventory = repo / "spec/testdata/porting/reconciliation/inventory.tsv"
    inventory = source / "ledger.tsv"
    shutil.copyfile(fixture_inventory, inventory)
    config = source.parent / "porting.json"
    source_file = source / "contract.cr"
    source_file.write_text("module Fixture\n  def self.active?(flag : Bool) : Bool\n    flag\n  end\nend\n")
    (source / "excluded.cr").write_text("module Excluded\nend\n")

    settings = {
        "version": 1, "source_root": "root", "target_root": "root",
        "inventory": {"format": "legacy_tsv", "path": "root/ledger.tsv"},
        "native": {
            "parser": "tree-sitter",
            "registrations": [{"extension": ".cr", "logical_language": "crystal", "grammar_language": "crystal"}],
            "grammar_directories": {"crystal": str(grammar_directory(repo, "crystal"))},
            "scope": {"root": "source", "language": "crystal", "include_paths": ["."], "exclude_patterns": ["excluded.cr"]},
        },
    }

    def save():
        config.write_text(json.dumps(settings), encoding="utf-8")

    save()
    unchanged = {path: digest(path) for path in (source_file, inventory)}
    calls = {"cwd": root, "env": env}
    result = invoke(core, "inventory", "--config", config, **calls)
    assert result["config_sha256"] == digest(config), result
    assert result["result"]["provenance"]["sha256"] == unchanged[inventory], result
    document = json.loads(result["result"]["document_json"])
    assert len(document["rows"]) == result["result"]["row_count"] > 0, result
    request = root / "request.json"
    first_id = document["rows"][0]["id"]
    request.write_text(json.dumps({"version": 1, "id": first_id}), encoding="utf-8")
    row = invoke(core, "inventory", "--config", config, "--request", request, **calls)["result"]["row"]
    assert row["id"] == first_id, row
    invoke(core, "discover", "--config", config, status=3, error="capability_unavailable", **calls)
    invoke(native, "typed", "--config", config, status=3, error="capability_unavailable", **calls)

    discovery = invoke(native, "discover", "--config", config, **calls)["result"]
    items = discovery["items"]
    assert discovery["parser_mode"] == "tree-sitter" and items, discovery
    assert {row["file"] for row in items} == {"contract.cr"}, discovery
    assert any(row["name"].endswith("active?") for row in items), discovery
    typed = invoke(full, "typed", "--config", config, **calls)["result"]["files"]
    assert len(typed) == 1 and typed[0]["path"] == "contract.cr", typed
    assert typed[0]["discovery_items"] == items, typed
    surface = next(surface for surface in typed[0]["surfaces"] if surface["name"] == "active?")
    assert surface["params"][0]["type"]["name"] == "Bool", surface
    assert surface["return_type"]["name"] == "Bool", surface
    assert surface["symbol_id"] in {row["occurrence_id"] for row in typed[0]["declarations"]}, typed
    assert "signature(" in typed[0]["declaration_facts"], typed
    assert not typed[0]["cache_hit"]

    native_options = settings["native"]
    native_options["typed_cache"] = {"directory": "../typed-cache", "repo_key": "fixture"}
    save()
    invoke(native, "discover", "--config", config, status=3, error="capability_unavailable", **calls)
    cold = invoke(full, "typed", "--config", config, **calls)["result"]["files"][0]
    warm = invoke(full, "typed", "--config", config, **calls)["result"]["files"][0]
    assert not cold.pop("cache_hit") and warm.pop("cache_hit"), (cold, warm)
    assert cold == warm, (cold, warm)
    assert (root / "typed-cache/fixture/graph-cache.sqlite3").exists()
    native_options.pop("typed_cache")
    save()
    unreadable = source / "unreadable"
    unreadable.mkdir()
    if os.geteuid() != 0:
        unreadable.chmod(0)
        try:
            invoke(native, "discover", "--config", config, status=1, error="scope_read_failed", **calls)
        finally:
            unreadable.chmod(0o700)
    native_options["scope"]["exclude_patterns"] = ["."]
    save()
    invoke(native, "discover", "--config", config, status=1, error="empty_scope", **calls)
    native_options["scope"]["exclude_patterns"] = []
    native_options["scope"]["include_paths"] = ["C:/contract.cr"]
    save()
    invoke(native, "discover", "--config", config, status=2, error="invalid_configuration", **calls)
    external = root / "outside.cr"
    external.write_text("module Outside; end\n")
    (source / "escape.cr").symlink_to(external)
    native_options["scope"]["include_paths"] = ["escape.cr"]
    save()
    invoke(native, "discover", "--config", config, status=2, error="invalid_configuration", **calls)
    native_options["scope"]["include_paths"] = ["contract.cr"]
    native_options["grammar_directories"] = {}
    save()
    invoke(native, "discover", "--config", config, status=3, error="grammar_unavailable", **calls)
    native_options["parser"] = "regex"
    save()
    invoke(native, "discover", "--config", config, status=3, error="unsupported_parser", **calls)
    ruby_source = source / "account_spec.rb"
    shutil.copyfile(repo / "spec/testdata/porting/native_discovery/account_spec.rb", ruby_source)
    native_options["parser"] = "tree-sitter"
    native_options["registrations"] = [{"extension": ".rb", "logical_language": "ruby", "grammar_language": "ruby"}]
    native_options["grammar_directories"] = {"ruby": str(grammar_directory(repo, "ruby"))}
    native_options["scope"]["language"] = "ruby"
    native_options["scope"]["include_paths"] = ["account_spec.rb"]
    save()
    ruby = invoke(native, "discover", "--config", config, **calls)["result"]
    assert [item["id"] for item in ruby["items"] if item["kind"] in ("reference.call_sel", "test")] == [
        "account_spec.rb::reference.call_sel::describe", "account_spec.rb::test::opens",
    ], ruby
    providers = ruby["test_reports"][0]["providers"]
    assert [(provider["descriptor"]["id"], provider["status"]) for provider in providers] == [
        ("chiasmus.rspec", "ok"),
    ], ruby
    invoke(full, "typed", "--config", config, status=3, error="unsupported_language", **calls)
    settings.pop("native")
    settings["version"] = 2
    save()
    invoke(core, "inventory", "--config", config, status=2, error="invalid_configuration", **calls)
    settings["version"] = 1
    settings["inventory"]["spelling"] = "unexpected"
    save()
    invoke(core, "inventory", "--config", config, status=2, error="invalid_configuration", **calls)
    settings["inventory"].pop("spelling")
    save()
    request.write_text('{"version": 1, "id": "first", "id": "second"}', encoding="utf-8")
    invoke(core, "inventory", "--config", config, "--request", request, status=2, error="invalid_configuration", **calls)
    assert all(digest(path) == sha for path, sha in unchanged.items()), unchanged


def isolate(repo):
    with tempfile.TemporaryDirectory(prefix="chiasmus-porting-cli-") as directory:
        root = Path(directory)
        env = os.environ.copy()
        for key in ("CRYSTAL_PATH", "CRYSTAL_OPTS"):
            env.pop(key, None)
        env["CRYSTAL_CACHE_DIR"] = str(root / "compiler-cache")
        for key, name in (("XDG_CACHE_HOME", "cache"), ("XDG_CONFIG_HOME", "config"), ("XDG_DATA_HOME", "data")):
            env[key] = str(root / name)
        default_path = subprocess.check_output(["crystal", "env", "CRYSTAL_PATH"], cwd=root, env=env, text=True)
        stdlib = next(Path(path) for path in default_path.strip().split(os.pathsep)
                      if Path(path).is_absolute() and (Path(path) / "prelude.cr").is_file())

        src = root / "src"
        ignore = shutil.ignore_patterns("._*")
        shutil.copytree(repo / "src/porting", src / "porting", ignore=ignore)
        for name in ("chiasmus_porting.cr", "porting.cr"):
            shutil.copyfile(repo / "src" / name, src / name)
        entry = src / "chiasmus_porting.cr"
        with entry.open("a", encoding="utf-8") as stream:
            stream.write("""
NamespaceList = %w[Chiasmus Crig MCP]
{% for namespace in NamespaceList %}
  {% if @top_level.has_constant?(namespace) %}
    {% raise "Forbidden Porting CLI dependency: #{namespace.id}" %}
  {% end %}
{% end %}
{% unless flag?(:porting_native) %}
  {% if @top_level.has_constant?("TreeSitter") %}
    {% raise "Native dependency leaked into Porting CLI" %}
  {% end %}
{% end %}
{% unless flag?(:porting_sqlite) %}
  {% for namespace in %w[DB SQLite3 LibSQLite3] %}
    {% if @top_level.has_constant?(namespace) %}
      {% raise "SQLite dependency leaked into Porting CLI" %}
    {% end %}
  {% end %}
{% end %}
{% unless flag?(:porting_process) %}
  {% if Porting::Verification.has_constant?("ProcessRunner") %}
    {% raise "Process dependency leaked into Porting CLI" %}
  {% end %}
{% end %}
""")

        for category, shards in (("native", NATIVE_SHARDS), ("sqlite", SQLITE_SHARDS)):
            for shard in shards:
                shutil.copytree(repo / "lib" / shard / "src", root / category / shard / "src", ignore=ignore)

        def build(name, flags, categories, inherited_environment=env):
            binary = root / name
            path = [src, *(root / category for category in categories), stdlib]
            build_env = inherited_environment | {"CRYSTAL_PATH": os.pathsep.join(map(str, path))}
            build_env.pop("CRYSTAL_OPTS", None)
            subprocess.run(
                ["crystal", "build", *("-Dporting_" + flag for flag in flags),
                 "-o", str(binary), "src/chiasmus_porting.cr"],
                cwd=root, env=build_env, check=True, capture_output=True, text=True,
            )
            capabilities = invoke(binary, "capabilities", cwd=root, env=env)["result"]
            assert capabilities["protocol_version"] == 1, capabilities
            assert capabilities["capability"] == "porting.cli-v1", capabilities
            assert capabilities["native_discovery"] == ("native" in flags), capabilities
            assert capabilities["sqlite"] == ("sqlite" in flags), capabilities
            assert capabilities["typed_extraction"] == ("native" in flags and "sqlite" in flags), capabilities
            assert capabilities["process_backend"] == ("process" in flags), capabilities
            assert ("verify" in capabilities["commands"]) == (capabilities["process_verification"] and "sqlite" in flags), capabilities
            return binary

        core = build("core", (), ())
        native = build("native-only", ("native",), ("native",))
        build("sqlite-only", ("sqlite",), ("sqlite",))
        build("process-only", ("process",), ())
        full = build("full", ("native", "sqlite", "process"), ("native", "sqlite"))
        connection = src / "porting/cli/configuration.cr"
        original = connection.read_text(encoding="utf-8")
        ambient = root / "ambient"
        ambient.mkdir()
        (ambient / "crig.cr").write_text("module Crig; end\n", encoding="utf-8")
        for injected, expected in (
            ('require "crig"\n', "can't find file 'crig'"),
            ("module Chiasmus; end\n", "Forbidden Porting CLI dependency: Chiasmus"),
        ):
            connection.write_text(original + injected, encoding="utf-8")
            try:
                build("unexpected", (), (), env | {"CRYSTAL_PATH": str(ambient)})
            except subprocess.CalledProcessError as error:
                assert expected in error.stderr, error.stderr
            else:
                raise AssertionError(f"Unexpected acceptance of {injected.strip()}")
        connection.write_text(original, encoding="utf-8")
        run_fixture(repo, root, env, core, native, full)
        subprocess.run(
            [sys.executable, "-B", str(repo / "scripts/test_porting_cli_workflows.py"), str(full), str(core)],
            cwd=root, env=env, check=True,
        )
        assert all(not Path(env[key]).exists() for key in ("XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME"))
        print("Standalone CLI fixture checks passed across all five build variants.")


def repo_smoke(repo, binary):
    config = repo / "plans/porting-project.json"
    catalog = repo / "plans/inventory/typescript_port_inventory.tsv"
    naming = repo / "src/porting/naming.cr"
    checked = {path: digest(path) for path in (config, catalog, naming)}
    binary = binary.resolve()
    results = {}
    for command in ("inventory", "discover", "typed"):
        envelope = invoke(binary, command, "--config", config, cwd=repo)
        assert envelope["config_sha256"] == checked[config], envelope
        results[command] = envelope["result"]

    items = results["discover"]["items"]
    assert len(items) == 45 and {item["file"] for item in items} == {"src/porting/naming.cr"}, items
    row = results["typed"]["files"][0]
    assert row["discovery_items"] == items, row
    assert len(row["declarations"]) == 7 and len(row["surfaces"]) == 5, row
    assert len(row["declaration_facts"].splitlines()) == 19, row
    assert results["inventory"]["row_count"] == 867, results["inventory"]["row_count"]
    assert results["inventory"]["provenance"]["sha256"] == checked[catalog]
    assert all(digest(path) == sha for path, sha in checked.items()), checked
    print("Read-only CLI smoke passed: 867 inventory rows, 45 discovery items, 7 typed declarations, 5 surfaces.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-smoke", type=Path, metavar="BINARY")
    args = parser.parse_args()
    repository = Path(__file__).resolve().parent.parent
    try:
        if args.repo_smoke:
            repo_smoke(repository, args.repo_smoke)
        else:
            isolate(repository)
    except subprocess.CalledProcessError as error:
        sys.stderr.write(error.stderr or "")
        sys.exit(error.returncode)
