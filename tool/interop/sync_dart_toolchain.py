#!/usr/bin/env python3
"""Export or verify a normal Dart package from an immutable Core commit."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys


PACKAGE = "qfli_toolchain"
GENERATOR = "tool/interop/sync_dart_toolchain.py"
MANIFEST = "CORE-DART-SOURCE-MANIFEST.json"
DIGEST = "CORE-DART-SOURCE.sha256"
PUBLIC_LIBRARIES = (
    "interop_capabilities.dart",
    "interop_jsonl.dart",
    "toolchain_catalog.dart",
    "toolchain_protocol.dart",
)
SOURCE_PATHS = tuple("lib/interop/" + name for name in (
    *PUBLIC_LIBRARIES,
    "src/capability_canonical_json.dart",
    "src/strict_json.dart",
    "src/toolchain_products.g.dart",
))
TEMPLATES = {
    "pubspec.yaml": b"""name: qfli_toolchain
publish_to: none
environment:
  sdk: ^3.11.5
dependencies:
  crypto: ^3.0.6
""",
    "lib/qfli_toolchain.dart": (
        "".join(f"export 'interop/{name}';\n" for name in PUBLIC_LIBRARIES)
        + "export 'interop/src/strict_json.dart' show StrictJsonNull;\n"
    ).encode("ascii"),
}


class SyncError(ValueError):
    """The source revision or package destination violates the export contract."""


def git(core: Path, *arguments: str) -> bytes:
    result = subprocess.run(
        ["git", "--no-replace-objects", "-C", str(core), *arguments], capture_output=True,
    )
    if result.returncode:
        raise SyncError(result.stderr.decode("utf-8", errors="replace").strip())
    return result.stdout


def sha256(content: bytes) -> str:
    return hashlib.sha256(content).hexdigest()


def digest_file(content: bytes) -> bytes:
    return (sha256(content) + "\n").encode("ascii")


def expected_package(core: Path, revision: str) -> dict[str, bytes]:
    if not re.fullmatch(r"[0-9a-f]{40}", revision) or git(core, "cat-file", "-t", revision) != b"commit\n":
        raise SyncError("--core-ref must identify a commit by its full lowercase 40-character SHA")
    paths = {GENERATOR, *SOURCE_PATHS}
    tree = git(core, "ls-tree", "--full-tree", "-z", revision, "--", *sorted(paths))
    blobs = {}
    for line in tree.split(b"\0"):
        if line:
            header, name = line.decode("utf-8").split("\t", 1)
            mode, kind, oid = header.split()
            if kind != "blob" or mode not in {"100644", "100755"} or name not in paths:
                raise SyncError(f"Expected a regular Git blob at {name}")
            blobs[name] = oid
    if paths != blobs.keys():
        raise SyncError(f"Missing at {revision}: {', '.join(sorted(paths - blobs.keys()))}")
    script = git(core, "cat-file", "blob", blobs[GENERATOR])
    if Path(__file__).read_bytes() != script:
        raise SyncError(f"Executing exporter differs from {revision}:{GENERATOR}")

    files = dict(TEMPLATES)
    for path in SOURCE_PATHS:
        files[path] = git(core, "cat-file", "blob", blobs[path])
    records = []
    for path, content in sorted(files.items()):
        record = {"path": path, "length": len(content), "sha256": sha256(content)}
        if path in blobs:
            record.update(sourcePath=path, blob=blobs[path])
        records.append(record)
    manifest = {
        "schema": 1, "package": PACKAGE, "sourceRevision": revision,
        "generator": {"path": GENERATOR, "blob": blobs[GENERATOR], "sha256": sha256(script)},
        "files": records,
    }
    files[MANIFEST] = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8")
    files[DIGEST] = digest_file(files[MANIFEST])
    return files


def checked_stat(path: Path) -> os.stat_result:
    info = path.lstat()
    if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
        raise SyncError(f"Linked package path: {path}")
    return info


def check_directory_chain(root: Path) -> None:
    for path in (*reversed(root.parents), root):
        try:
            info = checked_stat(path)
        except FileNotFoundError:
            continue
        if not stat.S_ISDIR(info.st_mode):
            raise SyncError(f"Package destination needs a directory at {path}")


def destination(core: Path, package_root: Path) -> Path:
    root = package_root.absolute()
    if ".." in root.parts or ".git" in (part.lower() for part in root.parts):
        raise SyncError(f"Unsafe package destination: {root}")
    checkout = Path(git(core, "rev-parse", "--show-toplevel").decode().strip()).resolve()
    if checkout != core.resolve():
        raise SyncError("--core-root must name the Core checkout root")
    if root.is_relative_to(checkout) or checkout.is_relative_to(root) or root == root.parent:
        raise SyncError(f"Package destination must be outside the Core checkout: {root}")
    # Linked worktrees may point at Git metadata outside their checkout.
    for option in ("--git-dir", "--git-common-dir"):
        metadata = Path(git(core, "rev-parse", "--path-format=absolute", option).decode().strip()).resolve()
        if root.is_relative_to(metadata) or metadata.is_relative_to(root):
            raise SyncError(f"Package destination overlaps Git metadata: {root}")
    return root


def inventory(root: Path, expected: dict[str, bytes]) -> tuple[dict[str, bytes], list[str], bool]:
    """Read only known regular files. Unexpected directories are never traversed."""
    check_directory_chain(root)
    files: dict[str, bytes] = {}
    unexpected: list[str] = []
    directories = {parent.as_posix() for name in expected for parent in Path(name).parents}
    occupied = False
    pending = [root] if root.exists() else []
    while pending:
        for entry in sorted(pending.pop().iterdir()):
            occupied = True
            name = entry.relative_to(root).as_posix()
            info = checked_stat(entry)
            if stat.S_ISDIR(info.st_mode) and name in directories:
                pending.append(entry)
            elif stat.S_ISREG(info.st_mode) and name in expected:
                if info.st_nlink != 1:
                    raise SyncError(f"Hard-linked package file: {entry}")
                files[name] = entry.read_bytes()
            else:
                unexpected.append(name)
    return files, sorted(unexpected), occupied


def owns_package(actual: dict[str, bytes], expected: dict[str, bytes]) -> bool:
    """Recognize our generated package before replacing any existing content."""
    manifest = actual.get(MANIFEST)
    if manifest == expected[MANIFEST]:
        # A partial write of this revision can be resumed, including its digest.
        return True
    if manifest is None or actual.get(DIGEST) != digest_file(manifest):
        return False
    try:
        previous = json.loads(manifest)
        generator = previous["generator"]
        records = previous["files"]
        return (
            previous["schema"] == 1 and previous["package"] == PACKAGE
            and re.fullmatch(r"[0-9a-f]{40}", previous["sourceRevision"]) is not None
            and generator["path"] == GENERATOR
            and re.fullmatch(r"[0-9a-f]{40}", generator["blob"]) is not None
            and re.fullmatch(r"[0-9a-f]{64}", generator["sha256"]) is not None
            and [record["path"] for record in records] == sorted((*SOURCE_PATHS, *TEMPLATES))
            and all(
                type(record["length"]) is int and record["length"] >= 0
                and re.fullmatch(r"[0-9a-f]{64}", record["sha256"]) is not None
                and (record["path"] in TEMPLATES or (
                    record["sourcePath"] == record["path"]
                    and re.fullmatch(r"[0-9a-f]{40}", record["blob"]) is not None
                ))
                for record in records
            )
        )
    except (ValueError, KeyError, TypeError):
        return False


def synchronize(core: Path, package_root: Path, revision: str, *, check: bool) -> list[str]:
    expected = expected_package(core, revision)
    root = destination(core, package_root)
    actual, unexpected, occupied = inventory(root, expected)
    drift = [f"unexpected: {name}" for name in unexpected]
    for name, content in sorted(expected.items()):
        if name not in actual:
            drift.append(f"missing: {name}")
        elif actual[name] != content:
            drift.append(f"modified: {name}")
    if check or not drift:
        return drift
    if unexpected:
        raise SyncError("Refusing unexpected entries: " + ", ".join(unexpected))
    if occupied and not owns_package(actual, expected):
        raise SyncError(f"Existing package lacks valid {PACKAGE} provenance: {root}")

    # Coordinate concurrent exporters without adding files to the package.
    # Only the process which created this sibling staging directory can clear it.
    root.parent.mkdir(parents=True, exist_ok=True)
    staging = root.with_name("." + root.name + ".qfli-toolchain-sync")
    try:
        staging.mkdir()
    except FileExistsError as error:
        raise SyncError(f"Package staging directory is already occupied: {staging}") from error
    scratch = staging / "next"
    scratch_owner = None
    try:
        if inventory(root, expected) != (actual, unexpected, occupied):
            raise SyncError(f"Package changed during synchronization: {root}")
        # Write the ownership receipt first. A later failure leaves an identifiable
        # package and the same revision can repair it. Replace each file atomically.
        for name in (MANIFEST, *sorted((*SOURCE_PATHS, *TEMPLATES)), DIGEST):
            if actual.get(name) == expected[name]:
                continue
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            with scratch.open("xb") as output:
                scratch_owner = os.fstat(output.fileno())
                output.write(expected[name])
            scratch.replace(path)
            scratch_owner = None
    finally:
        if scratch_owner is not None:
            try:
                if os.path.samestat(scratch_owner, scratch.lstat()):
                    scratch.unlink()
            except FileNotFoundError:
                pass
        staging.rmdir()
    return []


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--sync", action="store_true")
    mode.add_argument("--check", action="store_true")
    parser.add_argument("--core-root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--core-ref", required=True)
    parser.add_argument("--package-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        drift = synchronize(args.core_root, args.package_root, args.core_ref, check=args.check)
        if drift:
            print("\n".join(drift), file=sys.stderr)
            return 1
    except (OSError, ValueError) as error:
        print(f"Dart package export failed: {error}", file=sys.stderr)
        return 1
    print(f"{PACKAGE} {'matches' if args.check else 'synchronized from'} {args.core_ref}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
