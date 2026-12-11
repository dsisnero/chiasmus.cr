import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from scripts.verify_porting_boundary import verify


class PortingBoundaryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        self.repo_src = self.repo / "src"
        self.porting_src = self.repo_src / "porting"
        self.porting_src.mkdir(parents=True)
        (self.repo_src / "porting.cr").write_text('require "./porting/leaf"\n', encoding="utf-8")
        fixture = Path("spec/testdata/porting/standalone_consumer.cr")
        (self.repo / fixture.parent).mkdir(parents=True)
        shutil.copyfile(Path(__file__).resolve().parent.parent / fixture, self.repo / fixture)

    def test_transitive_import_cannot_use_caller_search_path(self):
        (self.repo_src / "crig.cr").write_text("module Crig\nend\n", encoding="utf-8")
        (self.porting_src / "leaf.cr").write_text('require "crig"\n', encoding="utf-8")
        with patch.dict(os.environ, CRYSTAL_PATH=str(self.repo_src)):
            with self.assertRaises(subprocess.CalledProcessError) as failure:
                verify(self.repo)
        self.assertIn('can\'t find file \'crig\'', failure.exception.stderr)

    def test_transitive_modules_are_rejected_even_when_in_the_copied_tree(self):
        for namespace in ("Chiasmus", "Crig", "MCP", "DB", "SQLite3", "LibSQLite3", "LibPortingSpawn"):
            with self.subTest(namespace=namespace):
                (self.porting_src / "leaf.cr").write_text(
                    f"module {namespace}\nend\n", encoding="utf-8"
                )
                with self.assertRaises(subprocess.CalledProcessError) as failure:
                    verify(self.repo)
                self.assertIn(f"Forbidden Porting dependency: {namespace}", failure.exception.stderr)


if __name__ == "__main__":
    unittest.main()
