# Bounded UI/localization copy audit

## Conclusion and ownership

The three confirmed messages can be made factual without changing behavior. The implementation source is **`lib/i18n/studio_localizations.dart`**, not `lib/l10n/studio_localizations.dart`. The smallest implementation patch touches that source and the two literal assertions in `test/home_search_archive_test.dart`; explicit three-locale copy regression coverage adds one test file.

This is planning research for `.trellis/tasks/12-02-product-rollout`. Sole worker-owned output: this report. No implementation, task activation, Git mutation, sibling-repository edit, Core pin update, or local product validation was performed. The JSON coordinator confirmed no JSON Core edit or pin update is needed. The root coordinator owns commits, pushes, PRs and hosted validation.

- Inspection date: 2026-12-02.
- Observed source HEAD: `285747a00c2b3e4b7b15f54c417bb4aeb20e5501` (`git rev-parse HEAD`). Line references below describe the inspected working-tree source at that point; recheck before applying in the shared workspace.
- Read: task `prd.md`, `design.md`, `implement.md`; `.trellis/workflow.md`; frontend index, quality, component, offline-content and project-transfer specs; `.trellis/spec/guides/cloud-only-verification.md`.
- Evidence is text inspection only. No test result or platform acceptance is claimed. No connection or HTTP 429 error was observed during this retry.

## 1. Exact required old/new pairs

Studio supports `zh-CN`, `zh-TW` and `en` (`lib/i18n/studio_localizations.dart:11-15`). `_text` selects the dictionaries and `_pick` selects the inline variants (`:35-42`, `:200-204`). Cover both Chinese variants; the existing English strings already state the observed state directly and should remain unchanged.

### `savedExamplesUnavailable`

| Locale / source | Exact old | Exact new |
| --- | --- | --- |
| zh-CN, `lib/i18n/studio_localizations.dart:399` | `已保存的示例暂时无法读取，正在显示内置示例。` | `已保存的示例无法读取，正在显示内置示例。` |
| zh-TW, `lib/i18n/studio_localizations.dart:522` | `已儲存的範例暫時無法讀取，正在顯示內建範例。` | `已儲存的範例無法讀取，正在顯示內建範例。` |
| en, `lib/i18n/studio_localizations.dart:645-646` | `Saved examples are unavailable. Showing bundled examples.` | **Unchanged:** `Saved examples are unavailable. Showing bundled examples.` |

**Caller and state evidence:**

- Getter: `lib/i18n/studio_localizations.dart:248`.
- `_loadExampleCatalog` loads bundled examples first, then catches `FileSystemException` from saved-store loading and marks `savedUnavailable` (`lib/pages/local_content_pages.dart:873-896`). It does not determine when the failure will end.
- The catalog's saved-unavailable result reaches the shared snackbar from both catalog consumers (`lib/pages/local_content_pages.dart:204`, `:234`, `:452-455`); `_showSavedExamplesUnavailable` renders this getter at `:921-925`.
- `ExampleCodeStore.load` seeds defaults before reading storage (`lib/services/example_code_store.dart:41-50`); `items` overlays saved records on those defaults (`:32-38`). Retain the bundled-content statement, but do not expand it to “all saved content was removed”, “the saved file is corrupt”, or “only bundled examples exist”: those claims are not established by the caught error.

**Existing test:** `test/content_code_import_test.dart:909-936`, `unreadable saved examples retain the bundled catalog`. It waits for the bundled example, rejects the missing-catalog message and asserts the localized snackbar through `_l10n(tester).savedExamplesUnavailable`. No literal replacement is required there; keep its behavioral assertions.

### `refreshProjectsFailed`

| Locale / source | Exact old | Exact new |
| --- | --- | --- |
| zh-CN, `lib/i18n/studio_localizations.dart:468` | `暂时无法刷新项目列表，请重试` | `无法刷新项目列表，请重试` |
| zh-TW, `lib/i18n/studio_localizations.dart:591` | `暫時無法更新專案清單，請重試` | `無法更新專案清單，請重試` |
| en, `lib/i18n/studio_localizations.dart:724` | `Unable to refresh projects. Please try again.` | **Unchanged:** `Unable to refresh projects. Please try again.` |

**Caller and state evidence:**

- Getter: `lib/i18n/studio_localizations.dart:335`.
- `lib/pages/home_page.dart:1453-1481`, `_reloadProjects`: refreshes the local store, then eligible cloud scopes; catches errors only while mounted and in the captured account generation. A non-`ApiException` selects this getter at `:1477`.
- `ApiException` instead uses `cloudRefreshFailed(error.message)` (`:1473-1476`). Do not replace this separate message or discard the server-provided reason.
- The branch establishes a failed refresh, not a transient condition, network cause, successful fallback, or guaranteed successful retry. Keep the existing retry instruction without promising recovery.

