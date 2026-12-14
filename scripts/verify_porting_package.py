#!/usr/bin/env python3
"""Install and exercise the exported Porting shard in independent projects."""

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys
import tarfile
import tempfile

from export_porting_package import ExportError, MANIFEST, export
from test_porting_cli_workflows import Driver, verify_workflow, write_json
from verify_porting_cli import invoke, run_fixture
from verify_porting_extraction_cache import verify as verify_cache
from verify_porting_native_discovery import verify as verify_native
from verify_porting_parser import verify as verify_parser
from verify_porting_typed_extraction import verify as verify_typed


PROFILE_DEPS = {
    "native": {"dir-walk", "tree_sitter", "tree-sitter-manager", "clip"},
    "sqlite": {"sqlite3", "db"},
}
PROFILE_DEPS["full"] = PROFILE_DEPS["native"] | PROFILE_DEPS["sqlite"]
FIXTURE_GIT_URL = "https://porting-package.invalid/export.git"


def run(env, cwd, *command):
    return subprocess.run(
        [str(arg) for arg in command], cwd=cwd, env=env, text=True,
        capture_output=True, check=True,
    ).stdout


def isolated_environment(root):
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("CRYSTAL_", "SHARDS_", "GIT_"))}
    env.update(
        CRYSTAL_CACHE_DIR=str(root / "compiler-cache"),
        SHARDS_CACHE_PATH=str(root / "shards-cache"),
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=os.devnull,
        XDG_CACHE_HOME=str(root / "cache"),
        XDG_CONFIG_HOME=str(root / "config"),
        XDG_DATA_HOME=str(root / "data"),
    )
    default_path = run(env, root, "crystal", "env", "CRYSTAL_PATH")
    stdlib = next((Path(entry) for entry in default_path.strip().split(os.pathsep)
                   if Path(entry).is_absolute() and (Path(entry) / "prelude.cr").is_file()), None)
    if stdlib is None:
        raise RuntimeError("Could not locate the Crystal standard library")
    return env, stdlib


def extract_package(archive, destination):
    destination.mkdir()
    with tarfile.open(archive, mode="r:gz") as bundle:
        for member in bundle:
            path = PurePosixPath(member.name)
            if (not member.isfile() or path.is_absolute() or ".." in path.parts
                    or path.as_posix() != member.name or "\\" in member.name or ":" in member.name):
                raise RuntimeError(f"Unexpected package archive member: {member.name}")
            target = destination / path.as_posix()
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open("xb") as stream:
                shutil.copyfileobj(bundle.extractfile(member), stream)
    manifest_path = destination / MANIFEST
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("manifest_version") != 1:
        raise RuntimeError("Unsupported Porting package manifest version")
    files = {path.relative_to(destination).as_posix(): path
             for path in destination.rglob("*") if path.is_file() and path != manifest_path}
    if set(files) != set(manifest["files"]):
        raise RuntimeError("Porting archive files differ from its package manifest")
    for name, path in files.items():
        content = path.read_bytes()
        if manifest["files"][name] != {"sha256": hashlib.sha256(content).hexdigest(), "size": len(content)}:
            raise RuntimeError(f"Porting archive checksum or size mismatch: {name}")


def assert_installed(project, expected):
    installed = {path.name for path in (project / "lib").iterdir() if path.is_dir()}
    if installed != expected:
        raise RuntimeError(f"Unexpected installed shards in {project}: {sorted(installed)}. Expected {sorted(expected)}")


def install_consumer(repo, project, env, stdlib, dependency, *, local=True):
    project.mkdir()
    (project / "shard.yml").write_text(
        f"name: unrelated_consumer\nversion: 0.1.0\ndependencies:\n  porting:\n    {dependency}\n",
        encoding="utf-8",
    )
    command = ("shards", "install", "--local") if local else ("shards", "install")
    run(env, project, *command)
    assert_installed(project, {"porting"})
    fixture = repo / "spec/testdata/porting/standalone_consumer.cr"
    shutil.copyfile(fixture, project / "consumer.cr")
    compiler_env = env | {"CRYSTAL_PATH": os.pathsep.join((str(project / "lib"), str(stdlib)))}
    print(run(compiler_env, project, "crystal", "run", "consumer.cr").strip())


def verify_git_install(project, version, package):
    lock = (project / "shard.lock").read_text(encoding="utf-8")
    expected_lock = f"  porting:\n    git: {FIXTURE_GIT_URL}\n    version: {version}"
    if not lock.rstrip().endswith(expected_lock):
        raise RuntimeError(f"Expected the pinned Porting Git dependency in {project / 'shard.lock'}")
    installed_manifest = project / "lib/porting" / MANIFEST
    if installed_manifest.read_bytes() != (package / MANIFEST).read_bytes():
        raise RuntimeError(f"Installed Git package differs from the exported package: {project}")


