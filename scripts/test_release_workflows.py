"""Contract tests for release publication and build submodule selection."""

from __future__ import annotations

import json
from pathlib import Path
import re
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github" / "workflows"
BUILD_GRAMMAR_SELECTOR = ROOT / "scripts" / "init_build_grammars.sh"


def named_block(text: str, name: str, indent: int) -> str:
    """Return a YAML mapping block using its indentation boundary."""
    lines = text.splitlines()
    start = next(
        (index for index, line in enumerate(lines) if line == " " * indent + name + ":"),
        None,
    )
    if start is None:
        raise AssertionError(f"missing YAML block {name!r} at indent {indent}")

    end = len(lines)
    for index in range(start + 1, len(lines)):
        line = lines[index]
        if line.strip() and len(line) - len(line.lstrip()) <= indent:
            end = index
            break
    return "\n".join(lines[start:end])


def job_block(text: str, job: str) -> str:
    return named_block(named_block(text, "jobs", 0), job, 2)


def checkout_step(job: str) -> str:
    lines = job.splitlines()
    start = next(
        (index for index, line in enumerate(lines) if "uses: actions/checkout@" in line),
        None,
    )
    if start is None:
        raise AssertionError("job has no actions/checkout step")

    end = len(lines)
    for index in range(start + 1, len(lines)):
        if re.match(r"^\s{4}- ", lines[index]):
            end = index
            break
    return "\n".join(lines[start:end])


