"""Hosted source tests for deterministic identity catalog generation."""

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
import generate_catalog  # noqa: E402


EXPECTED = [
    ("qflistudio-cpp", "cpp", "com.azurekiln.qfli.cpp.toolchain", "com.azurekiln.qfli.cpp"),
    ("qflistudio-dart", "dart", "com.azurekiln.qfli.dart.toolchain", "com.azurekiln.qfli.dart"),
    ("qflistudio-go", "go", "com.azurekiln.qfli.go.toolchain", "com.azurekiln.qfli.go"),
    ("qflistudio-java", "java", "com.azurekiln.qfli.java.toolchain", "com.azurekiln.qfli.java"),
    ("qflistudio-json", "json", "com.azurekiln.qfli.json.toolchain", "com.azurekiln.qfli.json"),
    ("qflistudio-lua", "lua", "com.azurekiln.qfli.script.toolchain", "com.azurekiln.qfli.script"),
    ("qflistudio-note", "note", "com.azurekiln.qfli.note.toolchain", "com.azurekiln.qfli.note"),
    ("qflistudio-python", "python", "com.azurekiln.qfli.pyflow.toolchain", "com.azurekiln.qfli.pyflow"),
    ("qflistudio-rust", "rust", "com.azurekiln.qfli.rust.toolchain", "com.azurekiln.qfli.rust"),
    ("qflistudio-sql", "sql", "com.azurekiln.qfli.sql.toolchain", "com.azurekiln.qfli.sql"),
    ("qflistudio-web", "web", "com.azurekiln.qfli.web.toolchain", "com.azurekiln.qfli.web"),
]
FIELDS = ("id", "primaryLanguage", "androidExtensionId", "ohosBundleName")


def input_bytes() -> bytes:
    return json.dumps({"schema": 1, "products": [dict(zip(FIELDS, row)) for row in EXPECTED]},
                      separators=(",", ":")).encode("utf-8")


