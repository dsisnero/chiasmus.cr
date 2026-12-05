import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from scripts import compare_lrama_rspec as comparison


SPEC_FILE = "spec/example_spec.rb"
TEST_ID = f"{SPEC_FILE}::test::uses "


def candidate(line, description, owner):
    return {
        "name": "uses ",
        "span": {"start_line": line, "start_column": 2},
        "owner": owner,
        "metadata": {
            "description": description,
            "description_kind": "literal",
        },
    }


def output_fixture():
    return {
        "schema_version": 1,
        "surface": "tests",
        "parser_mode": "tree-sitter",
        "items": [{"id": TEST_ID, "file": SPEC_FILE, "name": "uses ", "kind": "test", "scope": "test"}],
        "test_reports": [{
            "file_path": SPEC_FILE,
            "language": "ruby",
            "status": "partial",
            "providers": [{
                "descriptor": {"id": comparison.PROVIDER, "version": "1"},
                "status": "partial",
                "candidates": [candidate(9, "uses 'β'", "second"), candidate(3, "uses 'α'", "first")],
                "diagnostics": [
                    {"code": "test_id_collision", "message": "collision"},
                    {"code": "rspec_anonymous_example", "message": "anonymous",
                     "span": {"start_line": 12, "start_column": 2}},
                ],
            }],
        }],
    }


class ComparisonTests(unittest.TestCase):
    def test_manifest_ids_preserve_a_trailing_space(self):
        manifest = f"# source_test_id\tstatus\tcrystal_refs\tnotes\n{TEST_ID}\tmissing\t-\tbaseline\n"
        self.assertEqual(comparison.manifest_ids(manifest), {TEST_ID})
        with self.assertRaisesRegex(ValueError, "duplicate manifest ID"):
            comparison.manifest_ids(manifest + manifest)

    def test_comparison_reports_exact_matches_and_preserves_duplicate_occurrences(self):
        baseline = {comparison.HELPER_ID, TEST_ID}
        output = output_fixture()
        report = comparison.compare(baseline, {SPEC_FILE}, output, 2)
        self.assertEqual(report["counts"]["matching_ids"], 1)
        self.assertEqual(report["counts"]["colliding_ids"], 1)
        self.assertEqual(report["counts"]["quote_truncated_occurrences"], 2)
        self.assertEqual(report["regex_only"][0]["id"], comparison.HELPER_ID)
        self.assertEqual(report["regex_only"][0]["line"], 28)
        self.assertEqual(report["candidate_only"], [])
        self.assertEqual(report["collisions"][0]["reason"],
                         "different descriptions share the projected legacy name")
        occurrence_rows = report["collisions"][0]["occurrences"]
        self.assertEqual([row["description"] for row in occurrence_rows], ["uses 'α'", "uses 'β'"])
        self.assertEqual(report["limitations"][0]["line"], 12)

        output["test_reports"][0]["providers"][0]["candidates"].reverse()
        self.assertEqual(comparison.compare(baseline, {SPEC_FILE}, output, 2), report)

    def test_comparison_rejects_unsupported_reports_and_exit_status_mismatches(self):
        output = output_fixture()
        with self.assertRaisesRegex(ValueError, "exit 0 disagrees"):
            comparison.compare({TEST_ID}, {SPEC_FILE}, output, 0)
        provider = output["test_reports"][0]["providers"][0]
        provider["status"] = "failed"
        with self.assertRaisesRegex(ValueError, "statuses disagree"):
            comparison.compare({TEST_ID}, {SPEC_FILE}, output, 2)
        output["test_reports"][0]["status"] = "unsupported"
        with self.assertRaisesRegex(ValueError, "status unsupported"):
            comparison.compare({TEST_ID}, {SPEC_FILE}, output, 2)

    def test_comparison_rejects_mismatched_scope_and_missing_projected_ids(self):
        output = output_fixture()
        with self.assertRaisesRegex(ValueError, "scope differs"):
            comparison.compare({TEST_ID}, {SPEC_FILE, "lib/extra.rb"}, output, 2)
        output["items"].clear()
        with self.assertRaisesRegex(ValueError, "projected IDs disagree"):
            comparison.compare({TEST_ID}, {SPEC_FILE}, output, 2)

    def test_comparison_requires_a_collision_diagnostic_for_each_extra_occurrence(self):
        output = output_fixture()
        output["test_reports"][0]["providers"][0]["diagnostics"].pop(0)
        with self.assertRaisesRegex(ValueError, "collision diagnostics disagree"):
            comparison.compare({TEST_ID}, {SPEC_FILE}, output, 2)

    def test_discovery_command_accepts_partial_json_but_rejects_other_failures(self):
        output = output_fixture()
        with patch.object(comparison.subprocess, "run") as run:
            run.return_value = subprocess.CompletedProcess([], 2, json.dumps(output), "partial")
            self.assertEqual(comparison.run_discovery(Path("discover"), Path("lrama")), (output, 2))
            arguments = run.call_args.args[0]
            self.assertEqual(arguments[-6:], ["--parser", "tree-sitter", "--surface", "tests", "--format", "json"])
            run.return_value = subprocess.CompletedProcess([], 2, "", "bad option")
            with self.assertRaisesRegex(ValueError, "did not emit valid JSON"):
                comparison.run_discovery(Path("discover"), Path("lrama"))
            run.return_value = subprocess.CompletedProcess([], 1, json.dumps(output), "failed")
            with self.assertRaisesRegex(ValueError, "discovery exited 1"):
                comparison.run_discovery(Path("discover"), Path("lrama"))


if __name__ == "__main__":
    unittest.main()
