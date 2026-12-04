#!/usr/bin/env python3
"""Copy a pinned Core receiver tree, or check it without changing any bytes.

Only Git objects below SOURCE_PATH belong to the shared set. The consumer
location is always interop/shared/core. Stale consumer files are reported and
never deleted, including by --sync. No SDK or third-party Python package is used.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys

SOURCE_PATH = "interop/ohos/receiver/v1"
DESTINATION_PATH = "interop/shared/core"
MANIFEST_NAME = "CORE-SOURCE-MANIFEST.json"
DIGEST_NAME = "CORE-SOURCE.sha256"
METADATA_NAMES = frozenset((MANIFEST_NAME, DIGEST_NAME))
DEFAULT_CORE_ROOT = Path(__file__).resolve().parents[2]


class SyncError(ValueError):
    """Unsafe source/destination or receiver source drift."""


def _git(core_root: Path, *arguments: str) -> bytes:
    result = subprocess.run(
        ["git", "-C", str(core_root), *arguments],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode:
        raise SyncError(result.stderr.decode("utf-8", errors="replace").strip())
    return result.stdout


def _relative_path(value: str) -> str:
    path = PurePosixPath(value)
    if (
        not value
        or path.is_absolute()
        or "\\" in value
        or ":" in value
        or any(part in ("", ".", "..") for part in value.split("/"))
        or any(ord(character) < 32 for character in value)
        or path.as_posix() != value
    ):
        raise SyncError(f"Unsafe shared source path: {value!r}")
    if value in METADATA_NAMES:
        raise SyncError(f"Source cannot include provenance metadata: {value}")
    return value


def source_snapshot(core_root: Path, core_ref: str | None = None) -> tuple[str, dict[str, bytes]]:
    """Read immutable Git blobs, never an uncommitted/generated staging copy."""
    if core_ref is not None and re.fullmatch(r"[0-9a-f]{40}", core_ref) is None:
        raise SyncError("--core-ref must be a full lowercase 40-character commit SHA")
    revision = _git(core_root, "rev-parse", "--verify", f"{core_ref or 'HEAD'}^{{commit}}")
    revision_text = revision.decode("ascii").strip()
    if re.fullmatch(r"[0-9a-f]{40}", revision_text) is None:
        raise SyncError("Cannot resolve an immutable Core commit")
    tree = _git(core_root, "ls-tree", "-r", "-z", revision_text, "--", f"{SOURCE_PATH}/")
    files: dict[str, bytes] = {}
    for entry in tree.split(b"\0"):
        if not entry:
            continue
        header, raw_path = entry.split(b"\t", 1)
        mode, kind, object_id = header.decode("ascii").split(" ")
        path = raw_path.decode("utf-8", errors="strict")
        if not path.startswith(f"{SOURCE_PATH}/") or kind != "blob" or mode not in ("100644", "100755"):
            raise SyncError(f"Only regular shared source files are accepted: {path}")
        relative = _relative_path(path[len(SOURCE_PATH) + 1 :])
        files[relative] = _git(core_root, "cat-file", "blob", object_id)
    if not files:
        raise SyncError(f"No receiver source at {revision_text}:{SOURCE_PATH}")
    return revision_text, dict(sorted(files.items()))


def expected_files(revision: str, source: dict[str, bytes]) -> dict[str, bytes]:
    """Manifest hashes source files only; digest hashes exact manifest bytes."""
    if re.fullmatch(r"[0-9a-f]{40}", revision) is None or not source:
        raise SyncError("A full Core revision and nonempty source set are required")
    records = []
    for path, content in sorted(source.items()):
        _relative_path(path)
        records.append({"path": path, "length": len(content), "sha256": hashlib.sha256(content).hexdigest()})
    manifest = json.dumps(
        {"schema": 1, "sourceRevision": revision, "sourcePath": SOURCE_PATH, "files": records},
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
    ).encode("utf-8")
    expected = dict(source)
    expected[MANIFEST_NAME] = manifest
    expected[DIGEST_NAME] = (hashlib.sha256(manifest).hexdigest() + "\n").encode("ascii")
    return expected


def _inventory(destination: Path) -> dict[str, bytes]:
    # Check parents before following any path. Never read/write through a link.
    for path in (*reversed(destination.parents), destination):
        if path.is_symlink():
            raise SyncError(f"Symlink in consumer destination: {path}")
        if path.exists() and not path.is_dir():
            raise SyncError(f"Consumer destination parent is not a directory: {path}")
    if not destination.exists():
        return {}
    files: dict[str, bytes] = {}
    for path in sorted(destination.rglob("*")):
        if path.is_symlink():
            raise SyncError(f"Symlink in consumer destination: {path}")
        if path.is_file():
            files[path.relative_to(destination).as_posix()] = path.read_bytes()
        elif not path.is_dir():
            raise SyncError(f"Nonregular consumer entry: {path}")
    return files


def synchronize(core_root: Path, consumer_root: Path, *, check: bool, core_ref: str | None = None) -> list[str]:
    revision, source = source_snapshot(core_root, core_ref)
    expected = expected_files(revision, source)
    destination = consumer_root.absolute() / DESTINATION_PATH
    actual = _inventory(destination)
    missing = sorted(expected.keys() - actual.keys())
    changed = sorted(path for path in expected.keys() & actual.keys() if expected[path] != actual[path])
    unexpected = sorted(actual.keys() - expected.keys())
    drift = [*(f"missing: {path}" for path in missing), *(f"modified: {path}" for path in changed),
             *(f"unexpected: {path}" for path in unexpected)]
    if check:
        return drift
    if unexpected:
        raise SyncError("Stale files require an owner preservation decision; --sync never deletes:\n" +
                        "\n".join(f"unexpected: {path}" for path in unexpected))
    # A directory occupying a file path must fail before any other copy.
    for path in expected:
        target = destination / path
        if target.exists() and not target.is_file():
            raise SyncError(f"Consumer source file path is not a regular file: {path}")
    # All input and destination checks finish before the first write.
    for path, content in sorted(expected.items()):
        if actual.get(path) == content:
            continue
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
    return []


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--sync", action="store_true")
    mode.add_argument("--check", action="store_true")
    parser.add_argument("--core-root", type=Path, default=DEFAULT_CORE_ROOT)
    parser.add_argument("--core-ref", help="Full commit SHA; defaults to the Core checkout's HEAD")
    parser.add_argument("--consumer-root", type=Path, required=True)
    arguments = parser.parse_args(argv)
    try:
        drift = synchronize(arguments.core_root, arguments.consumer_root,
                            check=arguments.check, core_ref=arguments.core_ref)
        if drift:
            print("\n".join(drift), file=sys.stderr)
            return 1
    except (OSError, UnicodeError, SyncError) as error:
        print(f"receiver sync failed: {error}", file=sys.stderr)
        return 1
    print("receiver source matches" if arguments.check else "receiver source synchronized")
    return 0


if __name__ == "__main__":
    sys.exit(main())
