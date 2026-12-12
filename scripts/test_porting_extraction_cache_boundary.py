import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from scripts.verify_porting_extraction_cache import FIXTURES, SHARDS, verify


class ExtractionCacheBoundaryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        porting = self.repo / "src/porting"
        self.backend = porting / "extraction_cache"
        self.backend.mkdir(parents=True)
        (porting / "bundle_cache.cr").write_text(
            'require "./extraction_cache"\nmodule Porting\nend\n', encoding="utf-8"
        )
        (porting / "extraction_cache.cr").write_text(
            'require "./extraction_cache/leaf"\n', encoding="utf-8"
        )
        for name in SHARDS:
            (self.repo / "lib" / name / "src").mkdir(parents=True)
        real_repo = Path(__file__).resolve().parent.parent
        shutil.copytree(real_repo / FIXTURES, self.repo / FIXTURES)

    def test_undeclared_import_cannot_use_caller_search_path(self):
        (self.repo / "src/tree_sitter.cr").write_text("module TreeSitter\nend\n", encoding="utf-8")
        (self.backend / "leaf.cr").write_text('require "tree_sitter"\n', encoding="utf-8")
        with patch.dict(os.environ, CRYSTAL_PATH=str(self.repo / "src")):
            with self.assertRaises(subprocess.CalledProcessError) as failure:
                verify(self.repo)
        self.assertIn(b"can't find file 'tree_sitter'", failure.exception.stderr)

    def test_forbidden_namespace_cannot_hide_in_copied_sources(self):
        for namespace, declaration in (
            ("Chiasmus", "module Chiasmus\nend\n"),
            ("TreeSitter", "module TreeSitter\nend\n"),
            ("Porting::SQLiteStore", "class Porting::SQLiteStore\nend\n"),
        ):
            with self.subTest(namespace=namespace):
                (self.backend / "leaf.cr").write_text(declaration, encoding="utf-8")
                with self.assertRaises(subprocess.CalledProcessError) as failure:
                    verify(self.repo)
                self.assertIn(f"Forbidden extraction cache dependency: {namespace}".encode(), failure.exception.stderr)


if __name__ == "__main__":
    unittest.main()