**Test gap:** the bounded searches found no direct literal/getter assertion for this generic Home refresh message. Add exact locale assertions as described below; a future Home error-path widget test should inject a non-`ApiException` into refresh and retain the separate API-error branch and mounted/account guards.

### `shareUnsupportedTitle`

| Locale / source | Exact old | Exact new |
| --- | --- | --- |
| zh-CN, `lib/i18n/studio_localizations.dart:153-154` | `系统暂不支持文件分享` | `系统文件分享不可用` |
| zh-TW, same `_pick` | `系統暫不支援檔案分享` | `系統檔案分享無法使用` |
| en, same `_pick` | `File sharing is unavailable` | **Unchanged:** `File sharing is unavailable` |

**All localized UI callers found:**

- Home `_shareProject`: unsupported-result dialog title/body at `lib/pages/home_page.dart:1677-1678`; the shared-result branch is handled separately at `:1668-1670`.
- Editor `_shareArchiveEntry`: unsupported-result dialog title/body at `lib/editor/editor_page.dart:4698-4699`.
- Both use the same localized getters, so no caller source edit is needed.

**Why “unavailable”, not a permanent platform verdict:** `ShareService.shareFile` returns false for native false/null, `MissingPluginException`, and `PlatformException` codes `UNSUPPORTED` or `SHARE_UNAVAILABLE`; other native failures remain errors (`lib/services/share_service.dart:12-31`). `ArchiveShareService` maps the boolean to `ArchiveShareStatus` only after preparing the ZIP (`lib/services/archive_share_service.dart:112-134`). These paths do not establish either future availability or permanent OS incapability.

**Matching test replacements (required):**

| Source | Exact old literal | Exact new literal |
| --- | --- | --- |
| `test/home_search_archive_test.dart:275` | `系统暂不支持文件分享` | `系统文件分享不可用` |
| `test/home_search_archive_test.dart:305` | `系统暂不支持文件分享` | `系统文件分享不可用` |

Preserve the two tests' existing contracts:

- `R5 unsupported sharing offers saving the exact retained ZIP` (`:260-288`): no handoff-success message; saved bytes equal the prepared ZIP; prepared ZIP and source file remain.
- `R5 dismissing unsupported share keeps source and ZIP` (`:290-315`): cancel does not invoke saving; prepared ZIP, source and project registration remain.

## 2. Share fallback and factual limitations to retain

Do **not** change `shareUnsupportedMessage` (`lib/i18n/studio_localizations.dart:155-159`):

| Locale | Exact existing text to retain |
| --- | --- |
| zh-CN | `ZIP 已准备好。可以将其保存到文件，不会删除源项目。` |
| zh-TW | `ZIP 已準備好。可以將其儲存至檔案，不會刪除來源專案。` |
| en | `The ZIP is ready. Save it to a file instead. The source project will not be deleted.` |

Keep ZIP readiness, the save alternative, source preservation and cancellation behavior. Keep `projectShareHandedOff` (`:146-150`): native acceptance means handoff, not recipient delivery. `test/archive_share_test.dart:130-188` covers retained archives and unsupported status; `:344-351` covers real native failures remaining errors. These are regression targets, not proof of a real device share sheet.

Also retain true content/runtime/security limits rather than deleting negative words mechanically:

- Missing/unreadable tutorial and example messages (`lib/i18n/studio_localizations.dart:397-398`, `:520-521`, `:643-644`) are factual errors, not hedges. No tutorial-content edit is proposed.
- The 2 MB/binary-file restrictions (`lib/editor/editor_controller.dart:73-83`, `:320-331`), grammar limitations (`lib/pages/highlight_settings_page.dart:246`) and provider-unavailable analysis states are not removed or converted into support claims.
- JWT decoding is not signature validation (`lib/tools/ported/netrix_registry.dart:1095`; matching assertion `test/ported_tools_test.dart:358`); accepting an invalid TLS certificate for inspection is not trust (`lib/tools/ported/netrix_registry.dart:1247`); common-port reference data is not observed target behavior (`:1280`). These facts must survive copy work.

## 3. One already-inspected optional coverage rewrite

This is a separate, same-file candidate, **not required for the minimal three-key patch**. `cacheSnapshotHint` uses a disclaimer where a positive coverage label is sufficient:

| Locale / source | Exact old | Exact new |
| --- | --- | --- |
| zh-CN, `lib/i18n/studio_localizations.dart:195` | `显示上次完整缓存，不代表云端最新状态` | `显示上次完整缓存` |
| zh-TW, `:196` | `顯示上次完整快取，不代表雲端最新狀態` | `顯示上次完整快取` |
| en, `:197` | `Last complete cache, not a guarantee of current remote contents` | `Last complete cache` |

