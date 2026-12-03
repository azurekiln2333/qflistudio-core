# Next cross-app contract amendment 1 receipt

Source receipt for the approved Core rollout task. Every object below was read from Git at immutable commit `a22773e89f6a04bfcb3006342c10da84fd1217cb` (`docs(toolchains): freeze wire and release receipt amendment`, parent `f2f40db51cc9fa2fa9e87c75f24e3921548aae82`). Sibling worktree contents are not contract evidence.

## Contract identity and supersession

Next `.trellis/tasks/12-02-cross-app-toolchains/design.md` at the amendment commit has blob `777e94c40eb613f293701019f4b1f3fee5012310` (100,041 bytes). Its top section identifies revision 1, amendment 1 as frozen after source review on 2026-12-02. The amended design explicitly supersedes changed boundaries of original freeze `8be1e97651bd7a3ebd64e1ef2018bd5328b8ee5c`: request correlation/stdin, OHOS authentication/scalars/expiry, Note preview, JSON shared-runtime scope, Python assets, and candidate/gate/promotion records in §13.2.1. The amendment commit itself is the immutable contract receipt; Core's implementation SHA is separate and follows its own passing PR.

The freeze document keeps the same path. At the old freeze and at the amendment's parent its blob was `b7383a70080e4b1b68de7a11bd3cecfbb5801691`; at the amendment it is the blob above. The amendment changes implementation contract details, not task priority or rollout order.

## Exact-object inventory

All paths are relative to `E:/MyNewProjects/QFLIProjects/qflistudio-next` and were read using Git object access at the commit above. Blob IDs and sizes are immutable-object evidence.

| Path | Blob | Bytes | Contract role |
|---|---|---:|---|
| `.trellis/tasks/12-02-cross-app-toolchains/design.md` | `777e94c40eb613f293701019f4b1f3fee5012310` | 100,041 | Frozen revision 1/amendment 1 contract; section 13.2.1 adopts release gate records. |
| `.trellis/tasks/12-02-cross-app-toolchains/implement.md` | `c19c6c191fbd4f0d30aa9beae1061631dd57080d` | 46,989 | Phase order, boundaries, owners, hosted acceptance and implementation receipt requirements. |
| `.trellis/tasks/12-02-cross-app-toolchains/research/capability-matrix.md` | `4d1e1e3dd2ca97f4f4197e0c2cd23ac024a36e9b` | 22,406 | Source-backed current capability distinctions; source review is not runtime evidence. |
| `.trellis/tasks/12-02-cross-app-toolchains/release-gate/next-gate-contract-draft.md` | `63d5e5dc721ffe712c5d24d4488fe153bf89f51d` | 39,786 | Adopted amendment-1 record shapes, candidate/gate/promotion flow and eligibility constraints. |
| `.trellis/tasks/12-02-cross-app-toolchains/release-gate/next-gate-records.schema.json` | `6a26e4ee516724c7555665e7a5e58bef126e1a20` | 28,249 | Closed provenance, runtime build, gate and promotion schema. JSON Schema is not hosted acceptance. |
| `.trellis/tasks/12-02-cross-app-toolchains/release-gate/next-gate-provenance.example.json` | `38853ba6c27db992716cf1c4040194a2939eb5c3` | 2,398 | Synthetic candidate provenance example. |
| `.trellis/tasks/12-02-cross-app-toolchains/release-gate/next-gate-receipt.example.json` | `b35fe86bcd6bbf0d86cee5231001386796fe5022` | 11,970 | Synthetic Next gate-receipt example. |
| `.trellis/tasks/12-02-cross-app-toolchains/release-gate/next-gate-promotion.example.json` | `4e4a1aed7c89ba4e292a6b443bfce19bac63b79d` | 4,536 | Synthetic post-upload promotion example. |

## Amendment contract summary

The amendment keeps the shared two-platform capability document and makes Android and OHOS profiles distinct. It clarifies Android request correlation and explicit `stdinPresent`; OHOS authenticates the system-provided caller identity before mutating warm/cold session state, binds identity and generation, and fixes grant expiry semantics. It adds Note Markdown preview ownership and safe-resource rules, specifies Python's leased assets root, and requires JSON's editor and toolchain to share the same standalone worker/runtime for advertised validation/format operations.

Section 13.2.1 adopts the release schema and a three-stage same-run/attempt candidate → Next reusable gate → promotion flow. Candidate and final APK/provenance/checksum members remain byte-identical, while archive digests may differ. Next gate records bind package and both emulator probes, generated per-candidate test plans, APK payload inventories, and authenticated writer evidence. Actual implementation pins, source mappings, verifier claims, tamper vectors and hosted gate results remain prerequisites to eligibility.

The concise Core S3 boundary remains the already reviewed shared Core work: canonical capability codec and current-platform projection; eleven-product catalog; synchronized shared OHOS receiver source/catalog; strict protocol/path/count/digest validation, authenticated queue/busy/generation/cancellation and final-callback lifecycle; Dart dispatch API and its hosted tests. Implement the exact amended `design.md` contract and keep Next-owned package discovery/supervision/preview and language-owned drivers/receivers outside Core's ownership. The amendment does not authorize guessed public API symbols; the Core owner fixes exact symbols and source receipts in its own reviewed implementation/PR evidence.

## Delivery and acceptance state

**No green S3 implementation, PR, or API acceptance receipt exists yet.** Next `implement.md` keeps S3 as the Core owner phase after the contract review/freeze handoff and requires its acceptance through hosted Core checks. The amended release contract expressly says adoption authorizes implementation but not release eligibility, synthetic examples do not establish evidence, and implementation receipts plus complete hosted gates are required before eligibility. The capability matrix is source inspection, not runtime proof. The Next sibling's current local modifications were not treated as committed evidence.

The Core product rollout remains P2 and its priority/rollout order is unchanged. Amendment 1 only supersedes the cross-app contract pin; the product rollout still precedes Core S3 implementation, and language repositories still pin the merged Core revision only after hosted validation.

## Source policy

Read Next only through immutable Git objects. No checkout changes, local tests/builds/analysis, installation, downloads, worktree changes or Git mutations were made. In Core, only this receipt and `.trellis/tasks/12-02-product-rollout/task.json` are in scope; the root agent owns staging, commit and push.
