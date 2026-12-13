#!/usr/bin/env python3
"""Export only the canonical Porting sources and their standalone metadata."""

import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile


DIRECT_FILES = {
    "LICENSE": "LICENSE",
    "src/porting.cr": "src/porting.cr",
    "src/chiasmus_porting.cr": "src/chiasmus_porting.cr",
    "packaging/porting/README.md": "README.md",
    "packaging/porting/shard.yml": "shard.yml",
    **{f"packaging/porting/profiles/{name}.yml": f"profiles/{name}.yml"
       for name in ("native", "sqlite", "full")},
}
SOURCE_TREE = "src/porting"
MANIFEST = "package-manifest.json"
PROVENANCE_PATHS = (*DIRECT_FILES, SOURCE_TREE, "scripts/export_porting_package.py")
SIDECAR_EXCLUSIONS = (":(exclude,glob)**/._*", ":(exclude,glob)**/.DS_Store",
                      ":(exclude,glob)**/.AppleDouble/**")


class ExportError(ValueError):
    pass


def sidecar(path):
    return path.name.startswith("._") or path.name in (".DS_Store", ".AppleDouble")


def checked(repo, relative):
    if relative.is_absolute() or ".." in relative.parts or any(
        ":" in part or "\\" in part for part in relative.parts
    ):
        raise ExportError(f"Unsafe package input path: {relative}")
    path = repo
    for name in relative.parts:
        path /= name
        if path.is_symlink():
            raise ExportError(f"Symlink in package source: {path.relative_to(repo)}")
    if not path.exists():
        raise ExportError(f"Missing package source: {relative}")
    return path


def git(repo, *arguments):
    return subprocess.check_output(
        ["git", "-C", str(repo), *arguments], env=git_environment(), text=True, stderr=subprocess.PIPE,
    )


def git_environment():
    env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    env["GIT_OPTIONAL_LOCKS"] = "0"
    return env


def provenance(repo, allow_dirty):
    commit = git(repo, "rev-parse", "HEAD").strip()
    status = git(repo, "status", "--porcelain=v1", "--untracked-files=all", "--",
                 *PROVENANCE_PATHS, *SIDECAR_EXCLUSIONS)
    dirty = bool(status)
    if dirty and not allow_dirty:
        raise ExportError("Package inputs have uncommitted changes. Use --allow-dirty for a development export.")
    return {"commit": commit, "dirty": dirty, "dirty_scope": "package inputs"}


def selected_files(repo):
    tree = checked(repo, Path(SOURCE_TREE))
    if not tree.is_dir():
        raise ExportError(f"Package input must be a directory: {SOURCE_TREE}")
    for directory, directories, names in os.walk(tree, followlinks=False):
        base = Path(directory)
        directories[:] = [name for name in directories if not sidecar(base / name)]
        for name in (*directories, *names):
            path = base / name
            if sidecar(path):
                continue
            if path.is_symlink():
                raise ExportError(f"Symlink in package source: {path.relative_to(repo)}")
            if path.suffix == ".cr" and not path.is_file():
                raise ExportError(f"Package input must be a regular file: {path.relative_to(repo)}")
    tracked = git(repo, "ls-files", "-z", "--cached", "--others", "--exclude-standard",
                  "--", SOURCE_TREE).split("\0")
    return DIRECT_FILES | {name: name for name in tracked if name.endswith(".cr")
                           and not sidecar(Path(name)) and not any(map(sidecar, Path(name).parents))}


def committed_payloads(repo, commit, filenames):
    listing = git(repo, "ls-tree", "-r", "-z", commit, "--", *filenames)
    blobs = {}
    for record in listing.rstrip("\0").split("\0"):
        details, name = record.split("\t", 1)
        mode, kind, object_id = details.split()
        if kind != "blob" or mode not in ("100644", "100755"):
            raise ExportError(f"Package input is not a regular Git file: {name}")
        blobs[name] = object_id
    if set(blobs) != filenames.keys():
        raise ExportError("Package inputs differ from the recorded commit")
    batch = subprocess.run(
        ["git", "-C", str(repo), "cat-file", "--batch"], env=git_environment(),
        input=("\n".join(blobs.values()) + "\n").encode(), capture_output=True, check=True,
    )
    records = io.BytesIO(batch.stdout)
    for name, expected_id in blobs.items():
        object_id, kind, size = records.readline().decode().split()
        if object_id != expected_id or kind != "blob":
            raise ExportError(f"Cannot read recorded Git object: {name}")
        blobs[name] = records.read(int(size))
        if records.read(1) != b"\n":
            raise ExportError(f"Truncated Git object: {name}")
    return blobs


