import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

# Support both `python -m unittest scripts.test_release_smoke` and direct runs.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from scripts import release_smoke


class ReleaseSmokeOutputTests(unittest.TestCase):
    def test_success_message_is_ascii_for_legacy_console_encodings(self):
        self.assertTrue(release_smoke.success_message("java").isascii())


class ReleaseSmokeTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.scratch = Path(self.temporary.name).resolve()

    def write_reports(self, language="java"):
        method = "Size" if language == "go" else "size"
        (self.scratch / "maps.tsv").write_text(
            "# total=2 matched=2\n"
            "source_id\tsource_name\ttarget_id\ttarget_name\tstatus\n"
            "class-id\tWidget\ttarget-class\tWidget\tmatched\n"
            f"method-id\tWidget.{method}\ttarget-method\tWidget.size\tmatched\n",
            encoding="utf-8",
        )
        (self.scratch / "surfaces.tsv").write_text(
            "source_id\ttarget_id\tstatus\tsource_arity\ttarget_arity\treturn_match\n"
            "method-id\ttarget-method\tsurface_match\t0\t0\tfalse\n", encoding="utf-8",
        )
        (self.scratch / "maps.pl").write_text("maps_to('method-id', 'target-method').\n")
        (self.scratch / "port-concepts.jsonl").write_text('{"concept": "size"}\n')

    def test_discovery_requires_provenance_on_every_row(self):
        good = "widget.java::class::Widget\tclass\tported\t-\tparser=tree-sitter\n"
        release_smoke.check_discovery(good, {"Widget"})
        for bad in ("", "# Widget parser=tree-sitter\n", good.replace("tree-sitter", "regex"),
                    good.replace("parser=tree-sitter", ""),
                    good + "other::function::size\tfunction\tported\t-\tparser=regex\n",
                    good.replace("::Widget", "::OtherWidget")):
            with self.subTest(bad=bad), self.assertRaises(RuntimeError):
                release_smoke.check_discovery(bad, {"Widget"})

    def test_discovery_requires_the_requested_declaration_id(self):
        expected_ids = frozenset({"widget.go::type::Mode"})
        auxiliary = "widget.go::definition.type::Mode\tdefinition.type\tported\t-\tparser=tree-sitter\n"
        with self.assertRaisesRegex(RuntimeError, "widget.go::type::Mode"):
            release_smoke.check_discovery(auxiliary, {"Mode"}, expected_ids=expected_ids)
        declaration = auxiliary.replace("definition.type", "type")
        release_smoke.check_discovery(auxiliary + declaration, {"Mode"}, expected_ids=expected_ids)

    def test_declarations_require_ast_provenance_and_expected_names(self):
        path = self.scratch / "declarations.jsonl"
        good = [{"name": name, "extraction_method": "tree_sitter_ast"}
                for name in ("Widget", "size")]
        path.write_text(json.dumps({"declarations": good}) + "\n")
        release_smoke.check_declarations(path, {"Widget", "size"})
        for declarations in ([], good[:1],
                             [good[0], {"name": "size", "extraction_method": "regex"}]):
            path.write_text(json.dumps({"declarations": declarations}) + "\n")
            with self.subTest(declarations=declarations), self.assertRaises(RuntimeError):
                release_smoke.check_declarations(path, {"Widget", "size"})

    def test_reports_allow_unmapped_return_type_names(self):
        for language in ("java", "go"):
            self.write_reports(language)
            release_smoke.check_reports(self.scratch, language)

    def test_reports_reject_empty_header_only_or_incorrect_mappings(self):
        for mutation in (lambda text: "", lambda text: text.splitlines()[1] + "\n",
                         lambda text: text.replace("Widget.size", "Widget.wrong"),
                         lambda text: text.replace("matched", "unmapped_source"),
                         lambda text: text.replace("class-id\tWidget", "class-id\tOther"),
                         lambda text: text.replace("target-method", "-")):
            self.write_reports()
            path = self.scratch / "maps.tsv"
            path.write_text(mutation(path.read_text()))
            with self.subTest(mutation=mutation), self.assertRaises(RuntimeError):
                release_smoke.check_reports(self.scratch, "java")

    def test_reports_reject_empty_wrong_or_unrelated_surfaces(self):
        for mutation in (lambda text: "", lambda text: text.splitlines()[0] + "\n",
                         lambda text: text.replace("surface_match", "surface_mismatch"),
                         lambda text: text.replace("method-id", "another-id"),
                         lambda text: text.replace("target-method", "another-target"),
                         lambda text: text.replace("\t0\t0\t", "\t1\t1\t")):
            self.write_reports()
            path = self.scratch / "surfaces.tsv"
            path.write_text(mutation(path.read_text()))
            with self.subTest(mutation=mutation), self.assertRaises(RuntimeError):
                release_smoke.check_reports(self.scratch, "java")

    def test_reports_reject_empty_auxiliary_artifacts(self):
        for name in ("maps.pl", "port-concepts.jsonl"):
            self.write_reports()
            (self.scratch / name).write_text("")
            with self.subTest(name=name), self.assertRaises(RuntimeError):
                release_smoke.check_reports(self.scratch, "java")

    def test_environment_removes_external_overrides_and_isolates_storage(self):
        inherited = {"PATH": "/bin", "HOME": "/outside", "XDG_CONFIG_DIRS": "/outside",
                     "CHIASMUS_GRAMMAR_DIR": "/outside", "CHIASMUS_HOME": "/outside",
                     "CHIASMUS_CACHE_DIR": "/outside", "CHIASMUS_FACTS_CACHE_DIR": "/outside",
                     "CHIASMUS_FACTS_REPO_KEY": "outside", "CHIASMUS_FUTURE_OVERRIDE": "outside",
                     "PORTING_DISCOVERY_GRAMMAR_DIR": "/outside", "TREE_SITTER_MANAGER_GRAMMAR_DIR": "/outside"}
        root = self.scratch / "package"
        with patch.dict(os.environ, inherited, clear=True):
            environment = release_smoke.isolated_environment(root, self.scratch)
            self.assertEqual(dict(os.environ), inherited)
        self.assertEqual(environment["PATH"], "/bin")
        self.assertNotIn("PORTING_DISCOVERY_GRAMMAR_DIR", environment)
        self.assertNotIn("TREE_SITTER_MANAGER_GRAMMAR_DIR", environment)
        self.assertEqual({key for key in environment if key.startswith("CHIASMUS_")},
                         {"CHIASMUS_GRAMMAR_DIR"})
        self.assertEqual(environment["CHIASMUS_GRAMMAR_DIR"], str(root / "grammars"))
        for key in ("HOME", "USERPROFILE", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME",
                    "XDG_STATE_HOME", "XDG_RUNTIME_DIR", "XDG_CONFIG_DIRS", "XDG_DATA_DIRS",
                    "APPDATA", "LOCALAPPDATA", "TMPDIR", "TMP", "TEMP"):
            with self.subTest(key=key):
                self.assertTrue(Path(environment[key]).is_relative_to(self.scratch))
                self.assertTrue(Path(environment[key]).is_dir())

    def test_run_passes_cwd_and_checks_exact_expected_exit_status(self):
        result = subprocess.CompletedProcess(["tool"], 2, "status\tincomplete\n", "")
        with patch.object(release_smoke.subprocess, "run", return_value=result) as child:
            self.assertEqual(release_smoke.run(["tool"], {}, self.scratch, expected_code=2),
                             result.stdout)
            self.assertEqual(child.call_args.kwargs["cwd"], self.scratch)
            with self.assertRaises(RuntimeError):
                release_smoke.run(["tool"], {}, self.scratch)
            result.returncode = 0
            with self.assertRaises(RuntimeError):
                release_smoke.run(["tool"], {}, self.scratch, expected_code=2)

    def test_relative_package_root_is_absolute_and_help_is_isolated(self):
        root = self.scratch / "relative-package"
        root.mkdir()
        (root / "grammars").mkdir()
        (root / "grammars" / "fixture.so").write_text("placeholder")
        for name in ("discover", "facts", "parity", "plan", "complete"):
            binary = root / f"chiasmus-{name}.exe"
            binary.write_text("placeholder")
        calls = []

        def stop_after_help(command, environment, cwd, **kwargs):
            calls.append((command, environment, cwd))
            if len(calls) == 5:
                raise RuntimeError("stop after help")
            return "help"

        with patch.object(release_smoke, "run", side_effect=stop_after_help):
            with self.assertRaisesRegex(RuntimeError, "stop after help"):
                release_smoke.smoke(root, "windows-x86_64")
        for command, environment, cwd in calls:
            self.assertEqual(Path(command[0]).parent, root.resolve())
            self.assertTrue(command[0].endswith(".exe"))
            self.assertTrue(cwd.is_absolute())
            self.assertNotEqual(cwd, Path.cwd())
            self.assertTrue(Path(environment["HOME"]).is_relative_to(cwd))

    def test_resolve_tools_requires_all_package_executables_and_grammars(self):
        root = self.scratch / "package"
        root.mkdir()
        (root / "grammars").mkdir()
        (root / "grammars" / "fixture.so").write_text("placeholder")
        for name in ("discover", "facts", "parity", "plan", "complete"):
            binary = root / f"chiasmus-{name}"
            binary.write_text("placeholder")
            binary.chmod(0o755)

        tools = release_smoke.resolve_tools(root, "linux-x86_64")
        self.assertEqual(set(tools), {"discover", "facts", "parity", "plan", "complete"})
        self.assertTrue(all(Path(path).is_absolute() for path in tools.values()))

        (root / "chiasmus-plan").unlink()
        with self.assertRaisesRegex(RuntimeError, "chiasmus-plan"):
            release_smoke.resolve_tools(root, "linux-x86_64")

        (root / "chiasmus-plan").write_text("placeholder")
        (root / "chiasmus-plan").chmod(0o644)
        if os.name != "nt":
            with self.assertRaisesRegex(RuntimeError, "executable"):
                release_smoke.resolve_tools(root, "linux-x86_64")

        (root / "chiasmus-plan").chmod(0o755)
        (root / "grammars" / "fixture.so").unlink()
        with self.assertRaisesRegex(RuntimeError, "grammars"):
            release_smoke.resolve_tools(root, "linux-x86_64")

        (root / "grammars" / "fixture.so").write_text("placeholder")
        external = self.scratch / "external-plan"
        external.write_text("placeholder")
        external.chmod(0o755)
        (root / "chiasmus-plan").unlink()
        try:
            (root / "chiasmus-plan").symlink_to(external)
        except OSError:
            # Windows runners may lack permission to create symlinks.
            return
        with self.assertRaisesRegex(RuntimeError, "inside the package"):
            release_smoke.resolve_tools(root, "linux-x86_64")

    def test_manifest_requires_exact_porting_binary_only_when_advertised(self):
        root = self.scratch / "package"
        root.mkdir()
        (root / "grammars").mkdir()
        (root / "grammars" / "fixture.dll").write_text("placeholder")
        for name in ("discover", "facts", "parity", "plan", "complete"):
            (root / f"chiasmus-{name}.exe").write_text("placeholder")
        manifest = root / release_smoke.MANIFEST_NAME
        manifest.write_text(json.dumps({"capabilities": {"discover": ["tree-sitter"]}}))
        self.assertNotIn("porting", release_smoke.resolve_tools(root, "windows-x86_64"))

        manifest.write_text(json.dumps({"capabilities": {"porting": ["cli-v1"]}}))
        (root / "chiasmus-porting").write_text("wrong platform")
        with self.assertRaisesRegex(RuntimeError, r"chiasmus-porting\.exe"):
            release_smoke.resolve_tools(root, "windows-x86_64")
        executable = root / "chiasmus-porting.exe"
        executable.write_text("placeholder")
        tools = release_smoke.resolve_tools(root, "windows-x86_64")
        self.assertEqual(tools["porting"], str(executable.resolve()))

    def test_release_smoke_invokes_advertised_porting_from_the_package(self):
        root = self.scratch / "package"
        grammar_dir = root / "grammars"
        grammar_dir.mkdir(parents=True)
        (grammar_dir / "fixture.dll").write_text("placeholder")
        for name in ("discover", "facts", "parity", "plan", "complete", "porting"):
            (root / f"chiasmus-{name}.exe").write_text("placeholder")
        (root / release_smoke.MANIFEST_NAME).write_text(json.dumps({"capabilities": {"porting": ["cli-v1"]}}))
        with (
            patch.object(release_smoke, "run", return_value="help"),
            patch.object(release_smoke, "check_cli_options"),
            patch.object(release_smoke, "check_packaged_porting", side_effect=RuntimeError("porting probe")) as check,
        ):
            with self.assertRaisesRegex(RuntimeError, "porting probe"):
                release_smoke.smoke(root, "windows-x86_64")
        check.assert_called_once()
        binary, platform, grammars, environment, cwd = check.call_args.args
        self.assertEqual(Path(binary), root / "chiasmus-porting.exe")
        self.assertEqual(platform, "windows-x86_64")
        self.assertEqual(grammars, grammar_dir)
        self.assertEqual(environment["CHIASMUS_GRAMMAR_DIR"], str(grammar_dir))
        self.assertNotEqual(cwd, root)

    @staticmethod
    def porting_capabilities(process_supported):
        commands = "inventory refresh reconcile plan discover typed initialize update migrate".split()
        if process_supported:
            commands += ["verify", "check", "complete"]
        return {"version": 1, "command": "capabilities", "result": {
            "capability": "porting.cli-v1", "protocol_version": 1, "commands": commands,
            "native_discovery": True, "typed_extraction": True, "sqlite": True,
            "process_backend": True, "process_verification": process_supported,
        }}

    def test_porting_capabilities_fail_closed_on_missing_backend_or_wrong_platform(self):
        for process_supported in (False, True):
            capabilities = self.porting_capabilities(process_supported)
            release_smoke.check_porting_capabilities(json.dumps(capabilities), process_supported)
            with self.assertRaisesRegex(RuntimeError, "platform process"):
                release_smoke.check_porting_capabilities(json.dumps(capabilities), not process_supported)
        for field in ("native_discovery", "typed_extraction", "sqlite", "process_backend"):
            capabilities = self.porting_capabilities(True)
            capabilities["result"][field] = False
            with self.subTest(field=field), self.assertRaisesRegex(RuntimeError, field):
                release_smoke.check_porting_capabilities(json.dumps(capabilities), True)
        capabilities = self.porting_capabilities(False)
        capabilities["result"]["commands"].append("verify")
        with self.assertRaisesRegex(RuntimeError, "command set"):
            release_smoke.check_porting_capabilities(json.dumps(capabilities), False)

    def test_porting_smoke_selects_real_workflow_for_platform_and_keeps_native_checks(self):
        for platform, supported in (("darwin-aarch64", True), ("linux-x86_64", True),
                                    ("windows-x86_64", False)):
            with self.subTest(platform=platform), tempfile.TemporaryDirectory() as directory:
                scratch = Path(directory)
                environment = {"CHIASMUS_GRAMMAR_DIR": str(scratch / "grammars")}
                binary = "chiasmus-porting" if supported else "chiasmus-porting.exe"
                output = json.dumps(self.porting_capabilities(supported))
                with (
                    patch.object(release_smoke, "run", return_value=output) as child,
                    patch.object(release_smoke, "check_porting_native") as native,
                    patch.object(release_smoke, "verify_workflow") as full,
                    patch.object(release_smoke, "check_porting_without_process") as without_process,
                ):
                    release_smoke.check_packaged_porting(binary, platform, scratch / "grammars",
                                                          environment, scratch)
                child.assert_called_once_with([binary, "capabilities"], environment, scratch)
                native.assert_called_once()
                self.assertEqual(native.call_args.args[1], scratch / "grammars")
                self.assertEqual(full.call_count, int(supported))
                self.assertEqual(without_process.call_count, int(not supported))
                driver = native.call_args.args[0]
                self.assertEqual(driver.env, environment)
                config = json.loads(driver.config.read_text(encoding="utf-8"))
                self.assertEqual("verification" in config["workflow"], supported)
                self.assertEqual((driver.root / "target/collector.sh").exists(), supported)

    def test_cli_options_used_by_the_skill_are_required(self):
        good = {
            "discover": "--cache-dir --surface --format",
            "facts": "--cache-dir --declarations-out",
            "parity": "--source-declarations --target-declarations --bundle-dir --cache-dir",
        }
        release_smoke.check_cli_options(good)
        for tool, option in (("discover", "--cache-dir"), ("discover", "--surface"),
                             ("discover", "--format"), ("facts", "--declarations-out"),
                             ("parity", "--target-declarations"), ("parity", "--bundle-dir"),
                             ("parity", "--cache-dir")):
            help_output = dict(good)
            help_output[tool] = help_output[tool].replace(option, "")
            with self.subTest(tool=tool, option=option), self.assertRaises(RuntimeError):
                release_smoke.check_cli_options(help_output)

    def test_ruby_facts_require_native_names_and_full_spans(self):
        facts = "\n".join((
            "defines('ruby/worker.rb', 'Demo', interface, 1, 9).",
            "defines('ruby/worker.rb', 'Worker', class, 2, 8).",
            "defines('ruby/worker.rb', run, method, 3, 4).",
            "defines('ruby/worker.rb', build, method, 6, 7).",
            "qualified_name('ruby/worker.rb', run, 'Worker.run').",
            "qualified_name('ruby/worker.rb', build, 'Worker.build').",
        ))
        cases = (facts, facts.replace("/", "\\"), "% chiasmus-facts language=ruby files=1",
                 facts.replace("method, 3, 4", "method, 3, 3"),
                 facts.replace("Worker.build", "Demo.Worker.build"))
        for stdout in cases:
            with self.subTest(stdout=stdout), tempfile.TemporaryDirectory() as directory:
                scratch = Path(directory)

                def facts_child(command, environment, cwd):
                    self.assertEqual(command[:5], ["packaged-facts", "--language", "ruby", "--dir", "ruby"])
                    self.assertEqual(cwd, scratch)
                    self.assertIn("def self.build", (cwd / "ruby" / "worker.rb").read_text())
                    return stdout

                with patch.object(release_smoke, "run", side_effect=facts_child):
                    if stdout in cases[:2]:
                        release_smoke.check_ruby_facts("packaged-facts", {}, scratch)
                    else:
                        with self.assertRaisesRegex(RuntimeError, "Ruby facts missing"):
                            release_smoke.check_ruby_facts("packaged-facts", {}, scratch)

    def test_rspec_smoke_checks_static_and_partial_results_directly_and_with_a_cache(self):
        invocations = []

        def discover_child(command, environment, cwd, *, expected_code):
            root = Path(command[command.index("--dir") + 1])
            source = (root / "spec" / "account_spec.rb").read_text(encoding="utf-8")
            self.assertEqual(command[:3], ["packaged-discover", "--language", "ruby"])
            self.assertIn('RSpec.describe("Account")', source)
            self.assertEqual(cwd, self.scratch)
            self.assertEqual(command[command.index("--format") + 1], "json")
            self.assertEqual(command[command.index("--surface") + 1], "tests")
            partial = root.name == "partial"
            self.assertEqual(expected_code, 2 if partial else 0)
            self.assertEqual(source.count('it("opens")'), 2 if partial else 1)
            self.assertEqual('it("changes #{kind}")' in source, partial)
            invocations.append((root.name, "--cache-dir" in command))
            return json.dumps(self.rspec_output(partial))

        with patch.object(release_smoke, "run", side_effect=discover_child):
            release_smoke.check_rspec_discovery("packaged-discover", {}, self.scratch)
        self.assertEqual(invocations, [("complete", False), ("complete", True), ("complete", True),
                                       ("partial", False), ("partial", True), ("partial", True)])

    def test_rspec_output_rejects_missing_occurrences_provenance_and_diagnostics(self):
        good = self.rspec_output(True)
        examples = ["opens", "opens", "changes #{kind}"]
        diagnostics = {"test_id_collision": 3, "rspec_dynamic_description": 4}
        release_smoke.check_rspec_output(json.dumps(good), "partial", examples, diagnostics)
        for field in ("schema_version", "descriptor", "candidates", "diagnostics", "items"):
            result = self.rspec_output(True)
            if field == "schema_version":
                result[field] = 2
            elif field == "items":
                result[field].pop()
            else:
                result["test_reports"][0]["providers"][0].pop(field)
            with self.subTest(field=field), self.assertRaisesRegex(RuntimeError, "RSpec discovery"):
                release_smoke.check_rspec_output(json.dumps(result), "partial", examples, diagnostics)

    @staticmethod
    def rspec_output(partial):
        status = "partial" if partial else "ok"
        path = "spec/account_spec.rb"
        diagnostics = [{"code": "test_id_collision", "span": {"start_line": 3}},
                       {"code": "rspec_dynamic_description", "span": {"start_line": 4}}] if partial else []
        names = ["opens", "opens", "changes #{kind}"] if partial else ["opens"]
        candidates = [{"name": name, "span": {"start_line": line}} for line, name in enumerate(names, 2)]
        descriptor = {"id": "chiasmus.rspec", "version": "1", "language": "ruby", "surface": "tests"}
        provider = {"descriptor": descriptor, "status": status, "candidates": candidates, "diagnostics": diagnostics}
        report = {"status": status, "file_path": path, "language": "ruby", "providers": [provider]}
        items = [{"id": f"{path}::test::{name}", "kind": "test", "scope": "test", "file": path,
                  "span": candidates[names.index(name)]["span"]} for name in dict.fromkeys(names)]
        return {"schema_version": 1, "surface": "tests", "parser_mode": "tree-sitter", "items": items,
                "test_reports": [report]}

    def planning_child(self, command, environment, cwd, **kwargs):
        self.assertEqual(cwd, self.scratch)
        if "rank" in command:
            return json.dumps({"reports": [{"name": "smoke", "file": "src/api.ts"}]})
        inventory = Path(command[command.index("--inventory") + 1]).read_text()
        complete = "\tported\t" in inventory
        if "--query" in command:
            query = command[command.index("--query") + 1]
            return "src/api.ts::function::smoke\n" if (query == "complete") == complete else ""
        self.assertEqual(kwargs["expected_code"], 0 if complete else 2)
        return (f"status\t{'complete' if complete else 'incomplete'}\n"
                f"complete_count\t{int(complete)}\nincomplete_count\t{int(not complete)}\n")

    def test_planning_checks_both_complete_and_incomplete_fixtures(self):
        with patch.object(release_smoke, "run", side_effect=self.planning_child) as child:
            release_smoke.check_planning(lambda name: name, {}, self.scratch)
        self.assertEqual(child.call_count, 8)

    def test_planning_rejects_empty_rank_or_incorrect_completion_output(self):
        for failure in ("rank", "status", "ids"):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as directory:
                self.scratch = Path(directory)

                def bad_child(command, environment, cwd, **kwargs):
                    if failure == "rank" and "rank" in command:
                        return '{"reports": []}'
                    if failure == "status" and "rank" not in command and "--query" not in command:
                        return "status\tcomplete\ncomplete_count\t0\nincomplete_count\t0\n"
                    if failure == "ids" and "--query" in command:
                        return "wrong-id\n"
                    return self.planning_child(command, environment, cwd, **kwargs)

                with patch.object(release_smoke, "run", side_effect=bad_child):
                    with self.assertRaises(RuntimeError):
                        release_smoke.check_planning(lambda name: name, {}, self.scratch)


if __name__ == "__main__":
    unittest.main()
