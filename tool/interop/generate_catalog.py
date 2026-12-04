#!/usr/bin/env python3
"""Generate identity-only Dart and query exports from the frozen catalog.

Run generation/checks on GitHub-hosted runners. --check only reads source and
outputs: missing/modified generated files fail and are never repaired.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import sys

DEFAULT_CORE_ROOT = Path(__file__).resolve().parents[2]
INPUT_PATH = "interop/catalog/toolchain-products.json"
DART_PATH = "lib/interop/src/toolchain_products.g.dart"
JSON_PATH = "interop/catalog/toolchain-products.generated.json"
FIELDS = ("id", "primaryLanguage", "androidExtensionId", "ohosBundleName")
# The freeze fixes the identity set/order. Product data still has just one input;
# these constraints prevent an accidental new identity becoming a contract fact.
FROZEN_LANGUAGES = ("cpp", "dart", "go", "java", "json", "lua", "note", "python", "rust", "sql", "web")


class CatalogError(ValueError):
    """Invalid identity source or generated-file drift."""


def _object(pairs: list[tuple[str, object]]) -> dict[str, object]:
    result: dict[str, object] = {}
    for key, value in pairs:
        if key in result:
            raise CatalogError(f"Duplicate JSON key: {key}")
        result[key] = value
    return result


def _invalid_number(value: str) -> object:
    raise CatalogError(f"Only integer JSON numbers are accepted: {value}")


def load_catalog(data: bytes) -> list[dict[str, str]]:
    document = json.loads(data.decode("utf-8", errors="strict"), object_pairs_hook=_object,
                          parse_float=_invalid_number, parse_constant=_invalid_number)
    if not isinstance(document, dict) or set(document) != {"schema", "products"}:
        raise CatalogError("Catalog root must contain exactly schema and products")
    if type(document["schema"]) is not int or document["schema"] != 1:
        raise CatalogError("Catalog schema must be integer 1")
    products = document["products"]
    if not isinstance(products, list) or len(products) != len(FROZEN_LANGUAGES):
        raise CatalogError("Catalog must contain exactly the eleven frozen products")
    seen: dict[str, set[str]] = {field: set() for field in FIELDS}
    rows: list[dict[str, str]] = []
    for index, row in enumerate(products):
        if not isinstance(row, dict) or set(row) != set(FIELDS):
            raise CatalogError(f"Product {index} must contain exactly {', '.join(FIELDS)}")
        for field in FIELDS:
            value = row[field]
            if not isinstance(value, str) or re.fullmatch(r"[a-z][a-z0-9.-]*", value) is None:
                raise CatalogError(f"Product {index} has an invalid {field}")
            if value in seen[field]:
                raise CatalogError(f"Duplicate {field}: {value}")
            seen[field].add(value)
        language = FROZEN_LANGUAGES[index]
        # Lua/Python suffixes deliberately differ from primary-language strings.
        suffix = {"lua": "script", "python": "pyflow"}.get(language, language)
        expected = {"id": f"qflistudio-{language}", "primaryLanguage": language,
                    "androidExtensionId": f"com.azurekiln.qfli.{suffix}.toolchain",
                    "ohosBundleName": f"com.azurekiln.qfli.{suffix}"}
        if row != expected:
            raise CatalogError(f"Product {index} differs from frozen {language} identity/order")
        rows.append({field: row[field] for field in FIELDS})
    return rows


def render_outputs(data: bytes) -> dict[str, bytes]:
    rows = load_catalog(data)
    lines = [
        "// GENERATED CODE - DO NOT MODIFY BY HAND.",
        "// Source: interop/catalog/toolchain-products.json",
        "// Generator: tool/interop/generate_catalog.py",
        "// Product identity does not imply installed or runnable support.",
        "",
        "const List<Map<String, String>> toolchainProductRows = <Map<String, String>>[",
    ]
    for row in rows:
        lines.append("  <String, String>{")
        for field, value in row.items():
            # Closed ASCII identity tokens cannot contain Dart quotes, slashes,
            # interpolation, controls or Unicode; do not use JSON as Dart code.
            lines.append(f"    '{field}': '{value}',")
        lines.append("  },")
    lines.append("];\n")
    query_export = json.dumps({"schema": 1, "products": rows}, ensure_ascii=False,
                              sort_keys=True, separators=(",", ":")) + "\n"
    return {DART_PATH: "\n".join(lines).encode("utf-8"), JSON_PATH: query_export.encode("utf-8")}


def _require_hosted() -> None:
    if (os.environ.get("GITHUB_ACTIONS") != "true" or
            os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted"):
        raise CatalogError("Catalog generation requires a GitHub-hosted Actions runner")


def _catalog_path(core_root: Path, relative: str) -> Path:
    target = core_root / relative
    current = core_root
    for part in Path(relative).parts:
        current /= part
        if current.is_symlink():
            raise CatalogError(f"Catalog path cannot contain a symlink: {relative}")
        if current.exists() and current != target and not current.is_dir():
            raise CatalogError(f"Catalog parent is not a directory: {relative}")
    if target.exists() and not target.is_file():
        raise CatalogError(f"Catalog path must be a regular file: {relative}")
    return target


def generate(core_root: Path, *, check: bool) -> list[str]:
    if not check:
        _require_hosted()
    core_root = core_root.resolve(strict=True)
    if not core_root.is_dir():
        raise CatalogError(f"Core root must be a directory: {core_root}")
    outputs = render_outputs(_catalog_path(core_root, INPUT_PATH).read_bytes())
    targets = {path: _catalog_path(core_root, path) for path in outputs}
    drift: list[str] = []
    for path, expected in outputs.items():
        target = targets[path]
        if not target.exists():
            drift.append(f"missing: {path}")
        elif target.read_bytes() != expected:
            drift.append(f"modified: {path}")
    if check:
        return drift
    for path, expected in outputs.items():
        target = targets[path]
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists() or target.read_bytes() != expected:
            target.write_bytes(expected)
    return []


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--core-root", type=Path, default=DEFAULT_CORE_ROOT)
    arguments = parser.parse_args(argv)
    try:
        _require_hosted()
        drift = generate(arguments.core_root, check=arguments.check)
        if drift:
            print("\n".join(drift), file=sys.stderr)
            return 1
    except (OSError, UnicodeError, ValueError) as error:
        print(f"catalog generation failed: {error}", file=sys.stderr)
        return 1
    print("catalog matches" if arguments.check else "catalog generated")
    return 0


if __name__ == "__main__":
    sys.exit(main())