def binary_path(directory, name):
    return directory / (name + (".exe" if os.name == "nt" else ""))


def compile_cli(project, entry, env, stdlib, name, *flags, release=False):
    binary = binary_path(project, name)
    compiler_env = env | {"CRYSTAL_PATH": os.pathsep.join((str(project / "lib"), str(stdlib)))}
    options = ("--release",) if release else ()
    run(compiler_env, project, "crystal", "build",
        *options, *("-Dporting_" + flag for flag in flags), entry, "-o", binary)
    return binary


def check_capabilities(binary, root, env, *, native=False, sqlite=False, process=False):
    result = invoke(binary, "capabilities", cwd=root, env=env)["result"]
    supported = process and (sys.platform == "darwin" or
                             sys.platform == "linux" and os.confstr("CS_GNU_LIBC_VERSION") is not None)
    expected = {
        "capability": "porting.cli-v1", "protocol_version": 1,
        "native_discovery": native, "sqlite": sqlite, "typed_extraction": native and sqlite,
        "process_backend": process, "process_verification": supported,
    }
    if (any(result.get(key) != value for key, value in expected.items()) or
            ("verify" in result["commands"]) != (supported and sqlite)):
        raise RuntimeError(f"Unexpected Porting CLI capabilities: {result}")
    return supported


def core_workflow(binary, root):
    root.mkdir()
    driver = Driver(root, str(binary), str(binary))
    configuration = json.loads(driver.config.read_text(encoding="utf-8"))
    configuration["inventory"] = {"format": "json", "path": "old.json"}
    write_json(driver.config, configuration)
    row = driver.run("inventory", {"id": "exact"}, core=True)["row"]
    assert row["id"] == "exact" and row["decision"]["recorded_status"] == "missing", row
    proposal = driver.run("refresh", core=True)["proposal"]
    assert proposal["retirements"] == ["move"] and proposal["additions"] == ["destination"], proposal
    plan = driver.run("plan", core=True)["units"]
    assert len(plan) == 1 and plan[0]["state"] == "blocked", plan


def install_profile(root, package, profile, env, dependency_source):
    project = root / profile
    project.mkdir()
    manifest = (package / "profiles" / f"{profile}.yml").read_text(encoding="utf-8")
    manifest = manifest.replace("path: ../..", "path: " + json.dumps(str(package)), 1)
    (project / "shard.yml").write_text(manifest, encoding="utf-8")
    dependencies = PROFILE_DEPS[profile]
    if dependency_source:
        lines = ["dependencies:"]
        for name in sorted(dependencies):
            path = dependency_source / name
            if not (path / "shard.yml").is_file():
                raise RuntimeError(f"Missing selected offline Shards dependency: {path}")
            lines.append(f"  {name}: {{path: {json.dumps(str(path))}}}")
        override = project / "offline-shards.yml"
        override.write_text("\n".join(lines) + "\n", encoding="utf-8")
        run(env | {"SHARDS_OVERRIDE": str(override)}, project, "shards", "install", "--local")
    else:
        run(env, project, "shards", "install")
    assert_installed(project, dependencies | {"porting"})
    return project


def optional_workflows(repo, root, env, core, native, full, project, stdlib):
    fixture = root / "cli-fixtures"
    fixture.mkdir()
    run_fixture(repo, fixture, env, core, native, full)
    workflow = root / "project-workflow"
    workflow.mkdir()
    verify_workflow(Driver(workflow, str(full), str(core)))

    # The existing behavioral harnesses use a checkout-shaped fixture layout.
    # Give them the installed package and dependencies as their sole source tree.
    view = root / "installed-fixture-view"
    view.mkdir()
    (view / "src").symlink_to(project / "lib/porting/src", target_is_directory=True)
    (view / "lib").symlink_to(project / "lib", target_is_directory=True)
    (view / "grammars").symlink_to(repo / "grammars", target_is_directory=True)
    ignore = shutil.ignore_patterns("._*")
    shutil.copytree(repo / "spec/testdata/porting", view / "spec/testdata/porting", ignore=ignore)
    shutil.copytree(repo / "spec/porting_sqlite", view / "spec/porting_sqlite", ignore=ignore)
    shutil.copytree(repo / "spec/porting", view / "spec/porting", ignore=ignore)
    ledger = Path("plans/inventory/typescript_port_inventory.tsv")
    (view / ledger).parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(repo / ledger, view / ledger)
    for verify in (verify_native, verify_parser, verify_cache, verify_typed):
        verify(view)
    print("Installed backend package passed native, parser, cache and typed extraction fixtures.")
    compiler_env = env | {"CRYSTAL_PATH": os.pathsep.join((str(project / "lib"), str(stdlib)))}
    print(run(compiler_env, view, "crystal", "spec", "spec/porting", "spec/porting_sqlite").strip())