class GenerateCatalogTests(unittest.TestCase):
    def setUp(self) -> None:
        hosted = mock.patch.dict(os.environ, {
            "GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted"
        })
        hosted.start()
        self.addCleanup(hosted.stop)

    def test_actual_input_and_checked_in_outputs_match_the_frozen_contract(self) -> None:
        root = SCRIPT_ROOT.parents[1]
        data = (root / generate_catalog.INPUT_PATH).read_bytes()
        rows = generate_catalog.load_catalog(data)
        self.assertEqual([tuple(row[field] for field in FIELDS) for row in rows], EXPECTED)
        for relative, expected in generate_catalog.render_outputs(data).items():
            with self.subTest(path=relative):
                self.assertEqual((root / relative).read_bytes(), expected)

    def test_generated_outputs_are_deterministic_and_match_frozen_identity_order(self) -> None:
        data = input_bytes()
        first = generate_catalog.render_outputs(data)
        second = generate_catalog.render_outputs(data)
        self.assertEqual(first, second)
        self.assertEqual(set(first), {generate_catalog.DART_PATH, generate_catalog.JSON_PATH})
        dart = first[generate_catalog.DART_PATH].decode("utf-8")
        self.assertIn("const List<Map<String, String>> toolchainProductRows = <Map<String, String>>[", dart)
        self.assertNotIn("'support'", dart.lower())
        self.assertNotIn("'ability'", dart.lower())
        rows = json.loads(first[generate_catalog.JSON_PATH].decode("utf-8"))["products"]
        self.assertEqual([tuple(row[field] for field in FIELDS) for row in rows], EXPECTED)
        self.assertTrue(first[generate_catalog.DART_PATH].endswith(b"\n"))
        self.assertTrue(first[generate_catalog.JSON_PATH].endswith(b"\n"))
        self.assertNotIn(b"timestamp", first[generate_catalog.JSON_PATH].lower())

    def test_duplicate_json_keys_and_float_schema_are_rejected(self) -> None:
        with self.assertRaisesRegex(generate_catalog.CatalogError, "Duplicate JSON key"):
            generate_catalog.load_catalog(b'{"schema":1,"schema":1,"products":[]}')
        with self.assertRaisesRegex(generate_catalog.CatalogError, "integer JSON numbers"):
            generate_catalog.load_catalog(b'{"schema":1.0,"products":[]}')

    def test_unknown_root_and_row_fields_are_rejected(self) -> None:
        document = json.loads(input_bytes())
        document["support"] = False
        with self.assertRaisesRegex(generate_catalog.CatalogError, "exactly schema and products"):
            generate_catalog.load_catalog(json.dumps(document).encode())
        document = json.loads(input_bytes())
        document["products"][0]["ability"] = "unknown"
        with self.assertRaisesRegex(generate_catalog.CatalogError, "exactly"):
            generate_catalog.load_catalog(json.dumps(document).encode())

    def test_frozen_order_and_identity_duplicates_are_rejected(self) -> None:
        products = [dict(zip(FIELDS, row)) for row in EXPECTED]
        products[0], products[1] = products[1], products[0]
        with self.assertRaisesRegex(generate_catalog.CatalogError, "frozen cpp identity/order"):
            generate_catalog.load_catalog(json.dumps({"schema": 1, "products": products}).encode())
        for field in ("id", "androidExtensionId", "ohosBundleName"):
            products = [dict(zip(FIELDS, row)) for row in EXPECTED]
            products[1][field] = products[0][field]
            with self.subTest(field=field), self.assertRaisesRegex(generate_catalog.CatalogError, f"Duplicate {field}"):
                generate_catalog.load_catalog(json.dumps({"schema": 1, "products": products}).encode())

    def test_check_reports_missing_modified_and_never_repairs(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / generate_catalog.INPUT_PATH).parent.mkdir(parents=True)
            (root / generate_catalog.INPUT_PATH).write_bytes(input_bytes())
            self.assertEqual(set(generate_catalog.generate(root, check=True)), {
                f"missing: {generate_catalog.DART_PATH}", f"missing: {generate_catalog.JSON_PATH}"
            })
            self.assertFalse((root / generate_catalog.DART_PATH).exists())
            self.assertEqual(generate_catalog.generate(root, check=False), [])
            first = {path: (root / path).read_bytes() for path in (generate_catalog.DART_PATH, generate_catalog.JSON_PATH)}
            self.assertEqual(generate_catalog.generate(root, check=False), [])
            second = {path: (root / path).read_bytes() for path in first}
            self.assertEqual(second, first)
            self.assertEqual(generate_catalog.generate(root, check=True), [])
            dart_path = root / generate_catalog.DART_PATH
            dart_path.write_bytes(dart_path.read_bytes() + b"// tamper\n")
            before = dart_path.read_bytes()
            self.assertEqual(generate_catalog.generate(root, check=True), [f"modified: {generate_catalog.DART_PATH}"])
            self.assertEqual(dart_path.read_bytes(), before)
            dart_path.unlink()
            generated_json = root / generate_catalog.JSON_PATH
            generated_json.unlink()
            self.assertCountEqual(generate_catalog.generate(root, check=True), [
                f"missing: {generate_catalog.DART_PATH}", f"missing: {generate_catalog.JSON_PATH}"
            ])

    def test_write_and_cli_check_refuse_nonhosted_execution_before_changes(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with mock.patch.dict(os.environ, {}, clear=True):
                with self.assertRaisesRegex(generate_catalog.CatalogError, "GitHub-hosted"):
                    generate_catalog.generate(root, check=False)
                with contextlib.redirect_stderr(io.StringIO()), mock.patch.object(
                    generate_catalog, "generate"
                ) as generate:
                    self.assertEqual(generate_catalog.main([
                        "--check", "--core-root", str(root)
                    ]), 1)
                    generate.assert_not_called()
            self.assertEqual(list(root.iterdir()), [])

    def test_output_directory_fails_before_any_other_output_is_written(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / generate_catalog.INPUT_PATH
            source.parent.mkdir(parents=True)
            source.write_bytes(input_bytes())
            (root / generate_catalog.JSON_PATH).mkdir()
            with self.assertRaisesRegex(generate_catalog.CatalogError, "regular file"):
                generate_catalog.generate(root, check=False)
            self.assertFalse((root / generate_catalog.DART_PATH).exists())

    def test_symlinked_output_parent_is_rejected_without_writing_outside(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / "core"
            source = root / generate_catalog.INPUT_PATH
            source.parent.mkdir(parents=True)
            source.write_bytes(input_bytes())
            outside = Path(temporary) / "outside"
            outside.mkdir()
            (root / "lib").symlink_to(outside, target_is_directory=True)
            with self.assertRaisesRegex(generate_catalog.CatalogError, "symlink"):
                generate_catalog.generate(root, check=False)
            self.assertEqual(list(outside.iterdir()), [])
            self.assertFalse((root / generate_catalog.JSON_PATH).exists())

    def test_closed_schema_rejects_boolean_exponent_and_nested_decoded_duplicates(self) -> None:
        for data in (
            b'{"schema":true,"products":[]}',
            b'{"schema":1e0,"products":[]}',
            b'{"schema":1,"products":[{"id":"x","\\u0069d":"y"}]}',
        ):
            with self.subTest(data=data), self.assertRaises(generate_catalog.CatalogError):
                generate_catalog.load_catalog(data)


if __name__ == "__main__":
    unittest.main()
