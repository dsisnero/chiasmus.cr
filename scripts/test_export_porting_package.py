"""Source package payload, provenance, and publication contracts."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from scripts import export_porting_package as pack


class PortingPackageExportTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="porting-export-unit-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "checkout"
        self.repo.mkdir()
        self.git("init", "--quiet")
        for source in pack.DIRECT_FILES:
            self.write(source, f"fixture {source}\n")
        self.write("src/porting/naming.cr", "module Porting::Naming; end\n")
        self.write("src/chiasmus/server.cr", "unrelated app\n")
        self.write("shard.yml", "root dependency manifest\n")
        self.write("scripts/export_porting_package.py", "fixture exporter\n")
        self.git("add", ".")
        self.commit("Package fixture")

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.repo), *args], text=True).strip()

    def commit(self, message):
        self.git("-c", "user.name=Package tests", "-c", "user.email=pack-test@example.invalid",
                 "commit", "--quiet", "-m", message)

    def write(self, relative, content):
        path = self.repo / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content.encode())
        return path

    def test_export_excludes_host_and_sidecars_and_is_reproducible(self):
        self.write("issues/chiasmus-1.md", "local note")
        self.write("src/porting/._naming.cr", "filesystem sidecar")
        self.write("src/porting/.DS_Store", "filesystem sidecar")
        self.write("src/porting/.AppleDouble/naming.cr", "filesystem sidecar")
        for name in ("first", "second"):
            pack.export(self.repo, self.root / name, archive=self.root / f"{name}.tar.gz")
        first = self.root / "first"
        manifest = json.loads((first / pack.MANIFEST).read_text(encoding="utf-8"))
        self.assertEqual(manifest["source"], {"commit": self.git("rev-parse", "HEAD"),
                                             "dirty": False, "dirty_scope": "package inputs"})
        expected = set(pack.DIRECT_FILES.values()) | {"src/porting/naming.cr"}
        self.assertEqual(set(manifest["files"]), expected)
        self.assertEqual((first / "shard.yml").read_bytes(),
                         (self.repo / "packaging/porting/shard.yml").read_bytes())
        for name in expected:
            payload = (first / name).read_bytes()
            self.assertEqual(manifest["files"][name], {
                "size": len(payload), "sha256": hashlib.sha256(payload).hexdigest(),
            })
        archive = self.root / "first.tar.gz"
        self.assertEqual(archive.read_bytes(), (self.root / "second.tar.gz").read_bytes())
        with tarfile.open(archive) as bundle:
            self.assertEqual(set(bundle.getnames()), expected | {pack.MANIFEST})
            self.assertTrue(all((entry.mode, entry.uid, entry.gid, entry.mtime) == (0o644, 0, 0, 0)
                                for entry in bundle))

    def test_dirty_export_requires_opt_in_and_marks_exact_payload(self):
        source = self.write("src/porting/naming.cr", "working tree source\n")
        self.write("src/porting/untracked.cr", "new source")
        output = self.root / "package"
        with self.assertRaisesRegex(pack.ExportError, "uncommitted changes"):
            pack.export(self.repo, output)
        self.assertFalse(output.exists())
        pack.export(self.repo, output, allow_dirty=True)
        manifest = json.loads((output / pack.MANIFEST).read_text(encoding="utf-8"))
        self.assertTrue(manifest["source"]["dirty"])
        self.assertEqual((output / "src/porting/naming.cr").read_bytes(), source.read_bytes())
        self.assertIn("src/porting/untracked.cr", manifest["files"])

    def test_exporter_edits_are_package_provenance(self):
        self.write("scripts/export_porting_package.py", "changed exporter\n")
        with self.assertRaisesRegex(pack.ExportError, "uncommitted changes"):
            pack.export(self.repo, self.root / "package")

    def test_output_paths_never_overwrite_and_cannot_enter_sources(self):
        destination = self.root / "package"
        destination.mkdir()
        (destination / "keep").write_text("user file", encoding="utf-8")
        existing_archive = self.root / "existing.tar.gz"
        existing_archive.write_bytes(b"original")
        with self.assertRaisesRegex(pack.ExportError, "Output directory is not empty"):
            pack.export(self.repo, destination)
        with self.assertRaisesRegex(pack.ExportError, "Archive must be a new path"):
            pack.export(self.repo, self.root / "other", archive=existing_archive)
        with self.assertRaisesRegex(pack.ExportError, "Cannot export inside package sources"):
            pack.export(self.repo, self.repo / "src/porting/inner")
        self.assertEqual(existing_archive.read_bytes(), b"original")
        self.assertEqual((destination / "keep").read_text(encoding="utf-8"), "user file")

    def test_symlink_source_cannot_escape(self):
        source = self.repo / "src/porting/naming.cr"
        source.unlink()
        try:
            source.symlink_to(self.repo / "shard.yml")
        except OSError as error:
            self.skipTest(f"Symbolic links unavailable: {error}")
        with self.assertRaisesRegex(pack.ExportError, "Symlink in package source"):
            pack.export(self.repo, self.root / "package", allow_dirty=True)

    @unittest.skipUnless(hasattr(os, "mkfifo"), "POSIX named pipes required")
    def test_nonregular_crystal_source_is_rejected(self):
        os.mkfifo(self.repo / "src/porting/pipe.cr")
        with self.assertRaisesRegex(pack.ExportError, "Package input must be a regular file"):
            pack.export(self.repo, self.root / "package", allow_dirty=True)

    def test_capture_refuses_input_changes_before_publication(self):
        output = self.root / "package"
        archive = self.root / "package.tar.gz"
        write_archive = pack.write_archive
        self.write("src/porting/naming.cr", "first dirty version")

        def change_input(*args):
            write_archive(*args)
            self.write("src/porting/naming.cr", "second dirty version")

        with patch.object(pack, "write_archive", side_effect=change_input):
            with self.assertRaisesRegex(pack.ExportError, "Package input changed during export"):
                pack.export(self.repo, output, archive=archive, allow_dirty=True)
        self.assertFalse(output.exists())
        self.assertFalse(archive.exists())

    def test_capture_refuses_head_changes_before_publication(self):
        output = self.root / "package"
        archive = self.root / "package.tar.gz"
        write_archive = pack.write_archive

        def change_head(*args):
            write_archive(*args)
            self.write("unrelated.md", "concurrent commit")
            self.git("add", "unrelated.md")
            self.commit("Concurrent change")

        with patch.object(pack, "write_archive", side_effect=change_head):
            with self.assertRaisesRegex(pack.ExportError, "Package inputs changed during export"):
                pack.export(self.repo, output, archive=archive)
        self.assertFalse(output.exists())
        self.assertFalse(archive.exists())

    def test_archive_is_removed_when_directory_publication_fails(self):
        directory = self.root / "package"
        archive = self.root / "package.tar.gz"
        with patch.object(Path, "rename", side_effect=OSError("concurrent destination")):
            with self.assertRaisesRegex(OSError, "concurrent destination"):
                pack.export(self.repo, directory, archive=archive)
        self.assertFalse(directory.exists())
        self.assertFalse(archive.exists())


if __name__ == "__main__":
    unittest.main()