def write_payload(repo, stage, source, files):
    committed = {} if source["dirty"] else committed_payloads(repo, source["commit"], files)

    records = {}
    for origin, destination in sorted(files.items(), key=lambda pair: pair[1]):
        path = checked(repo, Path(origin))
        if not path.is_file():
            raise ExportError(f"Package input must be a regular file: {origin}")
        payload = path.read_bytes() if source["dirty"] else committed[origin]
        target = stage / destination
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(payload)
        records[destination] = {
            "sha256": hashlib.sha256(payload).hexdigest(), "size": len(payload),
        }
    manifest = {"manifest_version": 1, "source": source, "files": records}
    (stage / MANIFEST).write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8",
    )
    return [*records, MANIFEST]


def confirm_inputs(repo, stage, source, files, allow_dirty):
    if provenance(repo, allow_dirty) != source or selected_files(repo) != files:
        raise ExportError("Package inputs changed during export")
    if source["dirty"]:
        for origin, destination in files.items():
            path = checked(repo, Path(origin))
            if not path.is_file() or path.read_bytes() != (stage / destination).read_bytes():
                raise ExportError(f"Package input changed during export: {origin}")


def write_archive(stage, archive, filenames):
    # An archive has the shard manifest at its root. Normalize metadata so it
    # can be rebuilt from the same payload independent of umask or wall clock.
    with archive.open("xb") as output:
        with gzip.GzipFile(filename="", fileobj=output, mode="wb", mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w", format=tarfile.USTAR_FORMAT) as bundle:
                for name in sorted(filenames):
                    path = stage / name
                    entry = tarfile.TarInfo(name)
                    entry.mode = 0o644
                    entry.size = path.stat().st_size
                    with path.open("rb") as stream:
                        bundle.addfile(entry, stream)


def export(repo, output, *, archive=None, allow_dirty=False):
    repo = repo.resolve()
    output = output.absolute()
    paths = [output]
    if archive is not None:
        archive = archive.absolute()
        paths.append(archive)
    for target in paths:
        if target.is_symlink():
            raise ExportError(f"Refusing symlink output: {target}")
        for source_path in (repo / "src", repo / "packaging"):
            if target.resolve().is_relative_to(source_path):
                raise ExportError(f"Cannot export inside package sources: {target}")
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        raise ExportError(f"Output directory is not empty: {output}")
    if archive is not None and (archive.exists() or archive.resolve().is_relative_to(output.resolve())):
        raise ExportError(f"Archive must be a new path outside the output directory: {archive}")

    source = provenance(repo, allow_dirty)
    files = selected_files(repo)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".porting-export-", dir=output.parent) as temporary:
        stage = Path(temporary) / "porting"
        stage.mkdir()
        filenames = write_payload(repo, stage, source, files)
        if archive is not None:
            archive.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(prefix=".porting-archive-", dir=archive.parent) as scratch:
                staged_archive = Path(scratch) / "package.tar.gz"
                write_archive(stage, staged_archive, filenames)
                confirm_inputs(repo, stage, source, files, allow_dirty)
                publish(stage, output, staged_archive, archive)
        else:
            confirm_inputs(repo, stage, source, files, allow_dirty)
            publish(stage, output)


def publish(stage, output, staged_archive=None, archive=None):
    created_archive = False
    try:
        if archive is not None:
            with archive.open("xb") as target:
                created_archive = True
                with staged_archive.open("rb") as stream:
                    shutil.copyfileobj(stream, target)
        if output.exists():
            output.rmdir()
        stage.rename(output)
    except OSError:
        if created_archive:
            archive.unlink()
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--archive", type=Path, help="also write a deterministic tar.gz")
    parser.add_argument("--allow-dirty", action="store_true")
    args = parser.parse_args()
    try:
        export(Path(__file__).resolve().parent.parent, args.output, archive=args.archive,
               allow_dirty=args.allow_dirty)
    except subprocess.CalledProcessError as error:
        parser.exit(1, f"Porting package: {error.stderr or error}\n")
    except (OSError, ExportError) as error:
        parser.exit(1, f"Porting package: {error}\n")


if __name__ == "__main__":
    main()
