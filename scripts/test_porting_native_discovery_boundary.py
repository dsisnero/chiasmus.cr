import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from scripts.verify_porting_native_discovery import FIXTURES, PORTING_SOURCES, SHARDS, SUPPORT, verify


class NativeDiscoveryBoundaryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        self.porting = self.repo / "src/porting"
        self.backend = self.porting / "native_discovery"
        self.backend.mkdir(parents=True)
        for filename in PORTING_SOURCES:
            (self.porting / filename).touch()
        (self.porting / "native_discovery.cr").write_text(
            'require "./native_discovery/leaf"\nmodule Porting::NativeDiscovery\nend\n',
            encoding="utf-8",
        )
        (self.porting / "support").mkdir()
        for filename in SUPPORT:
            (self.porting / "support" / filename).touch()
        for name in SHARDS:
            (self.repo / "lib" / name / "src").mkdir(parents=True)
        real_repo = Path(__file__).resolve().parent.parent
        shutil.copytree(real_repo / FIXTURES, self.repo / FIXTURES)

    def test_transitive_undeclared_import_cannot_use_caller_search_path(self):
        (self.repo / "src/crig.cr").write_text("module Crig\nend\n", encoding="utf-8")
        (self.backend / "leaf.cr").write_text('require "crig"\n', encoding="utf-8")
        with patch.dict(os.environ, CRYSTAL_PATH=str(self.repo / "src")):
            with self.assertRaises(subprocess.CalledProcessError) as failure:
                verify(self.repo)
        self.assertIn(b"can't find file 'crig'", failure.exception.stderr)

    def test_transitive_chiasmus_module_is_rejected_in_copied_source(self):
        (self.backend / "leaf.cr").write_text("module Chiasmus\nend\n", encoding="utf-8")
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            verify(self.repo)
        self.assertIn(b"Forbidden native Porting dependency: Chiasmus", failure.exception.stderr)


if __name__ == "__main__":
    unittest.main()