def verify(repo, *, optional=False, process_only=False, dependency_source=None):
    with tempfile.TemporaryDirectory(prefix="porting-package-test-") as directory:
        root = Path(directory)
        env, stdlib = isolated_environment(root)
        offline = env | {"GIT_ALLOW_PROTOCOL": "file"}
        stage = root / "export"
        archive = root / "porting.tar.gz"
        export(repo, stage, archive=archive, allow_dirty=True)
        package = root / "unpacked"
        extract_package(archive, package)

        install_consumer(repo, root / "path-consumer", offline, stdlib,
                         "path: " + json.dumps(str(package)))
        run(offline, package, "shards", "install", "--local")
        run(offline, package, "shards", "build", "chiasmus-porting")
        core = binary_path(package / "bin", "chiasmus-porting")
        check_capabilities(core, root, offline)
        core_workflow(core, root / "core-workflow")

        # Seed a private Shards cache from a root-shaped Git package, then
        # resolve the same dependency in another project with --local.
        run(offline, stage, "git", "init", "--quiet")
        run(offline, stage, "git", "add", ".")
        run(offline, stage, "git", "-c", "user.name=Porting package test",
            "-c", "user.email=porting@example.invalid", "commit", "--quiet", "-m", "Package fixture")
        version = run(offline, stage, "shards", "version").strip()
        run(offline, stage, "git", "tag", f"v{version}")
        # Shards 0.20 uses the URL's path in its mirror cache. A file:///C:/
        # URL therefore produces an invalid Windows cache path. Give Shards a
        # portable fixture URL and let Git rewrite it to the local repository.
        git_dep = f"git: {json.dumps(FIXTURE_GIT_URL)}\n    version: '= {version}'"
        fixture_git = offline | {
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": f"url.{stage.as_uri()}.insteadOf",
            "GIT_CONFIG_VALUE_0": FIXTURE_GIT_URL,
        }
        bootstrap = root / "git-bootstrap"
        install_consumer(repo, bootstrap, fixture_git, stdlib, git_dep, local=False)
        verify_git_install(bootstrap, version, package)
        # With the rewrite removed and only file transport allowed, a second
        # install can succeed only by resolving the dependency from its mirror.
        cached = root / "git-offline"
        install_consumer(repo, cached, offline, stdlib, git_dep)
        verify_git_install(cached, version, package)

        if process_only or optional:
            process = compile_cli(package, "src/chiasmus_porting.cr", offline, stdlib,
                                  "porting-process", "process")
            check_capabilities(process, root, offline, process=True)
        if optional:
            binaries = {}
            for profile in PROFILE_DEPS:
                project = install_profile(root, package, profile, env, dependency_source)
                flags = ("native", "sqlite", "process") if profile == "full" else (profile,)
                binary = compile_cli(project, "lib/porting/src/chiasmus_porting.cr", env, stdlib,
                                     "chiasmus-porting", *flags)
                check_capabilities(binary, root, env, native="native" in flags,
                                   sqlite="sqlite" in flags, process="process" in flags)
                binaries[profile] = binary
            optional_workflows(repo, root, env, core, binaries["native"], binaries["full"],
                               root / "full", stdlib)
        print("Porting package archive, path dependency, Git dependency and CLI checks passed.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--optional", action="store_true", help="install and test optional backend profiles")
    parser.add_argument("--process-only", action="store_true", help="include the dependency-free process profile")
    parser.add_argument("--dependency-source", type=Path,
                        help="use selected existing dependency directories offline instead of fetching")
    args = parser.parse_args()
    if args.dependency_source and not args.optional:
        parser.error("--dependency-source requires --optional")
    try:
        verify(Path(__file__).resolve().parent.parent, optional=args.optional,
               process_only=args.process_only,
               dependency_source=args.dependency_source.resolve() if args.dependency_source else None)
    except subprocess.CalledProcessError as error:
        sys.stderr.write(error.stdout or "")
        sys.stderr.write(error.stderr or "")
        parser.exit(error.returncode)
    except (OSError, ExportError, RuntimeError) as error:
        parser.exit(1, f"Porting package verification: {error}\n")


if __name__ == "__main__":
    main()
