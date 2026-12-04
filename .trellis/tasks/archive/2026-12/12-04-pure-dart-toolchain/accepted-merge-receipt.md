# Accepted standalone Dart distribution

Pin the exporter and source checkout to `78ce55729e0c09fc64262703ebf6e666d54e9b84`.
PR 7 merged at `2026-12-04T14:02:22Z`. Its parents are main
`d45a0415cc66f6a1a6b455c81235efbbeb464103` and reviewed PR source
`3c5a9d1d9fa6b7999e1ba96980e8b457d1eecefd`. The exporter at
`tool/interop/sync_dart_toolchain.py` is blob `5b336a38e1d527c4856d8f0a52278bd179649962`.

| Exact main push, attempt 1 | Run | Successful jobs |
| --- | --- | --- |
| `core-dart-toolchain-check` | `47349729113` | Portable consumer `145098669684` |
| `core-check` | `47349729105` | Check `145098670258`, contract `145098670056`, ArkTS `145098669601`, canonical `145098670101`, legacy `145098670776`, relocated `145098670227`, missing root `145098670212`, invalid root `145098669992`, screenshots `145098670091` |
| `core-consumer-check` | `47349728985` | Official `145098669704` and OHOS `145098670283` |

All 12 check runs identify the actual merge SHA. The contract job passed 39
generation/sync tests (including eleven exporter tests) and 152 receiver tests.
The portable job verified Flutter 3.50.1 framework
`ae9b586f34a8443573f82ef57c3bf914a908cbf7` and the bundled Dart 3.14.0 SDK
archive marker `fa8c1270c374c1346931583a17c3b7f278d3822d`. It used the SDK's
standalone executable on Linux x64, resolved a sibling path dependency, reported
two clean analyses and passed 74 tests. The compiled public-barrel executable
reported `directNoteOptions: passed` and `events: 2`. Its 24 Note cases cover
one valid direct-preview request and 23 rejections. The post-AOT package check
matched the merge SHA.

| Evidence | SHA-256 |
| --- | --- |
| Main `CORE-DART-SOURCE-MANIFEST.json` | `b3f9ddc32d9c685fa42927551ee984f04d0e9518a3e689976461b8997b5fc2b8` |
| Main portable evidence archive `15849687101` (8,344 bytes) | `ce03f9c161adda50dd76b9f52b769622bd6da529b022a4d553052b35af34f420` |

The PR checks also passed in attempt 1. Core `47345665957` passed 9/9,
consumer `47345665819` passed 2/2, and portable `47345666832`, job
`145084570940`, passed on synthetic checkout `c87cff4e8fbd7373ba3c2c487566c8333962a59d`.
Its manifest digest was `0e37b5d2d3a6f9d6ecf1a931fc4f04e485d86d42679bf354ac2bb1966e220ecc`.

## Source map and consumer boundary

The seven production files retain the Git blobs accepted in S3 at
`97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`. Paths are relative to `lib/interop/`.

| Source | Blob |
| --- | --- |
| `toolchain_protocol.dart` | `c5114340e56fba55cbc49e916b4769a8f2cf93c2` |
| `interop_jsonl.dart` | `19515652d62dd1005c841b81f34cf0f6e50b20fc` |
| `src/strict_json.dart` | `bc17682b71e143083800ae02248c95fa6dc1853d` |
| `interop_capabilities.dart` | `67825f688f1d397e3a4e37a4b9b5fd81dc066c43` |
| `src/capability_canonical_json.dart` | `2ae8515f1aa56edda642143bd86485f7c5c159ac` |
| `toolchain_catalog.dart` | `51ef4762d400a24e604369c9a40c5dd8c85f7cbd` |
| `src/toolchain_products.g.dart` | `b878d625a8aeef53840cda5690c49e3f5d6236ae` |

The normal package import is `package:qfli_toolchain/qfli_toolchain.dart`.
It exposes the four public modules and `StrictJsonNull`. Note owns actual
driver integration, product option policy, rendering, UID and package identity
evidence. OHOS input grant release and correlated terminal delivery require
separate route evidence and Next owner review. No availability or signing
decision follows from the standalone Linux verification.

Core handed the accepted pin to Note and retired the merged feature branch.
The detached feature worktree was moved intact to the recycler at reviewed
source `3c5a9d1d9fa6b7999e1ba96980e8b457d1eecefd` with 1,582 tracked entries
and one ignored session file preserved.
