# Accepted Core cross-app toolchains merge receipt

Accepted implementation merge: 97cad7ed134f6f9f3f1dae00a1a4a51586b4a524 (PR 5, merged 2026-12-04T02:46:20Z).
The PR head was 552f57d416fb63e03f598b2da5f467275d46752f. Its attempt-1 PR runs were Core 47248193691 (9/9 success) and consumer 47248193725 (2/2 success), with synthetic checkout 44b58bde23f5c178ab6721c34b85dee37555af61. The accepted merge has ordered parents 5cc3ac95d57cbf2498d7a9b9dcb4790df0830af4 and 552f57d416fb63e03f598b2da5f467275d46752f; their merge base is 81e0352b78feb4712e2bbef9d005fbdd0d9c8657. The actual main-push runs below establish merge acceptance separately.

Source-to-merge contributions: receiver baseline 009fbc3c23860780f9383a4c994fa95b3334b6b8; producer 03fc46d09481cb5003e9447cc251a56507ab5046; typed preparation control b8c1de9dd40f3c1bf68f251aae3ace90e34f89f5; guide 080ba8b8494871396beab8b12f0721f74963bbea; implementation head 552f57d416fb63e03f598b2da5f467275d46752f; accepted merge 97cad7ed134f6f9f3f1dae00a1a4a51586b4a524.

## Producer and exported APIs

    dart run tool/interop/canonicalize_capabilities.dart --input "$CAPABILITIES_INPUT" --output "$CANONICAL_OUTPUT" --digest-output "$DIGEST_OUTPUT" [--check]

The command invokes production ToolchainCapabilities.decode, canonical UTF-8 and SHA-256. Canonical bytes have no terminal LF; the producer digest file contains exactly 64 lowercase hexadecimal ASCII bytes with no terminal LF. Only the receiver provenance file `CORE-SOURCE.sha256` is LF-terminated. Dart barrel: package:qfli_studio_core/interop/interop_toolchain.dart. OHOS barrel: interop/ohos/receiver/v1/index.ets, exporting createInteropReceiverHost(ports: ReceiverPorts) and receiver ports, identity, codec, grant and lifecycle types.

At the accepted merge, `tool/interop/canonicalize_capabilities.dart` is blob `a9f3e0142a5f57e4af02c98962518e3eb7b9d5dd`, unchanged from producer contribution `03fc46d09481cb5003e9447cc251a56507ab5046`. Both that contribution and preparation-control contribution `b8c1de9dd40f3c1bf68f251aae3ace90e34f89f5` are ancestors of the accepted merge. Synchronize the accepted full merge SHA: later receiver compatibility fixes make historical contribution SHAs different source pins.

The formatter seam is `lib/services/code_formatting.dart` (`ProductCodeFormatter.supportsFile/start`, `CodeFormatOperation.result/cancel/done`) and `StudioProfile.codeFormatter`; the common tool slot is `ToolsGrid.commonToolOverrides` with `CommonToolIds.json`. The [public source API guide](../../../../../../docs/interop-toolchains.md) lists the remaining codec, catalog, JSONL, snapshot, receiver-port and synchronization signatures.

## Accepted hosted runs

Core run 47254204593 attempt 1: 9/9 success. Jobs: check 144777262008; interop-contract 144777261819 (28 generation/sync + 152 production receiver tests); interop-arkts 144777261962; canonical 144777261994; legacy 144777262076; relocated 144777261913; missing-app 144777262007; invalid-java 144777262019; screenshots 144777261598. Every job concluded success.

Consumer run 47254204633 attempt 1: 2/2 success: official 144777261710 and OHOS 144777262098. Both checked out merge SHA 97cad7ed134f6f9f3f1dae00a1a4a51586b4a524 and passed their two tests.

## Provenance and compiler evidence

Canonical CORE-SOURCE-MANIFEST.json: sourceRevision 97cad7ed134f6f9f3f1dae00a1a4a51586b4a524, sourcePath interop/ohos/receiver/v1, 10 files, digest 075d71ab737c731414a804c094583484210efeb0ddd045df2e9f045a68c497de.

Separate receiver-sources.json staging digest: fb1537c447835a96bb7095f599299727ad903556eb969726662a2c0e35405909, sourceCommit equal to merge SHA.

ArkTS: tools 26.0.0.821, SDK 26.0.0.105/API 26, Node v24.14.1, BUILD SUCCESSFUL. Unsigned fixture HAP SHA-256 50d4e511ee9823d731327ab1c30a9e5ed87b6e8e779103ee82ea08af84575231.

GitHub artifacts remain in GitHub: ArkTS 15803338089 digest 07dc9427adb69b14bfa7fdf338b9fffe95a160e20d06f6aca97b9475ea0f9f94; Core verification 15803832014 digest ad4df0343fb3f86d60d3b1f056d3d0985cccde52f24791ba1d12c65ead0236da; official consumer 15803138084 digest c7d11fe364c6be1b924e67933afee8003b9dfe10b53e5ded26a229c111a0d4a7; OHOS consumer 15803457828 digest e2bb20b9acd277d39728f7d24c674942b6ee8b3317dd96eeae94514d737ae6b9.

This accepts hosted Core source, synchronization, Dart tests, Node receiver behavior, ArkTS compilation and consumer smoke checks. It does not authorize a dependency pin wave or prove OS identity injection, URI grants, runtime stop, preview lifetime, device execution, signing or release promotion.

The genuine compiler receipt is for API 26. A consumer pinned to API 24 must separately compile its synchronized receiver and real port adapter with its selected SDK in hosted CI; this receipt does not establish API 24 compatibility.

## Post-acceptance test maintenance

PR 6 corrected only the asynchronous remount wait in `test/file_explorer_state_test.dart`. Source `cbbb61f1209854a04ed4b6a05c836c5ffe2f0c6e` waits for the exact second root row's collapsed arrow, retaining the hidden-descendant and reopen assertions. Production restoration is unchanged. PR runs Core `47279300653` and consumer `47279300808` passed all 11 jobs before merge `92c6dcb9760120360007a45548573e0df5a40acf` at 2026-12-04T06:46:41Z.

The later docs head `1d1e3153ed6b11d2d42ae117e88cccb144c8ac40`, which contains that merge, has 9/9 successful Core jobs in run `47284758668` and 2/2 successful consumer jobs in `47284758539`, attempt 1. This maintenance receipt leaves the accepted S3 implementation pin above unchanged.

## Retirement

On 2026-12-04, the S3 task was archived under `.trellis/tasks/archive/2026-12/12-03-cross-app-toolchains/`. The worktree moved with `git worktree move` from `E:/MyNewProjects/Temp/qflistudio-core-toolchains-20261203` to `E:/MyNewProjects/Temp/ARecyclerBin/qflistudio-core-toolchains-20261203`, detached at reviewed source `552f57d416fb63e03f598b2da5f467275d46752f`. All 1583 files other than the Git administrative pointer matched by relative path and SHA-256 before and after the move, including all 19 ignored files; tracked and untracked status was clean.

Both local and remote `feat/cross-app-toolchains` and `fix/explorer-root-restore` references were retired after ancestry verification. The branch inventory contains only `main` and its remote-tracking references. The accepted implementation above remains immutable; final archival documentation is validated through its own main workflows.
