#!/usr/bin/env python3
"""Run native discovery independently of the Chiasmus source tree and shards."""

import difflib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PORTING_SOURCES = ("native_discovery.cr", "discovery.cr", "identity.cr", "span.cr")
SUPPORT = ("bounded_work.cr", "directory_walk.cr", "execution_pool.cr")
SHARDS = ("tree_sitter", "tree-sitter-manager", "dir-walk", "clip")
FIXTURES = Path("spec/testdata/porting/native_discovery")


def verify(repo):
    with tempfile.TemporaryDirectory(prefix="porting-native-discovery-") as directory:
        project = Path(directory)
        env = os.environ.copy()
        env.pop("CRYSTAL_PATH", None)
        env.pop("CRYSTAL_OPTS", None)
        env.pop("TREE_SITTER_MANAGER_GRAMMAR_DIR", None)
        env.pop("CHIASMUS_GRAMMAR_DIR", None)
        env["CRYSTAL_CACHE_DIR"] = str(project / "cache")
        env["XDG_CACHE_HOME"] = str(project / "xdg-cache")
        grammar_dir = env.get("PORTING_DISCOVERY_GRAMMAR_DIR") or repo / "grammars"
        env["PORTING_DISCOVERY_GRAMMAR_DIR"] = str(Path(grammar_dir).resolve())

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
        support = porting / "support"
        support.mkdir(parents=True)
        for filename in PORTING_SOURCES:
            shutil.copyfile(repo / "src/porting" / filename, porting / filename)
        for filename in SUPPORT:
            shutil.copyfile(repo / "src/porting/support" / filename, support / filename)
        ignore = shutil.ignore_patterns("._*")
        shutil.copytree(repo / "src/porting/native_discovery", porting / "native_discovery", ignore=ignore)
        local_shards = project / "lib"
        for name in SHARDS:
            shutil.copytree(repo / "lib" / name / "src", local_shards / name / "src", ignore=ignore)

        fixture = repo / FIXTURES
        shutil.copyfile(fixture / "consumer.cr", project / "consumer.cr")
        roots = [project / "first checkout", project / "second checkout"]
        for root in roots:
            (root / "spec").mkdir(parents=True)
            shutil.copyfile(fixture / "account_spec.rb", root / "spec/account_spec.rb")
        env["CRYSTAL_PATH"] = os.pathsep.join(map(str, (source, local_shards, stdlib)))
        result = subprocess.run(
            ["crystal", "run", "consumer.cr", "--", *map(str, roots)],
            cwd=project, env=env, capture_output=True, check=True,
        )
        expected = (fixture / "legacy_snapshot.json").read_bytes()
        if result.stdout != expected:
            difference = "".join(difflib.unified_diff(
                expected.decode().splitlines(keepends=True),
                result.stdout.decode().splitlines(keepends=True),
                fromfile="pre-extraction native discovery",
                tofile="standalone native discovery",
            ))
            raise RuntimeError(f"Native discovery output changed\n{difference}")


if __name__ == "__main__":
    try:
        verify(Path(__file__).resolve().parent.parent)
        print("Standalone native discovery matched the legacy fixture")
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or b"").decode())
        sys.exit(error.returncode)
    except (OSError, RuntimeError) as error:
        sys.exit(f"Standalone native discovery check failed: {error}")
