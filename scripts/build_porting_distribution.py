#!/usr/bin/env python3
"""Build a release CLI from the independently installable Porting archive."""

import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from export_porting_package import export
from verify_porting_package import (
    check_capabilities, compile_cli, extract_package, install_profile, isolated_environment,
)


def output_paths(binary, source_archive):
    binary, source_archive = binary.absolute(), source_archive.absolute()
    if binary.resolve() == source_archive.resolve():
        raise ValueError("The binary and source archive need different output paths")
    for path in (binary, source_archive):
        if path.exists() or path.is_symlink():
            raise FileExistsError(f"Refusing to overwrite release output: {path}")
    return binary, source_archive


def write_outputs(products):
    created = []
    try:
        for source, output in products:
            output.parent.mkdir(parents=True, exist_ok=True)
            with output.open("xb") as target:
                created.append(output)
                with source.open("rb") as stream:
                    shutil.copyfileobj(stream, target)
            shutil.copymode(source, output)
    except OSError:
        for path in created:
            path.unlink()
        raise


def build(repo, binary, source_archive, *, dependency_source=None, allow_dirty=False):
    binary, source_archive = output_paths(binary, source_archive)
    with tempfile.TemporaryDirectory(prefix="porting-release-") as directory:
        root = Path(directory)
        env, stdlib = isolated_environment(root)
        staged_archive = root / "porting-source.tar.gz"
        export(repo, root / "export", archive=staged_archive, allow_dirty=allow_dirty)
        package = root / "unpacked"
        extract_package(staged_archive, package)
        project = install_profile(root, package, "full", env, dependency_source)
        cli = compile_cli(project, "lib/porting/src/chiasmus_porting.cr", env, stdlib,
                          "chiasmus-porting", "native", "sqlite", "process", release=True)
        check_capabilities(cli, root, env, native=True, sqlite=True, process=True)
        write_outputs(((cli, binary), (staged_archive, source_archive)))
        print(f"Porting source archive SHA-256 {hashlib.sha256(staged_archive.read_bytes()).hexdigest()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--source-archive", type=Path, required=True)
    parser.add_argument("--dependency-source", type=Path, help="explicit local Shards source directories")
    parser.add_argument("--allow-dirty", action="store_true", help="export development source inputs")
    args = parser.parse_args()
    try:
        build(Path(__file__).resolve().parent.parent, args.binary, args.source_archive,
              dependency_source=args.dependency_source.resolve() if args.dependency_source else None,
              allow_dirty=args.allow_dirty)
    except subprocess.CalledProcessError as error:
        sys.stderr.write((error.stdout or "") + (error.stderr or ""))
        parser.exit(error.returncode)
    except (OSError, RuntimeError, ValueError, AssertionError) as error:
        parser.exit(1, f"Porting distribution: {error}\n")


if __name__ == "__main__":
    main()
