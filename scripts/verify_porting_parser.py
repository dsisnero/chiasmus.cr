#!/usr/bin/env python3
"""Run the optional file parser without Chiasmus or the global grammar manager."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

SHARDS = ("tree_sitter", "tree-sitter-manager", "dir-walk")
FIXTURE = Path("spec/testdata/porting/parser/consumer.cr")


def verify(repo):
    with tempfile.TemporaryDirectory(prefix="porting-parser-") as directory:
        project = Path(directory)
        env = os.environ.copy()
        env.pop("CRYSTAL_PATH", None)
        env.pop("CRYSTAL_OPTS", None)
        env["CRYSTAL_CACHE_DIR"] = str(project / "crystal-cache")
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
        shutil.copyfile(repo / "src/porting/parser.cr", porting / "parser.cr")
        ignore = shutil.ignore_patterns("._*")
        shutil.copytree(repo / "src/porting/parser", porting / "parser", ignore=ignore)
        local_shards = project / "lib"
        for name in SHARDS:
            shutil.copytree(repo / "lib" / name / "src", local_shards / name / "src", ignore=ignore)
        shutil.copyfile(repo / FIXTURE, project / "consumer.cr")

        first = project / "first grammar directory"
        second = project / "second grammar directory"
        first.mkdir()
        second.mkdir()
        grammar_root = Path(env.get("PORTING_DISCOVERY_GRAMMAR_DIR") or repo / "grammars").resolve()
        for library in grammar_root.rglob("libtree-sitter-ruby.*"):
            if library.is_file() and library.suffix in (".dylib", ".so", ".dll"):
                shutil.copyfile(library, first / library.name)
        env["TREE_SITTER_MANAGER_GRAMMAR_DIR"] = str(first)
        env["CHIASMUS_GRAMMAR_DIR"] = str(first)
        env["CRYSTAL_PATH"] = os.pathsep.join(map(str, (source, local_shards, stdlib)))

        subprocess.run(
            ["crystal", "run", "consumer.cr", "--", str(first), str(second)],
            cwd=project, env=env, capture_output=True, check=True,
        )
        if any(path.exists() for path in sandbox_roots):
            raise RuntimeError("The standalone parser created implicit XDG state")


if __name__ == "__main__":
    try:
        verify(Path(__file__).resolve().parent.parent)
        print("Standalone parser verified isolated prebuilt grammars and native trees")
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stderr or b"").decode())
        sys.exit(error.returncode)
    except (OSError, RuntimeError) as error:
        sys.exit(f"Standalone parser check failed: {error}")
