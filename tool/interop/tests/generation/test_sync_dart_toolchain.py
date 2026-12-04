"""Hosted regression coverage for the standalone Dart distribution command."""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


EXPORTER = "tool/interop/sync_dart_toolchain.py"
REPO = Path(__file__).resolve().parents[4]
MANIFEST = "CORE-DART-SOURCE-MANIFEST.json"
DIGEST = "CORE-DART-SOURCE.sha256"
SOURCES = (
    "lib/interop/interop_capabilities.dart",
    "lib/interop/interop_jsonl.dart",
    "lib/interop/toolchain_catalog.dart",
    "lib/interop/toolchain_protocol.dart",
    "lib/interop/src/capability_canonical_json.dart",
    "lib/interop/src/strict_json.dart",
    "lib/interop/src/toolchain_products.g.dart",
)


class DartExportTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="core dart distribution ")
        self.addCleanup(directory.cleanup)
        self.workspace = Path(directory.name)
        self.core = self.workspace / "core checkout"
        self.package = self.workspace / "generated package"
        self.script = self.core / EXPORTER
        self.script.parent.mkdir(parents=True)
        shutil.copyfile(REPO / EXPORTER, self.script)
        self.source = {}
        for index, name in enumerate(SOURCES):
            path = self.core / name
            path.parent.mkdir(parents=True, exist_ok=True)
            self.source[name] = f"// Dart 源码 {index}\r\n".encode()
            path.write_bytes(self.source[name])
        self.git("init", "--quiet")
        self.git("config", "core.autocrlf", "false")
        self.git("config", "user.email", "hosted@example.invalid")
        self.git("config", "user.name", "Hosted Fixture")
        self.revision = self.commit()

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.core), *args]).decode().strip()

    def commit(self):
        self.git("add", "-A")
        self.git("-c", "commit.gpgsign=false", "commit", "-qm", "hosted fixture")
        return self.git("rev-parse", "HEAD")

    def export(self, mode="--sync", *, revision=None, package=None, fails=None):
        result = subprocess.run([
            sys.executable, "-B", str(self.script), mode, "--core-root", str(self.core),
            "--core-ref", self.revision if revision is None else revision,
            "--package-root", str(package or self.package),
        ], capture_output=True, text=True)
        if fails is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn(fails, result.stderr)
        return result.stderr

    @staticmethod
    def files(directory):
        return {p.relative_to(directory).as_posix(): p.read_bytes()
                for p in directory.rglob("*") if p.is_file()}

    def test_deterministic_package_and_independently_recomputed_provenance(self):
        # A dirty working blob and an untracked neighbor cannot enter the package.
        (self.core / SOURCES[0]).write_bytes(b"uncommitted changed producer bytes")
        (self.core / "lib/interop/untracked.dart").write_bytes(b"private")
        self.export()
        files = self.files(self.package)
        self.assertEqual(set(files), {*SOURCES, "lib/qfli_toolchain.dart", "pubspec.yaml", MANIFEST, DIGEST})
        for path, original in self.source.items():
            self.assertEqual(files[path], original, path)
        public_exports = [f"export '{path.removeprefix('lib/')}';" for path in SOURCES[:4]]
        public_exports.append("export 'interop/src/strict_json.dart' show StrictJsonNull;")
        self.assertEqual(files["lib/qfli_toolchain.dart"].decode().splitlines(), public_exports)
        manifest = json.loads(files[MANIFEST])
        self.assertEqual(manifest["schema"], 1)
        self.assertEqual(manifest["package"], "qfli_toolchain")
        self.assertEqual(manifest["sourceRevision"], self.revision)
        self.assertEqual(manifest["generator"], {
            "path": EXPORTER, "blob": self.git("rev-parse", f"{self.revision}:{EXPORTER}"),
            "sha256": hashlib.sha256(self.script.read_bytes()).hexdigest(),
        })
        self.assertEqual(files[MANIFEST], json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode())
        self.assertEqual(files[DIGEST], (hashlib.sha256(files[MANIFEST]).hexdigest() + "\n").encode())
        paths = sorted(files.keys() - {MANIFEST, DIGEST})
        self.assertEqual([record["path"] for record in manifest["files"]], paths)
        for item in manifest["files"]:
            path = item["path"]
            record = {"path": path, "length": len(files[path]), "sha256": hashlib.sha256(files[path]).hexdigest()}
            if path in SOURCES:
                record.update(sourcePath=path, blob=self.git("rev-parse", f"{self.revision}:{path}"))
            self.assertEqual(item, record)
        times = {path: (self.package / path).stat().st_mtime_ns for path in files}
        self.export()
        self.export("--check")
        self.assertEqual(times, {path: (self.package / path).stat().st_mtime_ns for path in files})
        other = self.workspace / "another root"
        self.export(package=other)
        self.assertEqual(self.files(other), files)

    def test_ref_must_be_a_full_commit_containing_this_executing_script(self):
        for revision in ("HEAD", self.revision[:7], self.revision.upper(), self.git("rev-parse", "HEAD^{tree}")):
            self.export(revision=revision, fails="full lowercase")
        self.git("rm", "--cached", EXPORTER)
        self.git("-c", "commit.gpgsign=false", "commit", "-qm", "revision without exporter")
        self.export(revision=self.git("rev-parse", "HEAD"), fails="Missing at")
        with self.script.open("ab") as script:
            script.write(b"\n# uncommitted exporter change\n")
        self.export(fails="Executing exporter differs")
        self.assertFalse(self.package.exists())

    def test_all_source_blobs_are_required_and_must_be_regular(self):
        path = self.core / SOURCES[-1]
        path.unlink()
        self.export(revision=self.commit(), fails="Missing at")
        path.symlink_to("other.dart")
        self.export(revision=self.commit(), fails="regular Git blob")
        self.assertFalse(self.package.exists())

    def test_check_does_not_create_or_repair_and_sync_preserves_unexpected_entries(self):
        self.export("--check", fails="missing: pubspec.yaml")
        self.assertFalse(self.package.exists())
        self.export()
        (self.package / SOURCES[1]).unlink()
        (self.package / SOURCES[2]).write_text("changed")
        (self.package / "pubspec.lock").write_bytes(b"user lockfile")
        (self.package / ".dart_tool").mkdir()
        before = self.files(self.package)
        drift = self.export("--check", fails="unexpected: .dart_tool")
        for name in ("unexpected: pubspec.lock", "missing: " + SOURCES[1], "modified: " + SOURCES[2]):
            self.assertIn(name, drift)
        self.export(fails="unexpected")
        self.assertEqual(self.files(self.package), before)
        self.assertTrue((self.package / ".dart_tool").is_dir())
        (self.package / "pubspec.lock").unlink()
        (self.package / ".dart_tool").rmdir()
        self.export()
        self.export("--check")
        self.assertEqual((self.package / SOURCES[2]).read_bytes(), self.source[SOURCES[2]])

    def test_owned_package_can_advance_and_partial_current_export_can_resume(self):
        self.export()
        (self.core / SOURCES[0]).write_text("new source")
        revision = self.commit()
        self.export(revision=revision)
        self.assertEqual(json.loads((self.package / MANIFEST).read_bytes())["sourceRevision"], revision)
        (self.package / DIGEST).unlink()
        (self.package / SOURCES[0]).unlink()
        self.export(revision=revision)
        self.export("--check", revision=revision)
        self.assertEqual((self.package / SOURCES[0]).read_text(), "new source")

    def test_unowned_output_is_preserved_even_with_expected_names(self):
        self.package.mkdir()
        (self.package / "pubspec.yaml").write_bytes(b"caller-owned data")
        self.export(fails="lacks valid")
        self.assertEqual(self.files(self.package), {"pubspec.yaml": b"caller-owned data"})
        # A matching sidecar for a different producer does not transfer ownership.
        manifest = b'{"package":"unrelated","schema":1}'
        (self.package / MANIFEST).write_bytes(manifest)
        (self.package / DIGEST).write_text(hashlib.sha256(manifest).hexdigest() + "\n")
        before = self.files(self.package)
        self.export(fails="lacks valid")
        self.assertEqual(before, self.files(self.package))

    def test_checkout_ancestor_git_metadata_and_traversal_are_refused(self):
        for path in (self.workspace, self.core, self.core / "generated", self.core / ".git" / "objects"):
            self.export(package=path, fails="destination")
        self.export(package=self.workspace / "other" / ".." / "bad", fails="Unsafe package")
        self.assertFalse((self.core / "generated").exists())
        self.assertFalse((self.workspace / "other").exists())

    def test_linked_output_and_external_content_are_preserved(self):
        sibling = self.workspace / "external"
        sibling.mkdir()
        sentinel = sibling / "keep"
        sentinel.write_bytes(b"caller data")
        self.package.symlink_to(sibling, target_is_directory=True)
        self.export(fails="Linked package path")
        self.export(package=self.package / "below linked parent", fails="Linked package path")
        self.package.unlink()
        self.export()
        path = self.package / SOURCES[1]
        path.unlink()
        path.symlink_to(sentinel)
        self.export(fails="Linked package path")
        path.unlink()
        os.link(sentinel, path)
        self.export(fails="Hard-linked")
        self.assertEqual(sentinel.read_bytes(), b"caller data")
        self.assertEqual(set(sibling.iterdir()), {sentinel})

    def test_preflight_refuses_directory_file_collision_fifo_and_occupied_staging(self):
        self.export()
        path = self.package / SOURCES[0]
        path.unlink()
        path.mkdir()
        self.export(fails="unexpected")
        self.assertTrue(path.is_dir())
        path.rmdir()
        os.mkfifo(path)
        self.export(fails="unexpected")
        path.unlink()
        staging = self.package.with_name("." + self.package.name + ".qfli-toolchain-sync")
        staging.mkdir()
        marker = staging / "keep"
        marker.write_bytes(b"other owner")
        self.export(fails="already occupied")
        self.assertFalse(path.exists())
        self.assertEqual(marker.read_bytes(), b"other owner")

    def load_exporter(self):
        spec = importlib.util.spec_from_file_location("dart_export_fixture", self.script)
        exporter = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(exporter)
        return exporter

    def test_failed_exclusive_scratch_creation_preserves_existing_file(self):
        exporter = self.load_exporter()
        staging = self.package.with_name("." + self.package.name + ".qfli-toolchain-sync")
        scratch = staging / "next"
        mkdir = Path.mkdir

        def reserve_scratch(path, *args, **kwargs):
            mkdir(path, *args, **kwargs)
            if path == staging:
                scratch.write_bytes(b"another writer")

        with patch.object(Path, "mkdir", reserve_scratch):
            with self.assertRaises(OSError):
                exporter.synchronize(self.core, self.package, self.revision, check=False)
        self.assertEqual(scratch.read_bytes(), b"another writer")
        self.assertEqual(self.files(self.package), {})

    def test_directory_recheck_after_writer_reservation(self):
        exporter = self.load_exporter()
        self.package.mkdir()
        sibling = self.workspace / "preserved empty directory"
        sibling.mkdir()
        staging = self.package.with_name("." + self.package.name + ".qfli-toolchain-sync")
        mkdir = Path.mkdir

        def update_owner(path, *args, **kwargs):
            mkdir(path, *args, **kwargs)
            if path == staging:
                self.package.rmdir()
                self.package.symlink_to(sibling, target_is_directory=True)

        with patch.object(Path, "mkdir", update_owner):
            with self.assertRaisesRegex(exporter.SyncError, "Linked package path"):
                exporter.synchronize(self.core, self.package, self.revision, check=False)
        self.assertTrue(self.package.is_symlink())
        self.assertEqual(list(sibling.iterdir()), [])
        self.assertFalse(staging.exists())


if __name__ == "__main__":
    unittest.main()
