#!/usr/bin/env python3
"""Build and run a standalone Porting consumer with Crystal's standard library."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def verify(repo):
    with tempfile.TemporaryDirectory(prefix="porting-standalone-") as directory:
        project = Path(directory)
        env = os.environ.copy()
        env.pop("CRYSTAL_PATH", None)
        env.pop("CRYSTAL_OPTS", None)
        env["CRYSTAL_CACHE_DIR"] = str(project / "cache")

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
        shutil.copytree(repo / "src/porting", source / "porting",
                        ignore=shutil.ignore_patterns("._*"))
        shutil.copyfile(repo / "src/porting.cr", source / "porting.cr")
        shutil.copyfile(repo / "spec/testdata/porting/standalone_consumer.cr",
                        project / "consumer.cr")
        env["CRYSTAL_PATH"] = os.pathsep.join([str(source), str(stdlib)])
        return subprocess.run(
            ["crystal", "run", "consumer.cr"], cwd=project, env=env,
            text=True, capture_output=True, check=True,
        ).stdout


if __name__ == "__main__":
    try:
        print(verify(Path(__file__).resolve().parent.parent), end="")
    except subprocess.CalledProcessError as error:
        sys.stderr.write(error.stderr or "")
        sys.exit(error.returncode)
    except (OSError, RuntimeError) as error:
        sys.exit(f"Standalone Porting check failed: {error}")