**Evidence and boundary:** `_CloudCacheSummary` uses this hint in a tooltip (`lib/widgets/project_card.dart:519-525`). Its separate `cachedAt` label is derived from the last manifest (`:511-518`, `:539-548`); cache updates preserve prior snapshot timestamps while caching or after failure (`lib/services/cloud_cache_service.dart:184-201`, `:288-295`). The new wording retains the scope **last complete cache**. Do not replace it with “current”, “latest remote”, or an invented date. Do not describe live download progress as already part of the complete snapshot.

**If accepted:** include this exact three-locale tuple in the copy tests. Extend `test/project_card_cloud_actions_test.dart:46-93` to inspect the tooltip's last-complete-cache scope while keeping all four phases, file/byte progress, timestamp and no-exception assertions. The existing test does not assert the hint itself.

## 4. Smallest implementation file list and test plan

### Required source/literal patch: two existing files

1. `lib/i18n/studio_localizations.dart` — six required Chinese string replacements across three getters; keep all three English values unchanged. The optional cache rewrite adds three values in this same file only if selected.
2. `test/home_search_archive_test.dart` — update the two unsupported-title literals above; preserve all ZIP/source/cancellation assertions.

### Explicit copy regression coverage: one new file

3. Proposed `test/studio_localizations_test.dart` — small table-driven tests using `StudioLocalizations(const Locale(...))`, with **independent exact expected strings** for all three supported locales and all three required getters. Assert the unchanged English values too. Do not derive expected strings from the getter itself, and do not use a repository-wide forbidden-word test: that would reject legitimate technical limits and tutorial facts. Include the three optional cache values only if that candidate is selected.

This is the smallest recommended source-plus-regression set: **three files**, without changing Home, Editor, services, public API, locale resolution, fixtures, package dependencies or pins. `test/content_code_import_test.dart` and `test/archive_share_test.dart` remain required regression targets, not required edits.

### Hosted validation targets (not executed by this worker)

- New exact-copy tests: zh-CN / zh-TW / en, including preserved fallback body and handoff semantics if asserted there.
- `test/home_search_archive_test.dart`: supported handoff, unsupported save, unsupported cancel, exact retained ZIP bytes and source preservation.
- `test/content_code_import_test.dart`: unreadable saved examples still display the bundled catalog and the localized snackbar, without a missing-catalog error.
- `test/archive_share_test.dart`: unsupported versus native error distinction and retained ZIP behavior.
- If accepting the cache candidate: `test/project_card_cloud_actions_test.dart` with an added tooltip assertion and `test/cloud_cache_service_test.dart` for unchanged snapshot behavior.
- New Home generic-refresh error-path coverage is useful beyond the exact-copy table, but is not claimed to exist or run. Inject a non-API failure, assert the generic localized error, preserve the API-error reason path, and verify successful retry remains possible without a success promise in the message.
- Run the full `core-check` formatter/analyzer/test gates and `core-consumer-check` on the final PR SHA. Their inspected commands are in `.github/workflows/core-check.yml:65-84` and `.github/workflows/core-consumer-check.yml:106-111`; all run on GitHub-hosted runners. No corresponding commands may run locally.
- At the inspected revision both workflow headers expose `push` and `workflow_dispatch`, not `pull_request` (`core-check.yml:3-6`, `core-consumer-check.yml:3-6`). The CI-policy owner/coordinator must supply the approved PR triggers before relying on the PR gate; this worker does not edit workflow ownership.
- The coordinator must record the immutable candidate SHA, run IDs and terminal job conclusions. No new CI run was requested or inspected for this research-only report; baseline run IDs from the PRD do not validate future copy edits.

## 5. Audit boundary / handoff

Broad scanning stopped on coordinator instruction. This report is not a claim that all Core copy is now compliant. Already-seen Chinese-only errors in settings, external folders, analysis and Agent surfaces, and the separate Netrix catalog, are outside the three-key minimal patch. No implementation decision or new localization architecture is proposed for those surfaces here.

Apply the bounded pairs through a root-owned implementation branch and PR after task activation. Recheck the listed files for concurrent edits, stage only coordinator-owned changes, and retain truthful limitations. Research-file publication and all Git writes belong to the root coordinator.

## Appendix — coordinator decisions and already-seen candidates

**Final coordinator decisions supersede the optional/new-test recommendations above:** include all three `cacheSnapshotHint` coverage replacements in section 3. Do **not** create `test/studio_localizations_test.dart` or tests that mirror this reversible copy change. The minimal approved edit set is **two existing files**: `lib/i18n/studio_localizations.dart` and `test/home_search_archive_test.dart`. Retain/update meaningful existing widget assertions only, including ZIP bytes, source preservation, cancellation, bundled fallback and cache phase/progress/timestamp behavior.

