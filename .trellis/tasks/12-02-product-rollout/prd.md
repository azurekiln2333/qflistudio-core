# Core product rollout

QFLIStudio Core provides the editor shared by QFLIStudio applications. This task covers sections 0, 1 and 5 of the approved Next rollout PRD. Core ships as a library. Application packaging and signing belong to the application and release repositories.

## Handoff and evidence

Core owns its policy, workflows, source, Git operations and historical branch retirement. Next merged PR #1 at `acf0720a4b75f2b27ce800b0f7259be0ae68f0c6` and returned the canonical checkout at that commit. Its second parent is the complete feature head `cd2a2d32d031ef664a4d2003cb096fe7cf149c3e`. The feature refs are retired and the detached worktree is registered under `E:/MyNewProjects/Temp/ARecyclerBin/qflistudio-core-agent-conversation-ui-20261202`. Next owns its application pins.

The seven Core jobs and both consumer jobs passed on PR #1 (46788671094, 46788671089) and on the merge (46793028408, 46793028602). Earlier planning and migration revisions have their own evidence in Git history. Validate the rollout revision separately.

## Requirements and acceptance

| ID | Requirement | Evidence for acceptance |
| --- | --- | --- |
| R1 | Keep repository instructions usable from a fresh clone. Add the section 5.6 README rule to the collaboration section. Distinguish local port exhaustion from model rate limits. | Instructions cover per-change commits/pushes, PR checks, single-main retirement, worktree recycling, Git Bash slash commands and Pi recovery. |
| R2 | Preserve the existing tracked Trellis 0.6.17 policies, adapters, scripts and research. | Tracked and ignored files match the provenance review in `research/trellis-ci.md`. |
| R3 | Apply the section 1.3 audit below in Simplified Chinese, Taiwan Traditional Chinese and English. | Each surface reports the state available at its caller. Existing failure details, observable behavior and technical limits survive. Verify data-dependent cases through the hosted suite. |
| R4 | Preserve both PR-to-main workflows and changed-Dart formatting. | PR #1 delivered seven Core and two consumer jobs with PR and main triggers. Confirm both workflows on the rollout PR. |
| R5 | Deliver `README.md`, `docs/README.zh-CN.md`, `docs/README.zh-TW.md` and `docs/development.md`. | All three user documents use QFLIStudio Core, the prescribed language links, matching features and applications, and the usable path dependency example. Each has 40–100 lines. The development guide retains the old developer information. Each file has its own commit. |
| R6 | Preserve the two unique historical histories and retire all non-main branch refs. | Verify remote archive tags against the tips for `ci/mobile-diag` and `wsui/integration` before removing those branches. Refresh ancestry for the ten contained refs. Preserve worktrees per repository policy. |
| R7 | Validate the final revision on GitHub. | Clean local main equals live main, only main branch heads remain, open PR list is empty, both workflows and all their jobs succeed on the final SHA. Record the run IDs. |

## Section 1.3 UI acceptance

These rows incorporate the Next UI audit and supersede the preliminary wording in `research/ui-copy.md`. The Core reports trace the findings to the merged source: [cache, content and account](research/ui-postmerge-patch-plan.md), [agent and service diagnostics](research/agent-copy-implementation.md), and [tool results](research/tool-copy-implementation.md). Next owns the native sibling-app probe.

| Group | Required observation |
| --- | --- |
| C1 Cache | Show the last-complete-cache hint only when `cachedAt` exists. Keep phase, progress, count, bytes, time and error. A completed empty snapshot is valid. |
| C2 Saved examples | Report the read failure and show already loaded examples. These may include custom records. Preserve the store and the visible catalog. |
| C3 Projects | Report refresh failure and offer retry. API failures keep their own reason. |
| C4 Account | Label the masked value as the Huawei account phone number. Preserve missing/loading/error states. |
| C5 Backup | Show the resolved path, the pending label, or the absence of a resolved path. |
| C6 Agent | Report runtime load failure. Preserve the optional retry action. |
| C7 Sessions | Distinguish a session-list read error from unavailable session management on the current host. |
| C8 Models | Distinguish loading, empty, read failure and sign-in required. Show the retained model ID when selected. A null selection uses settings. Keep outgoing model IDs and reasoning effort. |
| C9 Missing entries | Identify the missing Agent, Herdr pane or session. Retain existing returned details. Only offer actions supported by the current surface. |
| C10 System shell | Keep the executable and process-start error. Offer the sandbox terminal. |
| C11 Connection | Report the TCP connection failure and suggest checking the server address, port and network. Keep safe details and the separate certificate-date branch. |
| C12 GitHub | Report the actual HTTP server-error status. Keep authentication, permission, missing-resource and rate-limit distinctions. |
| T1 JWT | State that header and payload were decoded and the signature was not checked. Preserve the branch for an empty signature segment. |
| T2 TLS | State that inspection accepts certificates that fail validation. Keep certificate fields on both existing surfaces. |
| T3 Port table | Show the matched port and service as a local reference entry. Keep the missing-entry branch. |

Also retain the earlier bounded edits for unavailable file sharing, external-folder read errors, unavailable local analysis, the Netrix local-address resource and the unused Herdr unknown-status label. Preserve ZIP/source files, analysis reasons, tutorial facts, size and binary restrictions, uncertain delivery and installation, and backup integrity.

## Dependencies and review

Reviewed baseline and workflow evidence are complete. Research and execution use separate stages. The queued cross-app toolchain task covers the shared OHOS receiver, capabilities and Dart caller API after Next announces the contract freeze. Its preflight records the Dart owner's platform-specific input. No cross-app implementation is part of this rollout.
