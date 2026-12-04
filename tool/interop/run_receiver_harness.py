#!/usr/bin/env python3
"""Compile and run the production shared receiver on a hosted Node runner.

The runner stages every production receiver file outside the checkout, mapping
.ets source suffixes to .ts while preserving file bytes and relative imports.
It intentionally does not validate the OHOS SDK/Ability integration.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

SOURCE_PATH = Path("interop/ohos/receiver/v1")
TEST_PATH = Path("tool/interop/tests/receiver")
CONFIG_PATH = Path("tool/interop/receiver-harness.tsconfig.json")
EXPECTED_NODE = "v22.14.0"
EXPECTED_TYPESCRIPT = "Version 5.7.3"
EXPECTED_NODE_TYPES = "22.13.10"


class HarnessError(ValueError):
    """Invalid hosted harness inputs or failed tool execution."""


def _run(command: list[str], *, cwd: Path, expected: str | None = None) -> str:
    result = subprocess.run(command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, encoding="utf-8", errors="replace", check=False)
    if result.returncode:
        raise HarnessError(f"Command failed ({result.returncode}): {' '.join(command)}\n{result.stdout}")
    output = result.stdout.strip()
    if expected is not None and output != expected:
        raise HarnessError(f"Unexpected pinned tool version from {' '.join(command)}: {output!r}; expected {expected!r}")
    return output


def _require_hosted() -> None:
    if (os.environ.get("GITHUB_ACTIONS") != "true" or
            os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted"):
        raise HarnessError("Receiver harness execution requires a GitHub-hosted Actions runner")


def _input_path(repo_root: Path, relative: Path, *, directory: bool) -> Path:
    required = repo_root / relative
    current = repo_root
    for part in relative.parts:
        current /= part
        if current.is_symlink():
            raise HarnessError(f"Missing or unsafe hosted harness input: {current}")
    if not (required.is_dir() if directory else required.is_file()):
        raise HarnessError(f"Missing or unsafe hosted harness input: {required}")
    return required


def run_harness(repo_root: Path, *, node: str, tsc: Path, type_roots: Path) -> None:
    _require_hosted()
    repo_root = repo_root.resolve(strict=True)
    source = _input_path(repo_root, SOURCE_PATH, directory=True)
    tests = _input_path(repo_root, TEST_PATH, directory=True)
    config = _input_path(repo_root, CONFIG_PATH, directory=False)
    source_files = sorted(path for path in source.rglob("*") if path.is_file())
    if not source_files:
        raise HarnessError(f"No production receiver files under {source}")
    if any(path.is_symlink() for path in source.rglob("*")):
        raise HarnessError("Symlinks are not allowed in production receiver source")
    test_files = sorted(tests.rglob("*.test.ts"))
    test_sources = sorted(tests.rglob("*.ts"))
    if not test_files:
        raise HarnessError(f"No hosted receiver tests under {tests}")
    if any(path.is_symlink() for path in tests.rglob("*")):
        raise HarnessError("Symlinks are not allowed in hosted receiver tests")

    if not tsc.is_file() or not type_roots.is_dir():
        raise HarnessError("Pinned hosted TypeScript compiler or type root is missing")
    tsc = tsc.resolve(strict=True)
    type_roots = type_roots.resolve(strict=True)
    package_path = type_roots / "node/package.json"
    if not package_path.is_file():
        raise HarnessError(f"Pinned @types/node package metadata is missing: {package_path}")
    node_types = json.loads(package_path.read_text(encoding="utf-8"))
    if not isinstance(node_types, dict) or node_types.get("version") != EXPECTED_NODE_TYPES:
        raise HarnessError(f"Expected @types/node {EXPECTED_NODE_TYPES}")
    _run([node, "--version"], cwd=repo_root, expected=EXPECTED_NODE)
    _run([node, str(tsc), "--version"], cwd=repo_root, expected=EXPECTED_TYPESCRIPT)

    with tempfile.TemporaryDirectory(prefix="qfli-receiver-harness-") as temporary:
        stage = Path(temporary)
        for path in source_files:
            relative = path.relative_to(source)
            staged_relative = relative.with_suffix(".ts") if path.suffix == ".ets" else relative
            target = stage / SOURCE_PATH / staged_relative
            if target.exists():
                raise HarnessError(f"Staged source suffix collision: {relative}")
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(path.read_bytes())
        for path in test_sources:
            target = stage / TEST_PATH / path.relative_to(tests)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(path.read_bytes())
        staged_config = stage / CONFIG_PATH
        staged_config.parent.mkdir(parents=True, exist_ok=True)
        staged_config.write_bytes(config.read_bytes())

        build = stage / "build"
        _run([node, str(tsc), "--project", str(staged_config), "--outDir", str(build),
              "--typeRoots", str(type_roots)], cwd=repo_root)
        compiled_tests = sorted((build / TEST_PATH).rglob("*.test.js"))
        expected_tests = {
            (path.relative_to(tests)).with_suffix(".js") for path in test_files
        }
        actual_tests = {path.relative_to(build / TEST_PATH) for path in compiled_tests}
        if actual_tests != expected_tests:
            raise HarnessError("TypeScript emitted test paths do not match all receiver test sources")
        output = _run([node, "--test", "--test-reporter=tap", *map(str, compiled_tests)],
                      cwd=repo_root)
        summary = {
            name: int(count) for name, count in
            re.findall(r"^# (tests|pass|fail|cancelled) ([0-9]+)$", output, re.MULTILINE)
        }
        if (summary.get("tests", 0) < 1 or summary.get("pass", 0) < 1 or
                summary.get("fail") != 0 or summary.get("cancelled") != 0):
            raise HarnessError(f"Receiver harness requires passing behavioral tests:\n{output}")
        print(output)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", type=Path, required=True)
    parser.add_argument("--node", default="node")
    parser.add_argument("--tsc", type=Path, required=True)
    parser.add_argument("--type-roots", type=Path, required=True)
    arguments = parser.parse_args(argv)
    try:
        _require_hosted()
        run_harness(arguments.repo_root, node=arguments.node, tsc=arguments.tsc,
                    type_roots=arguments.type_roots)
    except (OSError, UnicodeError, ValueError) as error:
        print(f"hosted receiver harness failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
