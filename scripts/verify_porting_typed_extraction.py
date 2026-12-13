#!/usr/bin/env python3
"""Run typed extraction with an independent source tree and explicit grammars."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

FILES = ("typed_extraction.cr", "declaration_facts.cr", "discovery.cr", "span.cr",
         "identity.cr", "naming.cr", "native_discovery.cr", "parser.cr", "extraction_cache.cr")
TREES = ("typed_extraction", "native_discovery", "parser", "extraction_cache",
         "support", "reconciliation")
SHARDS = ("tree_sitter", "tree-sitter-manager", "dir-walk", "sqlite3", "db")
FIXTURES = Path("spec/testdata/porting/typed_extraction")
LANGUAGES = ("crystal", "go", "java", "rust")


def verify(repo):
    with tempfile.TemporaryDirectory(prefix="porting-typed-extraction-") as directory:
        project = Path(directory)
        env = os.environ.copy()
        env.pop("CRYSTAL_PATH", None)
        env.pop("CRYSTAL_OPTS", None)
        env["CRYSTAL_CACHE_DIR"] = str(project / "compiler-cache")
        sandbox_roots = [project / name for name in ("xdg-cache", "xdg-config", "xdg-data")]
        for name, path in zip(("XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME"), sandbox_roots):
            env[name] = str(path)
        default_path = subprocess.check_output(
            ["crystal", "env", "CRYSTAL_PATH"], cwd=project, env=env, text=True,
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
        origin = repo / "src/porting"
        for filename in FILES:
            shutil.copyfile(origin / filename, porting / filename)
        ignore = shutil.ignore_patterns("._*")
        for tree in TREES:
            shutil.copytree(origin / tree, porting / tree, ignore=ignore)
        local_shards = project / "lib"
        for name in SHARDS:
            shutil.copytree(repo / "lib" / name / "src", local_shards / name / "src", ignore=ignore)
        fixture = repo / FIXTURES
        shutil.copyfile(fixture / "consumer.cr", project / "consumer.cr")
        env["CRYSTAL_PATH"] = os.pathsep.join(map(str, (source, local_shards, stdlib)))

        # Compile before preparing runtime inputs so negative boundary tests exercise
        # compile-time rejection even without local grammars or a runtime fixture.
        subprocess.run(
            ["crystal", "build", "consumer.cr", "-o", "consumer"],
            cwd=project, env=env, capture_output=True, check=True,
        )

        golden = fixture / "legacy_declarations.json"
        rows = json.loads(golden.read_text(encoding="utf-8"))
        checkouts = [project / "source checkout", project / "target checkout"]
        for checkout in checkouts:
            (checkout / ".git").mkdir(parents=True)
            (checkout / ".git/HEAD").write_text("ref: refs/heads/main\n", encoding="utf-8")
            for row in rows.values():
                path = checkout / row["path"]
                path.parent.mkdir(exist_ok=True)
                path.write_text(row["source"], encoding="utf-8")

        grammar_root = Path(env.get("PORTING_DISCOVERY_GRAMMAR_DIR") or repo / "grammars").resolve()
        explicit_root = project / "configured grammars"
        poison = project / "poison global grammars"
        poison.mkdir()
        for language in LANGUAGES:
            libraries = [
                file for file in grammar_root.rglob(f"libtree-sitter-{language}.*")
                if file.is_file() and file.suffix in (".dylib", ".so", ".dll")
            ]
            if not libraries:
                raise RuntimeError(f"No prebuilt grammar found for {language} in {grammar_root}")
            explicit = explicit_root / language
            explicit.mkdir(parents=True)
            shutil.copyfile(libraries[0], explicit / libraries[0].name)
            shutil.copyfile(libraries[0], poison / libraries[0].name)

        env["TREE_SITTER_MANAGER_GRAMMAR_DIR"] = str(poison)
        env["CHIASMUS_GRAMMAR_DIR"] = str(poison)
        subprocess.run(
            ["./consumer", *map(str, checkouts), str(explicit_root), str(golden), str(project / "cache")],
            cwd=project, env=env, capture_output=True, check=True,
        )
        if any(path.exists() for path in sandbox_roots):
            raise RuntimeError("The typed adapter created implicit XDG state")


if __name__ == "__main__":
    try:
        verify(Path(__file__).resolve().parent.parent)
        print("Standalone typed extraction verified four languages, facts, surfaces and cache isolation")
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or b"").decode())
        sys.exit(error.returncode)
    except (OSError, RuntimeError) as error:
        sys.exit(f"Standalone typed extraction check failed: {error}")
