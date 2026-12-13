"""Contract tests for the independent Porting package workflow."""

import re
import unittest

from scripts.test_release_workflows import WORKFLOWS, checkout_step, job_block


class PortingPackageWorkflowTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workflow = (WORKFLOWS / "porting.yml").read_text(encoding="utf-8")
        cls.core = job_block(workflow, "core")
        cls.optional = job_block(workflow, "optional")

    def test_core_package_gate_runs_on_all_platforms(self):
        self.assertIn("os: [ubuntu-latest, macos-latest, windows-latest]", self.core)
        self.assertIn("crystal: [latest]", self.core)
        self.assertIn("{ os: ubuntu-latest, crystal: '1.20.2' }", self.core)
        self.assertIn("crystal: ${{ matrix.crystal }}", self.core)
        self.assertRegex(
            self.core,
            r"(?m)^    - name: Verify isolated package installs and core CLI\n"
            r"      run: python -B scripts/verify_porting_package\.py$",
        )
        self.assertNotIn("--optional", self.core)
        self.assertNotIn("git submodule update", self.core)
        self.assertNotIn("tree-sitter-runtime", self.core)
        self.assertNotIn("libsqlite3", self.core)

    def test_windows_checks_unsupported_process_runner(self):
        self.assertRegex(
            self.core,
            r"(?m)^    - name: Verify unsupported Windows process backend\n"
            r"      if: runner\.os == 'Windows'\n"
            r"      run: python -B scripts/verify_porting_package\.py --process-only$",
        )

    def test_core_runs_exporter_and_workflow_unit_suites(self):
        self.assertRegex(
            self.core,
            r"(?m)^    - name: Test package export and workflow contract\n"
            r"      run: python -B -m unittest scripts\.test_export_porting_package "
            r"scripts\.test_porting_package_workflow$",
        )

    def test_backends_run_fixture_workflow_on_supported_process_platforms(self):
        self.assertIn("os: [ubuntu-latest, macos-latest]", self.optional)
        self.assertNotIn("windows-latest", self.optional)
        grammars = re.search(
            r"(?m)^        git submodule update --init --depth 1 -- \\\n"
            r"((?:^          grammars/tree-sitter-.*\n)+)",
            self.optional,
        )
        self.assertIsNotNone(grammars)
        self.assertEqual(
            set(re.findall(r"grammars/tree-sitter-([a-z]+)", grammars.group(1))),
            {"crystal", "go", "java", "ruby", "rust"},
        )
        self.assertIn("PORTING_DISCOVERY_GRAMMAR_DIR=", self.optional)
        self.assertRegex(
            self.optional,
            r"(?m)^    - name: Verify exported backend packages and run CLI/config fixtures\n"
            r"      run: python -B scripts/verify_porting_package\.py --optional$",
        )

    def test_package_jobs_skip_hosted_repo_dependencies_and_mandate_gates(self):
        for job in (self.core, self.optional):
            with self.subTest(job=job.splitlines()[0]):
                self.assertIn("submodules: false", checkout_step(job))
                self.assertNotRegex(job, r"(?i)shards\s+install|swi-prolog|\bz3\b|vendor/")
                self.assertNotRegex(job, r"continue-on-error|uses: actions/cache@")


if __name__ == "__main__":
    unittest.main()
