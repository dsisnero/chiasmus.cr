import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from scripts.verify_porting_typed_extraction import FILES, FIXTURES, SHARDS, TREES, verify


class TypedExtractionBoundaryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        porting = self.repo / "src/porting"
        porting.mkdir(parents=True)
        for name in FILES:
            (porting / name).touch()
        for name in TREES:
            (porting / name).mkdir()
        self.entry = porting / "typed_extraction.cr"
        for name in SHARDS:
            (self.repo / "lib" / name / "src").mkdir(parents=True)
        fixture = self.repo / FIXTURES
        fixture.mkdir(parents=True)
        shutil.copyfile(Path(__file__).resolve().parent.parent / FIXTURES / "consumer.cr", fixture / "consumer.cr")

    def test_undeclared_dependency_cannot_use_caller_search_path(self):
        (self.repo / "src/crig.cr").write_text("module Crig\nend\n", encoding="utf-8")
        self.entry.write_text('require "crig"\n', encoding="utf-8")
        with patch.dict(os.environ, CRYSTAL_PATH=str(self.repo / "src")):
            with self.assertRaises(subprocess.CalledProcessError) as failure:
                verify(self.repo)
        self.assertIn(b"can't find file 'crig'", failure.exception.stderr)

    def test_application_namespace_is_rejected_in_copied_typed_extraction(self):
        self.entry.write_text("module Chiasmus\nend\n", encoding="utf-8")
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            verify(self.repo)
        self.assertIn(b"Forbidden Porting typed dependency: Chiasmus", failure.exception.stderr)


if __name__ == "__main__":
    unittest.main()
