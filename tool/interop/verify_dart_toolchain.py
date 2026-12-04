"""Exercise the exported package from a sibling consumer on GitHub-hosted Linux."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote, urljoin, urlsplit


CORE = Path(__file__).resolve().parents[2]
INTEROP = CORE / "tool/interop"
SUITES = {
    "toolchain_protocol_test.dart": (
        "interop_jsonl.dart", "toolchain_catalog.dart", "toolchain_protocol.dart",
    ),
    "interop_jsonl_test.dart": ("interop_jsonl.dart", "toolchain_protocol.dart"),
    "interop_capabilities_test.dart": (
        "interop_capabilities.dart", "src/capability_canonical_json.dart", "src/strict_json.dart",
    ),
}
MANIFEST = "CORE-DART-SOURCE-MANIFEST.json"
DIGEST = "CORE-DART-SOURCE.sha256"


def record(path: Path, data: object) -> None:
    text = json.dumps(data, indent=2, sort_keys=True)
    path.write_text(text + "\n", encoding="utf-8")
    print(text, flush=True)


def stage_tests(fixture: Path, revision: str) -> list[dict[str, str]]:
    """Change only complete, allowlisted import directives in committed suites."""
    results = []
    directory = fixture / "test"
    directory.mkdir()
    for name, modules in SUITES.items():
        source_path = "test/" + name
        raw = subprocess.check_output(["git", "show", f"{revision}:{source_path}"], cwd=CORE)
        replacements = {b"import 'package:flutter_test/flutter_test.dart';":
                        b"import 'package:test/test.dart';"}
        for module in modules:
            original = f"import 'package:qfli_studio_core/interop/{module}';".encode("ascii")
            replacements[original] = original.replace(b"qfli_studio_core", b"qfli_toolchain")
        changed = []
        lines = []
        for line in raw.splitlines(keepends=True):
            directive = line.rstrip(b"\r\n")
            if directive in replacements:
                lines.append(replacements[directive] + line[len(directive):])
                changed.append(directive)
            else:
                lines.append(line)
        staged = b"".join(lines)
        if (sorted(changed) != sorted(replacements) or
                b"package:flutter" in staged or b"package:qfli_studio_core/" in staged):
            raise ValueError(f"Unreviewed imports in {source_path}")
        (directory / name).write_bytes(staged)
        results.append({
            "path": source_path,
            "sourceSha256": hashlib.sha256(raw).hexdigest(),
            "stagedSha256": hashlib.sha256(staged).hexdigest(),
        })
    return results


def verify_packages(graph: dict, config_path: Path, package: Path, fixture: Path, cache: Path) -> None:
    packages = {entry["name"]: entry for entry in graph["packages"]}
    roots = {}
    config = json.loads(config_path.read_bytes())
    for entry in config["packages"]:
        uri = urlsplit(urljoin(config_path.as_uri(), entry["rootUri"]))
        if uri.scheme != "file" or uri.netloc:
            raise ValueError(f"Unexpected package URI for {entry['name']}")
        roots[entry["name"]] = Path(unquote(uri.path)).resolve(strict=True)
    if set(roots) != set(packages) or graph["root"] != "qfli_toolchain_consumer":
        raise ValueError("Resolved configuration and dependency graph disagree")
    if set(packages["qfli_toolchain"]["directDependencies"]) != {"crypto"}:
        raise ValueError("Exported package must depend only on crypto")
    for name, entry in packages.items():
        if name == "qfli_toolchain_consumer":
            valid = entry["source"] == "root" and roots[name] == fixture
        elif name == "qfli_toolchain":
            valid = entry["source"] == "path" and roots[name] == package
        else:
            valid = (entry["source"] == "hosted" and roots[name].is_relative_to(cache)
                     and not name.startswith("flutter")
                     and name not in {"qfli_studio_core", "re_editor", "xterm"})
        if not valid:
            raise ValueError(f"Unexpected resolution for {name}: {entry['source']} {roots[name]}")


def main() -> None:
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("Standalone validation requires a GitHub-hosted runner")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dart", type=Path, required=True)
    dart = str(parser.parse_args().dart.resolve(strict=True))
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=CORE, text=True).strip()
    if revision != os.environ["GITHUB_SHA"]:
        raise ValueError("Actual Core checkout differs from GitHub event SHA")

    runner_temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
    evidence = runner_temp / "dart-toolchain-evidence"
    evidence.mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="dart-toolchain-", dir=runner_temp))
    fixture = work / "consumer"
    package = work / "qfli_toolchain"
    cache = work / "pub-cache"
    (fixture / "bin").mkdir(parents=True)
    shutil.copyfile(INTEROP / "dart_fixture/pubspec.yaml.in", fixture / "pubspec.yaml")
    for name in ("smoke.dart", "note_options.dart"):
        shutil.copyfile(INTEROP / f"dart_fixture/{name}.in", fixture / "bin" / name)
    env = dict(os.environ, PUB_CACHE=str(cache), DART_SUPPRESS_ANALYTICS="true")
    env.pop("FLUTTER_ROOT", None)
    record(evidence / "source.json", {
        "checkout": revision,
        "prSource": os.environ.get("PR_SOURCE") or None,
        "runId": os.environ["GITHUB_RUN_ID"],
        "attempt": os.environ["GITHUB_RUN_ATTEMPT"],
        "event": os.environ["GITHUB_EVENT_NAME"],
        "suites": stage_tests(fixture, revision),
    })

    exporter = [sys.executable, "-B", str(INTEROP / "sync_dart_toolchain.py"),
                "--core-root", str(CORE), "--core-ref", revision, "--package-root", str(package)]
    subprocess.run([*exporter, "--sync"], check=True)
    subprocess.run([*exporter, "--check"], check=True)
    manifest = (package / MANIFEST).read_bytes()
    digest = hashlib.sha256(manifest).hexdigest()
    if (json.loads(manifest)["sourceRevision"] != revision or
            (package / DIGEST).read_bytes() != (digest + "\n").encode("ascii")):
        raise ValueError("Exported distribution does not identify this checkout and manifest")
    print(f"Core {revision} {MANIFEST} SHA256 {digest}", flush=True)
    for name in (MANIFEST, DIGEST):
        shutil.copyfile(package / name, evidence / name)

    def run_dart(*args: str, capture: bool = False) -> subprocess.CompletedProcess:
        print("dart", *args, flush=True)
        return subprocess.run([dart, *args], cwd=fixture, env=env, check=True,
                              stdout=subprocess.PIPE if capture else None)

    try:
        run_dart("pub", "get")
        shutil.copyfile(fixture / "pubspec.lock", evidence / "pubspec.lock")
        graph = run_dart("pub", "deps", "--json", capture=True).stdout
        (evidence / "dependencies.json").write_bytes(graph)
        config = fixture / ".dart_tool/package_config.json"
        verify_packages(json.loads(graph), config, package, fixture, cache)
        run_dart("analyze", f"--packages={config}", str(package / "lib"))
        run_dart("analyze", "bin", "test")
        run_dart("test", "--reporter", "expanded")
        executable = work / "dart-toolchain-smoke"
        run_dart("compile", "exe", "bin/smoke.dart", "-o", str(executable))
        smoke = subprocess.check_output([str(executable)], cwd=fixture, env=env)
        record(evidence / "aot-smoke.json", json.loads(smoke))
    finally:
        # Pub's cache, package_config and test artifacts belong to the consumer.
        subprocess.run([*exporter, "--check"], check=True)


if __name__ == "__main__":
    main()
