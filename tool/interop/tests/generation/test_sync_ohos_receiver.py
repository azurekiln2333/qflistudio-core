"""Hosted-only receiver byte/provenance/drift tests using temporary Git roots."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(SCRIPT_ROOT))
import sync_ohos_receiver as sync  # noqa: E402


class ReceiverSyncTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="receiver-sync-test-")
        self.addCleanup(self.temporary.cleanup)
        root = Path(self.temporary.name)
        self.core = root / "relocated core with spaces"
        self.consumer = root / "consumer"
        self.core.mkdir()
        self.consumer.mkdir()
        self.source = {
            "index.ets": b"export { receiver } from './nested/receiver';\r\n",
            "nested/receiver.ets": "export const receiver = '中😀';\n".encode("utf-8"),
            "fixtures/raw.bin": b"\x00\xff\r\n\x80\x00",
        }
        self.git("init", "--quiet")
        self.git("config", "user.name", "Hosted Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "core.autocrlf", "false")
        for relative, data in self.source.items():
            path = self.core / sync.SOURCE_PATH / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        self.git("add", "--", sync.SOURCE_PATH)
        self.git("-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "fixture")
        self.revision = self.git("rev-parse", "HEAD").decode("ascii").strip()
        self.destination = self.consumer / sync.DESTINATION_PATH

    def git(self, *arguments: str) -> bytes:
        result = subprocess.run(["git", "-C", str(self.core), *arguments],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
        if result.returncode:
            self.fail(result.stderr.decode("utf-8", errors="replace"))
        return result.stdout

    def inventory(self) -> dict[str, bytes]:
        if not self.destination.exists():
            return {}
        return {path.relative_to(self.destination).as_posix(): path.read_bytes()
                for path in self.destination.rglob("*") if path.is_file()}

    def synchronize(self, *, check: bool) -> list[str]:
        return sync.synchronize(self.core, self.consumer, check=check, core_ref=self.revision)

    def test_sync_is_byte_preserving_and_second_sync_is_identical(self) -> None:
        self.assertEqual(self.synchronize(check=False), [])
        first = self.inventory()
        for path, data in self.source.items():
            self.assertEqual(first[path], data, path)
        self.assertEqual(self.synchronize(check=False), [])
        self.assertEqual(self.inventory(), first)
        self.assertEqual(self.synchronize(check=True), [])

    def test_manifest_is_sorted_canonical_and_digest_recomputes_without_self_inclusion(self) -> None:
        self.synchronize(check=False)
        files = self.inventory()
        manifest_bytes = files[sync.MANIFEST_NAME]
        manifest = json.loads(manifest_bytes.decode("utf-8"))
        self.assertEqual(set(manifest), {"schema", "sourceRevision", "sourcePath", "files"})
        self.assertEqual(manifest["sourceRevision"], self.revision)
        self.assertEqual(manifest["sourcePath"], sync.SOURCE_PATH)
        self.assertEqual(manifest["schema"], 1)
        records = manifest["files"]
        self.assertEqual([record["path"] for record in records], sorted(self.source))
        for record in records:
            self.assertEqual(set(record), {"path", "length", "sha256"})
            original = self.source[record["path"]]
            self.assertEqual(record["length"], len(original))
            self.assertEqual(record["sha256"], hashlib.sha256(original).hexdigest())
            self.assertNotIn(record["path"], sync.METADATA_NAMES)
        self.assertEqual(manifest_bytes, json.dumps(manifest, ensure_ascii=False, sort_keys=True,
                                                  separators=(",", ":")).encode("utf-8"))
        self.assertNotIn(b"timestamp", manifest_bytes.lower())
        self.assertFalse(manifest_bytes.endswith(b"\n"))
        self.assertEqual(files[sync.DIGEST_NAME], (hashlib.sha256(manifest_bytes).hexdigest() + "\n").encode("ascii"))

    def test_check_missing_destination_never_creates_it(self) -> None:
        drift = self.synchronize(check=True)
        self.assertCountEqual(drift, [f"missing: {path}" for path in (*self.source, *sync.METADATA_NAMES)])
        self.assertFalse(self.destination.exists())

    def test_modified_missing_unexpected_and_metadata_drift_never_repairs(self) -> None:
        self.synchronize(check=False)
        (self.destination / "index.ets").write_bytes(b"tampered\n")
        (self.destination / "fixtures/raw.bin").unlink()
        (self.destination / "stale.ets").write_bytes(b"owner data\n")
        (self.destination / sync.MANIFEST_NAME).write_bytes(b"{}")
        (self.destination / sync.DIGEST_NAME).write_bytes(b"0" * 64 + b"\n")
        before = self.inventory()
        self.assertCountEqual(self.synchronize(check=True), [
            "modified: index.ets", "missing: fixtures/raw.bin", "unexpected: stale.ets",
            f"modified: {sync.MANIFEST_NAME}", f"modified: {sync.DIGEST_NAME}",
        ])
        self.assertEqual(self.inventory(), before)
        with self.assertRaisesRegex(sync.SyncError, "never deletes"):
            self.synchronize(check=False)
        self.assertEqual(self.inventory(), before)

    def test_source_is_pinned_git_bytes_not_worktree_or_untracked_bytes(self) -> None:
        (self.core / sync.SOURCE_PATH / "index.ets").write_bytes(b"uncommitted peer edit")
        (self.core / sync.SOURCE_PATH / "untracked.ets").write_bytes(b"untracked peer work")
        self.synchronize(check=False)
        copied = self.inventory()
        self.assertEqual(copied["index.ets"], self.source["index.ets"])
        self.assertNotIn("untracked.ets", copied)
        manifest = json.loads(copied[sync.MANIFEST_NAME])
        self.assertEqual(manifest["sourceRevision"], self.revision)

    def test_full_immutable_revision_and_safe_paths_are_required(self) -> None:
        with self.assertRaisesRegex(sync.SyncError, "full lowercase"):
            sync.source_snapshot(self.core, "main")
        for path in ("../outside.ets", "/absolute.ets", "nested/../escape", "nested\\file", "x:y",
                     sync.MANIFEST_NAME, sync.DIGEST_NAME):
            with self.subTest(path=path), self.assertRaises(sync.SyncError):
                sync.expected_files(self.revision, {path: b"unsafe"})

    def test_symlinks_and_nonregular_destination_paths_are_rejected(self) -> None:
        self.destination.mkdir(parents=True)
        outside = self.consumer / "outside.ets"
        outside.write_bytes(b"must stay intact")
        (self.destination / "index.ets").symlink_to(outside)
        for check in (True, False):
            with self.subTest(check=check), self.assertRaisesRegex(sync.SyncError, "Symlink"):
                self.synchronize(check=check)
        self.assertEqual(outside.read_bytes(), b"must stay intact")


if __name__ == "__main__":
    unittest.main()
