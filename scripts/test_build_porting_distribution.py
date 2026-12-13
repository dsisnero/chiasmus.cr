"""Contracts for building and publishing local Porting distribution outputs."""

from collections import namedtuple
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_porting_distribution as producer


Tools = namedtuple("Tools", "export extract install compile capabilities")


class BuildPortingDistributionTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "checkout"
        self.binary = self.root / "output/chiasmus-porting"
        self.archive = self.root / "output/porting-engine-source.tar.gz"
        self.environment = {"CRYSTAL_CACHE_DIR": "isolated"}
        self.stdlib = Path("stdlib")

    def stub_tools(self):
        def export(_repo, _stage, *, archive, allow_dirty):
            archive.write_bytes(b"staged source archive")

        def extract(archive, destination):
            self.assertEqual(archive.read_bytes(), b"staged source archive")
            destination.mkdir()

        def install(root, package, profile, env, dependency_source):
            self.assertTrue(package.is_dir())
            self.assertEqual(package, root / "unpacked")
            self.assertEqual(profile, "full")
            self.assertEqual(env, self.environment)
            project = root / "full"
            project.mkdir()
            return project

        def compile(project, entry, env, stdlib, name, *flags, release):
            self.assertEqual(entry, "lib/porting/src/chiasmus_porting.cr")
            self.assertEqual(name, "chiasmus-porting")
            self.assertEqual(flags, ("native", "sqlite", "process"))
            self.assertEqual(env, self.environment)
            self.assertEqual(stdlib, self.stdlib)
            self.assertTrue(release)
            cli = project / name
            cli.write_bytes(b"compiled Porting executable")
            cli.chmod(0o755)
            return cli

        patches = {
            "export": export, "extract_package": extract,
            "install_profile": install, "compile_cli": compile, "check_capabilities": lambda *args, **kwargs: True,
        }
        mocked = self.enterContext(patch.multiple(producer, **{name: unittest.mock.DEFAULT for name in patches}))
        for name, stub in patches.items():
            mocked[name].side_effect = stub
        self.enterContext(patch.object(producer, "isolated_environment", return_value=(self.environment, self.stdlib)))
        return Tools(*mocked.values())

    def test_release_build_uses_unpacked_profile_and_publishes_outputs(self):
        tools = self.stub_tools()
        selected_shards = self.root / "selected-shards"
        producer.build(self.repo, self.binary, self.archive, dependency_source=selected_shards)
        self.assertEqual(self.binary.read_bytes(), b"compiled Porting executable")
        self.assertEqual(self.archive.read_bytes(), b"staged source archive")
        self.assertEqual(tools.install.call_args.args[-1], selected_shards)
        self.assertFalse(tools.export.call_args.kwargs["allow_dirty"])
        tools.capabilities.assert_called_once()
        self.assertEqual(tools.capabilities.call_args.kwargs, dict(native=True, sqlite=True, process=True))

    def test_profile_resolution_failure_leaves_no_release_outputs(self):
        tools = self.stub_tools()
        tools.install.side_effect = RuntimeError("Missing selected Shards dependency")
        with self.assertRaisesRegex(RuntimeError, "Missing selected Shards dependency"):
            producer.build(self.repo, self.binary, self.archive)
        tools.compile.assert_not_called()
        self.assertFalse(self.binary.exists())
        self.assertFalse(self.archive.exists())

    def test_compile_failure_leaves_no_release_outputs(self):
        tools = self.stub_tools()
        tools.compile.side_effect = subprocess.CalledProcessError(1, "crystal build")
        with self.assertRaises(subprocess.CalledProcessError):
            producer.build(self.repo, self.binary, self.archive)
        self.assertFalse(self.binary.exists())
        self.assertFalse(self.archive.exists())

    def test_extract_rejects_tampered_source_payload(self):
        package = self.root / "package"
        package.mkdir()
        archive = self.root / "test-source.tar.gz"
        original = b"original source"
        source = package / "shard.yml"
        source.write_bytes(b"changed source!")
        manifest = package / "package-manifest.json"
        manifest.write_text(json.dumps({
            "manifest_version": 1,
            "files": {"shard.yml": {"sha256": hashlib.sha256(original).hexdigest(), "size": len(original)}},
        }))
        with tarfile.open(archive, mode="w:gz") as tar:
            for path in (source, manifest):
                tar.add(path, arcname=path.name)
        with self.assertRaisesRegex(RuntimeError, "checksum or size mismatch: shard.yml"):
            producer.extract_package(archive, self.root / "unpacked")

    def test_existing_outputs_are_rejected_before_build(self):
        self.archive.parent.mkdir()
        self.archive.write_bytes(b"original archive")
        with patch.object(producer, "isolated_environment") as environment:
            with self.assertRaisesRegex(FileExistsError, "Refusing to overwrite"):
                producer.build(self.repo, self.binary, self.archive)
            environment.assert_not_called()
        self.assertFalse(self.binary.exists())
        self.assertEqual(self.archive.read_bytes(), b"original archive")

    def test_concurrent_source_archive_is_preserved_and_new_binary_is_removed(self):
        tools = self.stub_tools()

        def place_archive(*args, **kwargs):
            self.archive.parent.mkdir()
            self.archive.write_bytes(b"another build's archive")

        tools.capabilities.side_effect = place_archive
        with self.assertRaises(FileExistsError):
            producer.build(self.repo, self.binary, self.archive)
        self.assertFalse(self.binary.exists())
        self.assertEqual(self.archive.read_bytes(), b"another build's archive")


if __name__ == "__main__":
    unittest.main()