The following is a short handoff of evidence already collected before scanning stopped, not an expansion of the approved patch. No new source inspection was performed for this appendix.

| Disposition | Previously inspected location | Exact existing text |
| --- | --- | --- |
| Eligible: remove unsupported duration claim | `lib/pages/settings_page.dart:446` | `暂时无法读取目录` |
| Eligible: report read failure without predicting recovery | `lib/editor/file_explorer.dart:875` | `外部文件夹暂时读不到：${p.basename(path)}` |
| Eligible wording only: preserve unavailable reason and never report a clean check | `lib/editor/editor_analysis_controller.dart:239` | `本地检查暂时不可用：$error` |
| Eligible: runtime-resolution error alone establishes neither duration nor a network cause | `lib/editor/agent/agent_dock.dart:306` | `Agent 暂时不可用，请检查网络后重试。` |
| Eligible catalog wording; no live caller found in the bounded lookup | `lib/tools/ported/netrix_localizations.dart:249`, `:656` | `暂时无法读取本机地址` / `暫時無法讀取本機位址` |
| Eligible: 5xx response does not establish recovery timing | `lib/github/github_api.dart:325` | `GitHub 服务暂时不可用，请稍后重试。` |
| Eligible: direct session-list failure wording | `lib/harness/ui/hub_session_list.dart:414` | `会话列表暂时取不到，稍后刷新。` |
| Eligible: direct model-list failure wording; preserve the actual default-model fallback separately | `lib/shell/workbench_agent_pane.dart:254` | `模型列表暂时取不到，稍后重试。` |
| Factual keep: editor action, not an availability disclaimer | `lib/editor/editor_page.dart:3805` | `暂时收起编辑器` |
| Factual keep: preserve the real size/binary restrictions | `lib/editor/editor_controller.dart:73`, `:81`, `:320`, `:329`; `:83`, `:331` | `文件超过 2 MB，暂不支持在编辑器中打开` / `暂不支持打开二进制文件` |
| Factual keep: decoding does not verify a signature | `lib/tools/ported/netrix_registry.dart:1095` | `仅解码，不代表签名有效。` |

Any follow-up wording changes require their own caller/state review by the coordinator; this appendix authorizes no product edit. Research is finalized; root owns publication.

## Final planning disposition after coordinator caller review

The coordinator reviewed the additional caller branches on 2026-12-02. The rollout plan includes the four Studio keys above plus the following existing UI messages; this replaces the earlier two-file minimum as the final planned boundary. Implementation still awaits the task's final planning review and PR #1 integration. No new locale architecture or tests that only mirror strings are planned.

| Source | Planned text | Observed condition retained |
| --- | --- | --- |
| `lib/pages/settings_page.dart:446` | `无法读取目录` | Directory future finished without a usable value. |
| `lib/editor/file_explorer.dart:875` | `无法读取外部文件夹：${p.basename(path)}` | Failed external listing; preserve basename and once-per-failure notification. |
| `lib/editor/editor_analysis_controller.dart:239` | `本地检查不可用：$error` | Analysis error; preserve its reason and unavailable state. |
| `lib/editor/agent/agent_dock.dart:306` | `Agent 不可用，请重试。` | Runtime resolution failed; no evidence establishes a network cause. |
| `lib/tools/ported/netrix_localizations.dart:249,656` | `无法读取本机地址` / `無法讀取本機位址` | Read failure. Preserve already-direct English, Japanese and Korean variants. |
| `lib/github/github_api.dart:325` | `GitHub 服务不可用，请稍后重试。` | HTTP 5xx; preserve status classification and retry instruction. |
| `lib/harness/ui/hub_session_list.dart:414` | `无法读取会话列表，请刷新。` | Session-list error; retain the actual error branch. |
| `lib/shell/workbench_agent_pane.dart:254` | `无法读取模型列表，请重试。` | Models request failed; retain authentication handling and default-model fallback. |
| `lib/remote_control/widgets/herdr_status.dart:35` | `Herdr 返回的 agent 状态未知` | Unknown lifecycle status remains distinct from done. |
| `lib/pages/auth/login_page.dart:281` | `设备提供的展示号码` | The displayed masked phone comes from getAnonymousPhone; do not claim server identity verification. |

The coordinator's keyword scan also found interop installation-status uncertainty, interrupted-restore/private-directory errors, and missing OAuth configuration. Keep their factual failure/unknown conditions. Keep certificate trust, JWT signature validation, port-reference limitations, tutorial text, file-size/binary restrictions and transport-delivery uncertainty. Comments are not UI-copy targets.

PR #1 owner `w6D:p1` is actively editing feature files in a separate worktree. Recheck these paths after that PR lands; coordinate overlapping files before edits. Preserve the two existing archive-sharing test assertions with their new title and run the existing full cloud suites. Do not add a new localization-string table test.
