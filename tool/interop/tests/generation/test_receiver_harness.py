"""Hosted staging/command-wiring tests; receiver behavior lives in receiver/*.test.ts."""

from __future__ import annotations

import contextlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(SCRIPT_ROOT))
import run_receiver_harness as harness  # noqa: E402


class ReceiverHarnessTests(unittest.TestCase):
    def setUp(self) -> None:
        hosted = mock.patch.dict(os.environ, {
            "GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted"
        })
        hosted.start()
        self.addCleanup(hosted.stop)
        self.temporary = tempfile.TemporaryDirectory(prefix="receiver-harness-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / harness.SOURCE_PATH
        self.source.mkdir(parents=True)
        self.production_bytes = b"export const answer: number = 42;\r\n"
        (self.source / "index.ets").write_bytes(self.production_bytes)
        (self.source / "new_codec.ets").write_bytes(b"export const codec = 'production';\n")
        self.tests = self.root / harness.TEST_PATH
        self.tests.mkdir(parents=True)
        (self.tests / "host.test.ts").write_bytes(
            b"import {answer} from '../../../../interop/ohos/receiver/v1/index';\n"
        )
        (self.tests / "support.ts").write_bytes(b"export const helper = 1;\n")
        (self.tests / "nested").mkdir()
        (self.tests / "nested/codec.test.ts").write_bytes(b"// nested behavior source\n")
        self.config = self.root / harness.CONFIG_PATH
        self.config.parent.mkdir(parents=True, exist_ok=True)
        self.config.write_bytes((SCRIPT_ROOT / "receiver-harness.tsconfig.json").read_bytes())
        self.tsc = self.root / "tools/node_modules/.bin/tsc"
        self.tsc.parent.mkdir(parents=True)
        self.tsc.write_bytes(b"not executed: command wiring fake")
        self.types = self.root / "tools/node_modules/@types"
        (self.types / "node").mkdir(parents=True)
        (self.types / "node/package.json").write_text(
            json.dumps({"version": harness.EXPECTED_NODE_TYPES}), encoding="utf-8"
        )

    def test_preserves_production_bytes_and_compiles_then_executes_real_test_paths(self) -> None:
        commands: list[list[str]] = []

        def execute(command: list[str], *, cwd: Path, expected: str | None = None) -> str:
            commands.append(command)
            self.assertEqual(cwd, self.root)
            if "--version" in command:
                self.assertIn(expected, (harness.EXPECTED_NODE, harness.EXPECTED_TYPESCRIPT))
                return expected or ""
            if "--project" in command:
                config = Path(command[command.index("--project") + 1])
                stage = config.parents[2]
                self.assertEqual((stage / harness.SOURCE_PATH / "index.ts").read_bytes(), self.production_bytes)
                self.assertEqual((stage / harness.SOURCE_PATH / "new_codec.ts").read_bytes(),
                                 (self.source / "new_codec.ets").read_bytes())
                self.assertEqual((stage / harness.TEST_PATH / "support.ts").read_bytes(),
                                 (self.tests / "support.ts").read_bytes())
                self.assertEqual(config.read_bytes(), self.config.read_bytes())
                self.assertEqual(command[:2], ["pinned-node", str(self.tsc)])
                self.assertEqual(command[command.index("--typeRoots") + 1], str(self.types))
                build = Path(command[command.index("--outDir") + 1])
                for relative in ("host.test.js", "nested/codec.test.js"):
                    emitted = build / harness.TEST_PATH / relative
                    emitted.parent.mkdir(parents=True, exist_ok=True)
                    emitted.write_bytes(b"// fake compiler output for wiring inspection only\n")
                return ""
            self.assertEqual(command[:3], ["pinned-node", "--test", "--test-reporter=tap"])
            self.assertEqual(len(command), 5)
            self.assertTrue(command[3].endswith("tool/interop/tests/receiver/host.test.js"))
            self.assertTrue(command[4].endswith("tool/interop/tests/receiver/nested/codec.test.js"))
            return "# tests 2\n# pass 2\n# fail 0\n# cancelled 0"

        with mock.patch.object(harness, "_run", side_effect=execute), contextlib.redirect_stdout(io.StringIO()):
            harness.run_harness(self.root, node="pinned-node", tsc=self.tsc, type_roots=self.types)
        self.assertEqual(len(commands), 4)
        self.assertEqual(commands[0], ["pinned-node", "--version"])
        self.assertEqual(commands[1], ["pinned-node", str(self.tsc), "--version"])
        # Staging changes neither the production source nor the checkout tree.
        self.assertEqual((self.source / "index.ets").read_bytes(), self.production_bytes)
        self.assertFalse((self.source / "index.ts").exists())
        self.assertFalse((self.root / "build").exists())

    def test_no_tests_is_an_error_not_transpile_only_acceptance(self) -> None:
        (self.tests / "host.test.ts").unlink()
        (self.tests / "nested/codec.test.ts").unlink()
        with self.assertRaisesRegex(harness.HarnessError, "No hosted receiver tests"):
            harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)

    def test_suffix_collision_fails_instead_of_overwriting_production_source(self) -> None:
        (self.source / "index.ts").write_bytes(b"competing source")
        with mock.patch.object(harness, "_run", return_value=""), self.assertRaisesRegex(
            harness.HarnessError, "suffix collision"
        ):
            harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)

    def test_node_type_pin_is_enforced_before_compilation(self) -> None:
        (self.types / "node/package.json").write_text('{"version":"0.0.0"}', encoding="utf-8")
        with mock.patch.object(harness, "_run") as execute, self.assertRaisesRegex(
            harness.HarnessError, "Expected @types/node"
        ):
            harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)
        execute.assert_not_called()

    def test_entry_point_refuses_nonhosted_execution(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True), contextlib.redirect_stderr(io.StringIO()):
            with mock.patch.object(harness, "run_harness") as execute:
                self.assertEqual(harness.main([
                    "--repo-root", str(self.root), "--tsc", str(self.tsc), "--type-roots", str(self.types)
                ]), 1)
                execute.assert_not_called()

    def test_direct_runner_refuses_nonhosted_execution_before_tools_or_staging(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(harness, "_run") as execute:
            with self.assertRaisesRegex(harness.HarnessError, "GitHub-hosted"):
                harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)
            execute.assert_not_called()

    def test_missing_compiler_fails_before_invoking_any_tool(self) -> None:
        self.tsc.unlink()
        with mock.patch.object(harness, "_run") as execute:
            with self.assertRaisesRegex(harness.HarnessError, "compiler or type root is missing"):
                harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)
            execute.assert_not_called()

    def test_symlinked_input_parent_is_rejected_before_tool_invocation(self) -> None:
        outside = self.root / "external"
        outside.mkdir()
        root = self.root / "linked-core"
        root.mkdir()
        (root / "interop").symlink_to(outside, target_is_directory=True)
        with mock.patch.object(harness, "_run") as execute:
            with self.assertRaisesRegex(harness.HarnessError, "unsafe hosted harness input"):
                harness.run_harness(root, node="node", tsc=self.tsc, type_roots=self.types)
            execute.assert_not_called()

    def test_wrong_emitted_test_path_is_rejected_even_when_count_matches(self) -> None:
        def execute(command: list[str], *, cwd: Path, expected: str | None = None) -> str:
            if "--project" in command:
                build = Path(command[command.index("--outDir") + 1]) / harness.TEST_PATH
                build.mkdir(parents=True)
                (build / "wrong.test.js").write_bytes(b"// unexpected output\n")
                (build / "another.test.js").write_bytes(b"// unexpected output\n")
            return expected or ""

        with mock.patch.object(harness, "_run", side_effect=execute):
            with self.assertRaisesRegex(harness.HarnessError, "emitted test paths"):
                harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)

    def test_no_passing_behavioral_tests_cannot_satisfy_harness(self) -> None:
        def execute(command: list[str], *, cwd: Path, expected: str | None = None) -> str:
            if "--project" in command:
                build = Path(command[command.index("--outDir") + 1]) / harness.TEST_PATH
                for source in self.tests.rglob("*.test.ts"):
                    target = build / source.relative_to(self.tests).with_suffix(".js")
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(b"// skipped tests\n")
            if "--test" in command:
                return "# tests 2\n# pass 0\n# fail 0\n# cancelled 0\n# skipped 2"
            return expected or ""

        with mock.patch.object(harness, "_run", side_effect=execute):
            with self.assertRaisesRegex(harness.HarnessError, "requires passing behavioral tests"):
                harness.run_harness(self.root, node="node", tsc=self.tsc, type_roots=self.types)

    def test_version_mismatch_and_tool_failure_propagate(self) -> None:
        version = mock.Mock(returncode=0, stdout="v0.0.0\n")
        failure = mock.Mock(returncode=9, stdout="actual tool failure\n")
        with mock.patch.object(harness.subprocess, "run", return_value=version):
            with self.assertRaisesRegex(harness.HarnessError, "Unexpected pinned tool version"):
                harness._run(["node", "--version"], cwd=self.root, expected=harness.EXPECTED_NODE)
        with mock.patch.object(harness.subprocess, "run", return_value=failure):
            with self.assertRaisesRegex(harness.HarnessError, "actual tool failure"):
                harness._run(["node", "--test"], cwd=self.root)


if __name__ == "__main__":
    unittest.main()