class ReleaseWorkflowTest(unittest.TestCase):
    def setUp(self) -> None:
        self.release = (WORKFLOWS / "release.yml").read_text()
        self.ci = (WORKFLOWS / "ci.yml").read_text()

    def test_dispatch_builds_artifacts_without_publishing_and_tags_publish_after_build(self) -> None:
        triggers = named_block(self.release, "on", 0)
        self.assertIn("tags: ['v*']", triggers)
        self.assertIn("workflow_dispatch:", triggers)

        publish = job_block(self.release, "publish")
        permissions = named_block(self.release, "permissions", 0)
        self.assertIn("contents: read", permissions)
        self.assertRegex(publish, r"(?m)^\s+needs:\s*\[build, source-package\]\s*$")
        self.assertRegex(publish, r"(?m)^\s+if:.*github\.event_name.*push")
        self.assertRegex(publish, r"(?m)^\s+if:.*startsWith\(github\.ref,\s*'refs/tags/v'\)")
        self.assertRegex(publish, r"(?m)^\s+contents:\s*write\s*$")
        self.assertIn("softprops/action-gh-release@", publish)

        source_job = job_block(self.release, "source-package")
        self.assertIn("uses: ./.github/workflows/porting.yml", source_job)
        self.assertNotRegex(source_job, r"(?m)^\s+if:")
        source_workflow = (WORKFLOWS / "porting.yml").read_text()
        self.assertIn("workflow_call:", named_block(source_workflow, "on", 0))

    def test_release_matrix_uploads_artifacts_for_all_three_platforms(self) -> None:
        build = job_block(self.release, "build")
        for runner in ("ubuntu-latest", "macos-latest", "windows-latest"):
            self.assertIn(f"os: {runner}", build)
        self.assertIn("python scripts/test_release_workflows.py", build)
        self.assertIn("uses: actions/upload-artifact@", build)

    def test_release_manifest_matches_graph_cache_version(self) -> None:
        hosted_cache = (ROOT / "src" / "chiasmus" / "graph" / "cache.cr").read_text()
        self.assertRegex(hosted_cache, r"(?m)^\s*EXTRACTION_CACHE_VERSION\s*=\s*Porting::ExtractionCache::VERSION\s*$")
        cache_source = (ROOT / "src" / "porting" / "extraction_cache.cr").read_text()
        cache_version = re.search(r'(?m)^\s*VERSION\s*=\s*"([^"]+)"\s*$', cache_source)
        self.assertIsNotNone(cache_version)
        schemas_argument = re.search(r"--schemas-json '([^']+)'", self.release)
        self.assertIsNotNone(schemas_argument)
        self.assertEqual(json.loads(schemas_argument.group(1))["extraction_cache"], cache_version.group(1))

    def test_release_smoke_unit_tests_run_in_all_matrix_jobs(self) -> None:
        build = job_block(self.release, "build")
        self.assertIn("python scripts/test_release_smoke.py", build)

    def test_porting_producer_feeds_build_and_complete_archive_workflows(self) -> None:
        build = job_block(self.release, "build")
        clis = job_block(self.ci, "build-clis")
        self.assertIn("python scripts/test_build_porting_distribution.py", build)
        for job in (build, clis):
            self.assertIn("scripts/build_porting_distribution.py", job)
            self.assertNotIn("--allow-dirty", job)
            self.assertNotIn("--dependency-source", job)
        self.assertIn('dist/chiasmus/chiasmus-porting${{ matrix.ext }}', build)
        self.assertIn('--source-commit "$(git rev-parse HEAD)"', build)
        self.assertEqual(build.count("--require-capability porting.cli-v1"), 2)
        capabilities = json.loads(re.search(r"--capabilities-json '([^']+)'", build).group(1))
        self.assertIn("cli-v1", capabilities["porting"])
        schemas = json.loads(re.search(r"--schemas-json '([^']+)'", build).group(1))
        self.assertEqual(schemas["porting_cli"], 1)

    def test_release_archives_porting_engine_source_once_and_hashes_it(self) -> None:
        build = job_block(self.release, "build")
        source_upload = build.split("- name: Upload Porting engine source archive", 1)[1]
        self.assertIn("if: runner.os == 'Linux'", source_upload)
        self.assertIn("if-no-files-found: error", source_upload)
        package_manifest = (ROOT / "packaging" / "porting" / "shard.yml").read_text()
        version = re.search(r"(?m)^version: (.+)$", package_manifest).group(1)
        self.assertIn(f"PORTING_SOURCE_ARCHIVE: dist/porting-engine-{version}-source.tar.gz", build)
        self.assertIn("sha256sum chiasmus-* porting-engine-*-source.tar.gz", job_block(self.release, "publish"))

    def test_release_archive_names_keep_tags_and_use_safe_commit_refs_for_candidates(self) -> None:
        build = job_block(self.release, "build")
        naming = build.split("- name: Set archive reference", 1)[1].split("\n    - ", 1)[0]
        self.assertIn('if [[ "$GITHUB_REF" == refs/tags/v* ]]', naming)
        self.assertIn('artifact_ref="$GITHUB_REF_NAME"', naming)
        self.assertIn('=~ ^v[A-Za-z0-9._-]+$', naming)
        self.assertIn('source_commit=$(git rev-parse HEAD)', naming)
        self.assertIn('artifact_ref="candidate-$source_commit"', naming)
        self.assertIn('>> "$GITHUB_ENV"', naming)
        self.assertNotIn("github.ref_name", build)
        archive = build.split("- name: Package (unix)", 1)[1]
        self.assertEqual(archive.count('${ARTIFACT_REF}.tar.gz'), 3)
        self.assertEqual(archive.count('${ARTIFACT_REF}.zip'), 2)
        self.assertIn("path: chiasmus-${{ runner.os }}-${{ matrix.arch }}-${{ env.ARTIFACT_REF }}.*", archive)

    def test_windows_archive_expands_the_shared_artifact_ref_in_bash(self) -> None:
        package = self.release.split("- name: Package (windows)", 1)[1].split("\n    - ", 1)[0]
        self.assertIn("shell: bash", package)
        self.assertIn('${ARTIFACT_REF}.zip', package)


    def test_release_advertises_and_verifies_static_rspec_discovery(self) -> None:
        capabilities_argument = re.search(r"--capabilities-json '([^']+)'", self.release)
        self.assertIsNotNone(capabilities_argument)
        discover = json.loads(capabilities_argument.group(1))["discover"]
        self.assertTrue({"test-reports", "rspec-static"} <= set(discover))
        archive = self.release.split("- name: Verify and smoke-test packaged archive", 1)[1]
        archive = archive.split("- name: Upload artifact", 1)[0]
        self.assertIn("--require-capability discover.test-reports", archive)
        self.assertIn("--require-capability discover.rspec-static", archive)
        self.assertIn("python scripts/release_smoke.py", archive)

    def test_release_workflow_contract_uses_bash_on_all_platforms(self) -> None:
        step = re.search(
            r"(?ms)^    - name: Test release workflow contract\n(.*?)(?=^    - |\Z)",
            self.release,
        )
        self.assertIsNotNone(step, "release workflow contract step is missing")
        self.assertRegex(step.group(1), r"(?m)^      shell: bash$")

    def test_release_and_ci_build_jobs_initialize_grammar_submodules_without_openapi_cr(self) -> None:
        jobs = (
            ("release build", job_block(self.release, "build")),
            ("CI build-clis", job_block(self.ci, "build-clis")),
        )
        for label, job in jobs:
            with self.subTest(job=label):
                checkout = checkout_step(job)
                self.assertRegex(checkout, r"(?m)^\s+submodules:\s*false\s*$")
                self.assertNotRegex(checkout, r"(?i)recursive|vendor/openapi_cr")
                self.assertIn(
                    "bash scripts/init_build_grammars.sh",
                    job,
                    msg=f"{label} must initialize only the build grammars",
                )
                self.assertNotIn("vendor/openapi_cr", job)

    def test_build_submodule_selector_lists_only_pinned_grammars(self) -> None:
        selector = BUILD_GRAMMAR_SELECTOR.read_text()
        result = subprocess.run(
            ["git", "ls-files", "--stage", "-z", "--", "grammars"],
            cwd=ROOT,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))

        # The selector filters the index for gitlinks under grammars/tree-sitter-*.
        # Read the same metadata directly so this contract works on Windows Python
        # installations that do not provide a usable `bash` executable.
        paths = []
        for entry in result.stdout.split(b"\0"):
            if not entry:
                continue
            metadata, separator, raw_path = entry.partition(b"\t")
            self.assertTrue(separator, f"malformed git ls-files entry: {entry!r}")
            mode = metadata.split(b" ", 1)[0]
            path = raw_path.decode("utf-8")
            if mode == b"160000" and path.startswith("grammars/tree-sitter-"):
                paths.append(path)

        self.assertGreaterEqual(len(paths), 10)
        self.assertEqual(len(paths), len(set(paths)))
        self.assertTrue(all(path.startswith("grammars/tree-sitter-") for path in paths))
        self.assertNotIn("vendor/openapi_cr", paths)

        self.assertIn('[[ "${metadata}" == 160000\\ * ]]', selector)
        self.assertIn('[[ "${path}" == grammars/tree-sitter-* ]]', selector)
        self.assertIn("--list)", selector)
        self.assertIn("printf '%s\\n' \"${grammar_paths[@]}\"", selector)

    def test_ci_test_jobs_may_keep_recursive_submodules(self) -> None:
        test_job = job_block(self.ci, "test")
        self.assertIn("submodules: recursive", checkout_step(test_job))

    def test_release_build_installs_solver_libraries_on_unix_platforms(self) -> None:
        self.assertRegex(
            self.release,
            r"(?s)name: Install Linux dependencies.*?sudo apt-get install -y(?=[^\n]*swi-prolog)(?=[^\n]*libz3)[^\n]*",
        )
        self.assertRegex(
            self.release,
            r"(?s)name: Install macOS dependencies.*?brew install(?=[^\n]*swi-prolog)(?=[^\n]*z3)[^\n]*",
        )

    def test_windows_builds_install_native_libraries_and_package_runtime_dlls(self) -> None:
        for label, workflow, job_name in (
            ("release", self.release, "build"),
            ("CI", self.ci, "build-clis"),
        ):
            with self.subTest(workflow=label):
                job = job_block(workflow, job_name)
                windows_dependencies = re.search(
                    r"(?ms)^    - name: Install Windows dependencies\n(.*?)(?=^    - |\Z)",
                    job,
                )
                self.assertIsNotNone(windows_dependencies)
                block = windows_dependencies.group(1)
                self.assertRegex(block, r"(?i)vcpkg install[^\n]*sqlite3:x64-windows")
                self.assertIn(r"x64-windows\lib", block)
                self.assertIn(r"x64-windows\bin", block)
                self.assertIn("$GITHUB_PATH", block)

        self.assertRegex(
            self.release,
            r"(?s)name: Copy Windows runtime libraries.*?sqlite3\.dll",
        )

    def test_windows_release_build_omits_server_that_needs_unbundled_swi_prolog(self) -> None:
        build = job_block(self.release, "build")
        build_step = re.search(
            r"(?ms)^    - name: Build binaries\n(.*?)(?=^    - |\Z)",
            build,
        )
        self.assertIsNotNone(build_step)
        self.assertRegex(
            build_step.group(1),
            r'(?s)if \[ "\$\{\{ runner\.os \}\}" != "Windows" \]; then\s+'
            r'crystal build --release -o dist/chiasmus/chiasmus\$\{\{ matrix\.ext \}\} src/chiasmus_cli\.cr',
        )


if __name__ == "__main__":
    unittest.main()
