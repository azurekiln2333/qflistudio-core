#!/usr/bin/env bash
# Run only in the GitHub-hosted ArkTS compile job, never on a developer machine.
set -euo pipefail

fail() {
  printf 'ArkTS compile contract: %s\n' "$*" >&2
  exit 1
}

if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  fail 'requires GITHUB_ACTIONS=true and RUNNER_ENVIRONMENT=github-hosted'
fi
if [[ "${RUNNER_OS:-}" != Linux || "${RUNNER_ARCH:-}" != X64 ]]; then
  fail 'the locked SDK supports this job only on Linux X64'
fi
[[ $# -eq 0 ]] || fail 'this script accepts no SDK, package or compiler overrides'
for command in gh git jq python3 sha256sum stat tar cp ln mktemp tee cat chmod dirname mkdir; do
  command -v "$command" >/dev/null || fail "missing hosted-runner command: $command"
done
[[ -n "${RUNNER_TEMP:-}" && -d "$RUNNER_TEMP" ]] || fail 'RUNNER_TEMP is required'
[[ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ]] || fail 'a GitHub token with public contents read access is required'
export GH_TOKEN="${GH_TOKEN:-$GITHUB_TOKEN}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
fixture="$repo_root/tool/interop/arkts_fixture"
lock="$fixture/sdk-lock.json"
source_dir="$repo_root/interop/ohos/receiver/v1"
source_commit="$(git -C "$repo_root" rev-parse HEAD)"
if ! git -C "$repo_root" diff --quiet "$source_commit" -- interop/ohos/receiver/v1/; then
  fail 'receiver source differs from the checked-out commit'
fi
if [[ -n "$(git -C "$repo_root" ls-files --others -- interop/ohos/receiver/v1/)" ]]; then
  fail 'receiver source contains untracked files outside the checked-out commit'
fi
work_dir="$(mktemp -d "$RUNNER_TEMP/core-receiver-arkts.XXXXXXXX")"
download_dir="$work_dir/downloads"
evidence_dir="$work_dir/evidence"
project_dir="$work_dir/project"
mkdir -p "$download_dir" "$evidence_dir" "$work_dir/sdk"
printf 'ArkTS work directory: %s\n' "$work_dir"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'work-dir=%s\nproject-dir=%s\nevidence-dir=%s\n' \
    "$work_dir" "$project_dir" "$evidence_dir" >> "$GITHUB_OUTPUT"
fi
cp "$lock" "$evidence_dir/sdk-lock.json"

# This committed lock is the only source of SDK/package pins. Never resolve a tag,
# use a runner cache, or substitute a registry package for a bundled package.
jq -e '
  .schema == 1 and .repository == "ErBWs/ohos-sdk" and
  .releaseId == 380949054 and .toolsVersion == "26.0.0.821" and
  .sdkVersion == "26.0.0.105" and .apiVersion == "26" and .nodeVersion == "v24.14.1" and
  .reference.repository == "azurekiln2333/qflistudio-next" and
  .reference.commit == "2ceb001003b4185b01544242116bb7fb0d07e1e4" and
  .reference.setupScriptBlob == "f36d8d0ffeb6bea0e753bf3be164949ad0fa9a4f" and
  .reference.buildScriptBlob == "65b24429be21ca092795686d6eae881a4ff3b9e8" and
  ([.assets[] | {id,name,length,sha256}] | sort_by(.id)) == [
    {"id":540521076,"name":"ohos-sdk-linux-amd64.tar.gz.sha256","length":94,
     "sha256":"5fe2778499e5b6d34c18d19e33c7a9752cc7644ba02de92c2ec2b81ddd95f818"},
    {"id":540521084,"name":"ohos-sdk-linux-amd64.tar.gz.ab","length":700317187,
     "sha256":"26e9ae251e761fbc9ec4e7ad780b5b291130e7824af2324167530941e11ad592"},
    {"id":540521089,"name":"ohos-sdk-linux-amd64.tar.gz.aa","length":1572864000,
     "sha256":"4321eb328558169e9531594139910a42b1c88057fb09f852be85ff2487e6adbc"}
  ] and .bundledPackages == [
    {"name":"@ohos/hvigor","version":"6.26.4","entry":"bin/hvigor.js"},
    {"name":"@ohos/hvigor-ohos-plugin","version":"6.26.4","entry":"index.js"}
  ]
' "$lock" >/dev/null || fail 'invalid SDK lock'
sdk_repository="$(jq -er '.repository' "$lock")"
release_id="$(jq -er '.releaseId' "$lock")"
tools_version="$(jq -er '.toolsVersion' "$lock")"
sdk_version="$(jq -er '.sdkVersion' "$lock")"
api_version="$(jq -er '.apiVersion' "$lock")"
node_version="$(jq -er '.nodeVersion' "$lock")"

# Asset IDs, names and lengths must also belong to the locked release. The bytes
# themselves are checked against committed digests before any archive extraction.
gh api --hostname github.com -H 'X-GitHub-Api-Version: 2022-11-28' \
  "repos/$sdk_repository/releases/$release_id" > "$evidence_dir/sdk-release.json"
jq -e --argjson id "$release_id" '.id == $id and .draft == false' \
  "$evidence_dir/sdk-release.json" >/dev/null || fail 'locked SDK release metadata mismatch'
while IFS=$'\t' read -r id name length digest; do
  jq -e --argjson id "$id" --arg name "$name" --argjson length "$length" \
    --arg digest "sha256:$digest" '
      [.assets[] | select(.id == $id and .name == $name and .size == $length and
        (.digest == null or .digest == $digest))] | length == 1
    ' "$evidence_dir/sdk-release.json" >/dev/null || fail "asset metadata mismatch: $id ($name)"
  printf 'Downloading locked SDK asset %s (%s)\n' "$id" "$name"
  gh api --hostname github.com -H 'Accept: application/octet-stream' \
    -H 'X-GitHub-Api-Version: 2022-11-28' \
    "repos/$sdk_repository/releases/assets/$id" > "$download_dir/$name"
  [[ "$(stat -c '%s' "$download_dir/$name")" == "$length" ]] || fail "asset length mismatch: $name"
  printf '%s  %s\n' "$digest" "$download_dir/$name" | sha256sum --check --strict
  printf '%s  %s\n' "$digest" "$name" >> "$evidence_dir/sdk-assets.sha256"
done < <(jq -r '.assets[] | [.id, .name, .length, .sha256] | @tsv' "$lock")

archive=ohos-sdk-linux-amd64.tar.gz
cat "$download_dir/$archive.aa" "$download_dir/$archive.ab" > "$download_dir/$archive"
(
  cd "$download_dir"
  sha256sum --check --strict "$archive.sha256"
  sha256sum "$archive"
) | tee "$evidence_dir/sdk-archive-check.txt"
tar -tzf "$download_dir/$archive" > "$evidence_dir/sdk-archive-layout.txt"
tar -xzf "$download_dir/$archive" -C "$work_dir/sdk"

tools_root="$work_dir/sdk/command-line-tools"
sdk_home="$tools_root/sdk"
sdk_metadata="$sdk_home/default/sdk-pkg.json"
node="$tools_root/tool/node/bin/node"
[[ -f "$sdk_metadata" ]] || fail "expected SDK metadata at $sdk_metadata; inspect sdk-archive-layout.txt"
# Next 2ceb001 setup.sh:75-76 reads these embedded SDK fields. Its release-tag
# input is the CLI tools version, not proof that data.version has the same value.
# Hosted run 47150016033/job 144408576996 confirms SDK 26.0.0.105 and API "26".
# Preserve and print the exact metadata before the strict check can terminate.
cp "$sdk_metadata" "$evidence_dir/sdk-pkg.json"
printf 'Embedded SDK metadata before validation (CLI tools release is a separate version):\n'
jq --arg tools "$tools_version" --arg sdk "$sdk_version" --arg api "$api_version" '
  {toolsReleaseVersion: $tools, requiredSdkVersion: $sdk, requiredApiVersion: $api,
   embeddedSdk: {version: .data.version, apiVersion: .data.apiVersion},
   embeddedTypes: {version: (.data.version | type), apiVersion: (.data.apiVersion | type)}}
' "$sdk_metadata" | tee "$evidence_dir/sdk-version-check.json"
[[ -x "$node" ]] || fail "expected bundled Node at $node; inspect sdk-archive-layout.txt"
jq -e --arg version "$sdk_version" --arg api "$api_version" \
  '.data.version == $version and .data.apiVersion == $api' \
  "$sdk_metadata" >/dev/null || fail 'extracted SDK version/API differs from sdk-lock.json; see sdk-version-check.json'
[[ "$("$node" --version)" == "$node_version" ]] || fail 'bundled Node version differs from sdk-lock.json'
cp -R "$fixture" "$project_dir"

# This stages production ArkTS unchanged and roots EVERY module in the real
# compiler graph. It does not rename .ets to .ts or introduce receiver test doubles.
python3 - "$source_dir" "$project_dir" "$tools_root" "$lock" "$source_commit" "$evidence_dir" <<'PY'
import hashlib
import json
from pathlib import Path
import re
import shutil
import sys

source, project, tools, lock_path = (Path(value) for value in sys.argv[1:5])
commit, evidence = sys.argv[5], Path(sys.argv[6])
lock = json.loads(lock_path.read_text(encoding="utf-8"))


def fail(message):
    raise SystemExit(f"ArkTS compile contract: {message}")


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")


if not source.is_dir() or source.is_symlink():
    fail(f"missing or linked production source directory: {source}")
destination = project / "entry/src/main/ets/interop/shared/core"
if destination.exists():
    fail("fixture must not contain a pre-staged receiver")
files = []
imports = []
for path in sorted(source.rglob("*")):
    if path.is_symlink():
        fail(f"receiver symlink is not a source file: {path}")
    if path.is_dir():
        continue
    relative = path.relative_to(source)
    if path.suffix != ".ets" or not all(
        re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", part)
        for part in relative.with_suffix("").parts
    ):
        fail(f"unexpected production module path: {relative}")
    target = destination / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, target)
    data = path.read_bytes()
    if target.read_bytes() != data:
        fail(f"staged production bytes differ: {relative}")
    files.append({"path": relative.as_posix(), "length": len(data),
                  "sha256": hashlib.sha256(data).hexdigest()})
    imports.append(f"import './interop/shared/core/{relative.with_suffix('').as_posix()}';")
if not files or not (destination / "index.ets").is_file():
    fail("production receiver has no index.ets")
roots = project / "entry/src/main/ets/receiver_compile_roots.ets"
roots.write_text(
    "// Hosted compile roots generated from the byte-staged production modules.\n"
    + "\n".join(imports)
    + "\n\nexport function requireAllReceiverModules(): void {\n  return;\n}\n",
    encoding="utf-8",
)
write_json(evidence / "receiver-sources.json", {"schema": 1, "sourceCommit": commit,
           "sourceRoot": "interop/ohos/receiver/v1", "files": files})

# Inventory archive paths and discover bundled packages by declared identity,
# never by a presumed parent-directory basename.
archive_layout = evidence / "sdk-archive-layout.txt"
hvigor_paths = [line for line in archive_layout.read_text(encoding="utf-8").splitlines()
                if "hvigor" in line.lower()]
(evidence / "archive-hvigor-paths.txt").write_text(
    "\n".join(hvigor_paths) + ("\n" if hvigor_paths else "<no Hvigor-named archive paths>\n"),
    encoding="utf-8",
)


def fail_package(message):
    print(f"Verified archive Hvigor layout: {len(hvigor_paths)} matching paths")
    for path in hvigor_paths[:100]:
        print(f"  {path}")
    if not hvigor_paths:
        print("  <no Hvigor-named archive paths>")
    elif len(hvigor_paths) > 100:
        print(f"  ... {len(hvigor_paths) - 100} additional paths in archive-hvigor-paths.txt")
    fail(message)


expected_by_name = {item["name"]: item for item in lock["bundledPackages"]}
found_by_name = {name: [] for name in expected_by_name}
verified_tools = tools.resolve()
for manifest in sorted(tools.rglob("package.json")):
    if not manifest.resolve().is_relative_to(verified_tools):
        fail_package(f"bundled package manifest escapes the verified tools root: {manifest}")
    try:
        package = json.loads(manifest.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError):
        continue
    name = package.get("name") if isinstance(package, dict) else None
    if isinstance(name, str) and name in found_by_name:
        found_by_name[name].append((manifest, package))
        print(f"Bundled package: {manifest.relative_to(tools)} name={name} version={package.get('version')!r}")

packages = []
for expected in lock["bundledPackages"]:
    candidates = found_by_name[expected["name"]]
    if len(candidates) != 1:
        found = [{"path": str(manifest), "version": package.get("version")}
                 for manifest, package in candidates]
        fail_package(f"expected one bundled {expected['name']}; found {found}; "
                     f"see {evidence / 'archive-hvigor-paths.txt'}")
    manifest, package = candidates[0]
    directory = manifest.parent.resolve()
    entry = (directory / expected["entry"]).resolve()
    if not directory.is_relative_to(verified_tools):
        fail_package(f"bundled package directory escapes the verified tools root: {directory}")
    if not entry.is_relative_to(directory):
        fail_package(f"bundled package entry escapes its directory: {entry}")
    if package.get("version") != expected["version"] or not entry.is_file():
        fail_package(f"bundled package version/entry mismatch: {manifest} "
                     f"(name={package.get('name')!r}, version={package.get('version')!r}, "
                     f"expectedVersion={expected['version']!r}, entry={expected['entry']!r})")
    packages.append({"name": expected["name"], "version": package["version"],
                     "directory": str(directory), "entry": str(entry),
                     "manifestSha256": hashlib.sha256(manifest.read_bytes()).hexdigest()})
write_json(evidence / "bundled-packages.json", {"packages": packages})
PY

printf 'ArkTS compiler staging manifest (Git HEAD %s; distinct from receiver synchronization provenance):\nreceiver-sources.json:\n' "$source_commit"
cat "$evidence_dir/receiver-sources.json"
printf 'SHA-256 of exact compiler staging manifest bytes:\n'
sha256sum "$evidence_dir/receiver-sources.json"

hvigor_dir="$(jq -er '.packages[] | select(.name == "@ohos/hvigor") | .directory' "$evidence_dir/bundled-packages.json")"
hvigor_js="$(jq -er '.packages[] | select(.name == "@ohos/hvigor") | .entry' "$evidence_dir/bundled-packages.json")"
plugin_dir="$(jq -er '.packages[] | select(.name == "@ohos/hvigor-ohos-plugin") | .directory' "$evidence_dir/bundled-packages.json")"
mkdir -p "$project_dir/node_modules/@ohos"
ln -s "$hvigor_dir" "$project_dir/node_modules/@ohos/hvigor"
ln -s "$plugin_dir" "$project_dir/node_modules/@ohos/hvigor-ohos-plugin"

# Give the compiler task-specific cache paths without repurposing HOME. Package
# installation is not a fallback: an unexpected invocation fails this fixture.
compiler_state_dir="$work_dir/compiler-state"
export XDG_CACHE_HOME="$compiler_state_dir/cache"
export HVIGOR_USER_HOME="$compiler_state_dir/hvigor"
export DEVECO_SDK_HOME="$sdk_home"
export HOS_SDK_HOME="$sdk_home"
export OHOS_NDK_HOME="$sdk_home/default/openharmony"
export NODE_PATH="$project_dir/node_modules"
unset NODE_OPTIONS
export npm_config_offline=true
export npm_config_registry=http://127.0.0.1:9
export npm_config_cache="$compiler_state_dir/npm"
mkdir -p "$XDG_CACHE_HOME" "$HVIGOR_USER_HOME" "$npm_config_cache" "$work_dir/no-package-install"
cat > "$work_dir/no-package-install/deny" <<'SH'
#!/usr/bin/env bash
printf 'ArkTS compile contract: package-manager invocation is forbidden: %s\n' "$0 $*" >&2
exit 1
SH
chmod +x "$work_dir/no-package-install/deny"
for manager in npm npx ohpm pnpm yarn corepack; do
  ln -s "$work_dir/no-package-install/deny" "$work_dir/no-package-install/$manager"
done
export ohpmBin="$work_dir/no-package-install/ohpm"
export PATH="$work_dir/no-package-install:$tools_root/tool/node/bin:$tools_root/bin:$PATH"

printf 'Compiling source %s with tools %s, SDK %s/API%s, Node %s\n' \
  "$source_commit" "$tools_version" "$sdk_version" "$api_version" "$node_version"
(
  cd "$project_dir"
  "$node" "$hvigor_js" assembleHap \
    --mode module -p module=entry@default -p product=default \
    --analyze=normal --parallel --incremental
) 2>&1 | tee "$evidence_dir/assembleHap.log"

hap="$project_dir/entry/build/default/outputs/default/entry-default-unsigned.hap"
[[ -s "$hap" ]] || fail "assembleHap did not produce the expected unsigned fixture: $hap"
sha256sum "$hap" | tee "$evidence_dir/hap.sha256"
jq -n --arg commit "$source_commit" --arg tools "$tools_version" --arg sdk "$sdk_version" \
  --arg api "$api_version" --arg node "$node_version" --arg hap "$hap" \
  '{sourceCommit: $commit, toolsVersion: $tools, sdkVersion: $sdk, apiVersion: $api,
    nodeVersion: $node, hap: $hap, signed: false, deviceExecution: false}' > "$evidence_dir/compile-result.json"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'hap-path=%s\n' "$hap" >> "$GITHUB_OUTPUT"
fi
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    printf '### Production receiver ArkTS compile\n\n'
    printf -- '- Source: `%s`\n- Tools release: `%s`\n- SDK: `%s` / API `%s`\n- Node: `%s`\n' \
      "$source_commit" "$tools_version" "$sdk_version" "$api_version" "$node_version"
    printf -- '- `assembleHap` produced the unsigned compile-only fixture.\n'
    printf -- '- This is not a receiver behavior, device, signing, or release gate.\n'
  } >> "$GITHUB_STEP_SUMMARY"
fi
