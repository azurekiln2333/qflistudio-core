# Production receiver ArkTS compile fixture

This pure HAP fixture compiles the production receiver with the real HarmonyOS
ArkTS compiler. It contains no Flutter application, runtime adapter, fake ports,
receiver implementation, signing configuration, or package-registry dependencies.

`CompileContractAbility.ets` imports `createInteropReceiverHost`,
`InteropReceiverHost`, and `ReceiverPorts` from the staged production `index.ets`.
Its compile-only `createHost` method passes the existing ports type to the factory.
It does not instantiate ports or run a receiver.
Native receiver enum and field changes remain owned by the receiver reviewer.
The factory and port contract stay unchanged.

## Hosted invocation

Root owns the GitHub Actions job, workflow changes, and Git operations. Run this
command **only in that GitHub-hosted job**, from a checkout of the candidate:

```bash
bash tool/interop/compile_receiver_arkts.sh
```

The script requires all of these runner-provided values:

- `GITHUB_ACTIONS=true` and `RUNNER_ENVIRONMENT=github-hosted`.
- `RUNNER_OS=Linux`, `RUNNER_ARCH=X64`, and an existing `RUNNER_TEMP` directory.
- `GH_TOKEN` or `GITHUB_TOKEN` with access to public release assets. The workflow
  can pass `${{ github.token }}` as `GH_TOKEN` with `contents: read` permission.
- The hosted runner's `gh`, Git, Python 3.9+, `jq`, and GNU shell/file tools.

The guards run before directory creation, downloads, staging, or compilation.
Do not set these variables on a local machine to bypass the cloud-only policy.
Do not run this fixture, dependency installation, or SDK extraction locally.
The script accepts no command-line overrides.

## Locked toolchain

`sdk-lock.json` is the single source of the toolchain pins:

| Component | Locked value |
| --- | --- |
| SDK tools | `26.0.0.821` |
| API | `26` |
| Bundled Node | `v24.14.1` |
| Bundled `@ohos/hvigor` | `6.26.4` |
| Bundled `@ohos/hvigor-ohos-plugin` | `6.26.4` |
| SDK repository / release ID | `ErBWs/ohos-sdk` / `380949054` |

The immutable upstream reference is QFLI Next commit
`2ceb001003b4185b01544242116bb7fb0d07e1e4`:

- `.github/actions/setup-ohos/setup.sh`, blob
  `f36d8d0ffeb6bea0e753bf3be164949ad0fa9a4f`, establishes the
  `command-line-tools` archive layout and SDK metadata path.
- `tool/build_hap.sh`, blob
  `65b24429be21ca092795686d6eae881a4ff3b9e8`, invokes the actual bundled Hvigor
  engine rather than a wrapper.

This fixture tightens that setup to fixed release-asset IDs and committed byte
lengths and SHA-256 values. It never resolves `latest`, restores a cache, or
installs a plugin as a fallback.

| Asset ID | Asset suffix | Length (bytes) | SHA-256 |
| --- | --- | ---: | --- |
| `540521089` | `.tar.gz.aa` | `1572864000` | `4321eb328558169e9531594139910a42b1c88057fb09f852be85ff2487e6adbc` |
| `540521084` | `.tar.gz.ab` | `700317187` | `26e9ae251e761fbc9ec4e7ad780b5b291130e7824af2324167530941e11ad592` |
| `540521076` | `.tar.gz.sha256` | `94` | `5fe2778499e5b6d34c18d19e33c7a9752cc7644ba02de92c2ec2b81ddd95f818` |

The full asset basename is `ohos-sdk-linux-amd64`. Before extraction, the script
checks release membership, asset ID/name/length, each downloaded asset's length
and SHA-256, and the joined archive against the verified checksum file. After
extraction, SDK metadata and the bundled Node/package versions must match the
lock. Missing or ambiguous bundled packages fail; no alternate SDK, registry
plugin, or cached toolchain is selected.

## Source and compiler boundary

The script creates a fresh directory below `RUNNER_TEMP` and copies this fixture
there. It copies every production `.ets` file from
`interop/ohos/receiver/v1/` into the staged project's
`entry/src/main/ets/interop/shared/core/`. It compares the staged bytes and
records every source path, byte length, and SHA-256 with the checked-out commit.
Modified tracked files and all untracked files, including ignored files, reject
the run before download or staging.
It regenerates the staged `receiver_compile_roots.ets` to import every production
module, including modules not reachable through the public barrel.

Only that temporary import list is generated. Production modules keep their
names, extensions, and exact bytes. There is no `.ets` to `.ts` substitution,
TypeScript transpilation surrogate, receiver patch, or mock compiler. The
separate Node behavior suite does not satisfy this SDK compilation gate.

The fixture links the two verified bundled Hvigor packages into its temporary
`node_modules`. Compiler cache paths use fresh task-specific directories under
`RUNNER_TEMP`; the runner's `HOME` stays unchanged. Package-manager
commands are blocked, npm is offline, and no `ohpm install`, `npm install`,
`hvigorw`, dependency restore, or Flutter setup is part of this job.

The actual engine receives the existing build command:

```text
node <verified-bundled-hvigor>/bin/hvigor.js assembleHap \
  --mode module -p module=entry@default -p product=default \
  --analyze=normal --parallel --incremental
```

Success requires a nonempty
`entry/build/default/outputs/default/entry-default-unsigned.hap`; an exit-zero
command without that output fails the script.

## Evidence and scope of a pass

When the shell step has an `id`, the script writes these step outputs:

- `work-dir`: isolated downloads, extracted SDK, compiler state, and project.
- `project-dir`: staged fixture and compiler output.
- `evidence-dir`: available from bootstrap onward, including on later failures.
- `hap-path`: emitted only after a successful compile and output check.

Root can upload `evidence-dir` with an `always()` step. It contains the committed
lock, release metadata, asset and archive checksums, archive member list,
extracted SDK metadata, receiver source manifest, bundled package versions and
manifest hashes, `assembleHap.log`, and, on success, the HAP checksum and
`compile-result.json`. Keep downloads, SDKs, logs, and HAP artifacts on GitHub;
do not copy them into a developer checkout. Root records the exact commit, run
ID/attempt, job conclusion, and checksum in the existing Trellis task.

The first hosted run establishes archive-layout and compiler compatibility.
Use its real logs for targeted repairs. Do not weaken production source checks,
change receiver wire spellings, install a replacement plugin, or substitute a
transpile-only job to obtain a pass.

A pass establishes genuine SDK compilation of the byte-staged receiver at the
recorded source revision. It does not establish receiver behavior, device
execution, caller identity injection, URI grants, runtime termination, preview,
signing, language-app packaging, or release eligibility. The HAP is unsigned and
exists only as a compile fixture.
