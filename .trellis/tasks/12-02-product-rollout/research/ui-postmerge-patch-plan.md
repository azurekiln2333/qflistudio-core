# Superseding UI patch plan — C1–C5 and assigned legacy messages

## Authority, scope and ownership

- Source pin: `acf0720a4b75f2b27ce800b0f7259be0ae68f0c6` (integrated main). Exact `git show`/`git grep` inspection confirms the old strings/callers below. No Git mutation, product execution or source edit was performed.
- This replaces the earlier narrow plan and its bundled-only, unconditional-cache and device-provided-phone wording. Authority: approved Next `E:/MyNewProjects/Temp/qflistudio-next-readme-20261202/.trellis/tasks/12-02-next-product-rollout/research/ui-copy-audit.md`, C1–C5 and root's legacy-candidate assignment.
- Formal handoff returns source/policy/workflow ownership to root `w6A:p1`; source implementation still waits for root's worktree assignment. This worker owns this research file only. The separate cross-app contract freeze remains a different gate.
- **Excluded:** C6–C12, T1–T3 and the unused Netrix local-address resource. Do not edit Agent initialization, host-session/model-list errors, GitHub status errors, terminal/connect diagnostics, JWT/TLS/port results, or their files. Root integrates shared-localization additions with those owners; no overlapping getter names are required by this plan.

## Existing Studio localization APIs: exact pairs

Use existing `StudioLocalizations` in `lib/i18n/studio_localizations.dart` (`_pick`/`_text`, locales zh-CN/zh-TW/en). Keep getter names and locale resolution. Each old string below exists at the source pin.

| ID / API / locale / line | Exact current text → exact new text |
| --- | --- |
| C1 `cacheSnapshotHint`, CN `:195` | `显示上次完整缓存，不代表云端最新状态` → `显示上次完整缓存` |
| C1 same, TW `:196` | `顯示上次完整快取，不代表雲端最新狀態` → `顯示上次完整快取` |
| C1 same, EN `:197` | `Last complete cache, not a guarantee of current remote contents` → `Showing the last complete cache.` |
| C2 `savedExamplesUnavailable`, CN `:399` | `已保存的示例暂时无法读取，正在显示内置示例。` → `已保存的示例读取失败。显示已载入的示例。` |
| C2 same, TW `:522` | `已儲存的範例暫時無法讀取，正在顯示內建範例。` → `已儲存的範例讀取失敗。顯示已載入的範例。` |
| C2 same, EN `:645-646` | `Saved examples are unavailable. Showing bundled examples.` → `Saved examples could not be loaded. Showing loaded examples.` |
| C3 `refreshProjectsFailed`, CN `:468` | `暂时无法刷新项目列表，请重试` → `项目列表刷新失败，请重试` |
| C3 same, TW `:591` | `暫時無法更新專案清單，請重試` → `專案清單更新失敗，請重試` |
| C3 same, EN `:724` | `Unable to refresh projects. Please try again.` → `Project refresh failed. Try again.` |
| Legacy `shareUnsupportedTitle`, CN `:154` | `系统暂不支持文件分享` → `系统文件分享不可用` |
| Legacy same, TW `:154` | `系統暫不支援檔案分享` → `系統檔案分享無法使用` |
| Legacy same, EN `:154` | `File sharing is unavailable` → **unchanged** |

- **C1 caller change:** in `_CloudCacheSummary`, `lib/widgets/project_card.dart:519-525`, replace the unconditional hint list item with `if (status.cachedAt != null) l10n.cacheSnapshotHint,`. Keep phase label, details, error and existing time/count/bytes/progress fields. Do not substitute `phase == cached`, fileCount > 0, current clock, or successful-download assumptions for the timestamp guard.
- `CloudCacheStatus.cachedAt` is nullable (`lib/models/cloud_project.dart:98-116`). Caching/failure can retain the previous timestamp (`lib/services/cloud_cache_service.dart:184-201,288-295`), so the hint is valid there when present. A missing timestamp is not an empty completed snapshot; an actual zero-file snapshot with a timestamp still qualifies.
- **C2 caller unchanged:** `lib/pages/local_content_pages.dart:204,234,452-455,886-896,921-925` reports `FileSystemException` and renders `store.items ?? bundled`. `ExampleCodeStore.items` merges defaults/custom (`:32-38`), seeds before I/O (`:47-50`), and applies custom records before migration persistence (`:82-84`). Keep those records and loaded catalog; never say “bundled only” or delete saved content.
- **C3 caller unchanged:** `lib/pages/home_page.dart:1473-1477` selects the generic message only for non-`ApiException`; retain `cloudRefreshFailed(error.message)`, mounted/account guards and retry behavior. No timestamp, network-cause or complete-project claim is available.
- **Share callers unchanged:** `lib/pages/home_page.dart:1677-1678` and `lib/editor/editor_page.dart:4698-4699`. Keep `shareUnsupportedMessage` and `projectShareHandedOff`: prepared ZIP, save fallback and source preservation are factual, while native handoff is not recipient delivery.

## New Studio localization APIs for existing hard-coded messages

These are proposed new APIs, not pre-existing keys. Add inline `_pick` getters/methods to the same class, with parameters interpolated identically in CN/TW/EN; do not add locale resources or dependencies. Definitions below reserve only this assignment's names.

| API and old source literal | CN / TW / EN exact new values |
| --- | --- |
| C4 `huaweiAccountPhoneLabel`; `login_page.dart:281` old `设备展示号码（仅供参考）` | `华为账号手机号` / `華為帳號手機號碼` / `Huawei account phone number` |
| C5 `backupDirectoryPathUnavailable`; `settings_page.dart:446` old `暂时无法读取目录` | `未取得备份目录路径` / `未取得備份目錄路徑` / `Backup directory path unavailable.` |
| C5 `backupDirectoryPathLoading`; same branch `:447` old `正在读取…` | `正在读取…` / `正在讀取…` / `Reading…` |
| Legacy `externalFolderReadFailed(String name)`; `file_explorer.dart:875` old `外部文件夹暂时读不到：${p.basename(path)}` | `无法读取外部文件夹：$name` / `無法讀取外部資料夾：$name` / `Could not read external folder: $name` |
| Legacy `localAnalysisFailed(String reason)`; `editor_analysis_controller.dart:239` old `本地检查暂时不可用：$error` | `本地检查失败：$reason` / `本機檢查失敗：$reason` / `Local analysis failed: $reason` |
| Legacy `agentStatusUnknown`; `herdr_status.dart:35` old `Herdr 无法确认该 agent 的状态，不代表已完成` | `Agent 状态：未知` / `Agent 狀態：未知` / `Agent status: unknown.` |

### Exact call-site wiring and state boundaries

- C4: import Studio localizations into `lib/pages/auth/login_page.dart`; replace only `Text`'s label at `:280-286` with `StudioLocalizations.of(context).huaweiAccountPhoneLabel`. Keep `_loadAnonymousPhone`/`getAnonymousPhone` (`:61-85`), masking (`:89-101`), missing value/error branches and login binding. A status string can be returned by `_maskPhone`; do not claim SIM ownership, verified binding or full-number disclosure.
- C5: import Studio localizations into `lib/pages/settings_page.dart`. Keep `snapshot.data ?? (done ? unavailable : loading)` at `:437-447`, substituting the two getters. `_backupPath` (`:830-833`) returns a joined path only if `AppPaths.storageDirectory()` resolves a base. No-path is not directory deletion, missing backups or transient filesystem failure.
- External folder: at `_showListingFailure`, use `StudioLocalizations.of(context).externalFolderReadFailed(p.basename(path))`; its import already exists. Preserve basename, once-per-failure notification (`:869-882`), retained nodes and generation/mounted checks at `:923-943`. Do not change the different filesystem/native error behavior.
- Local analysis: keep the controller context-free. Add optional `String Function(Object error)? formatFailure` to `EditorAnalysisController`; only its existing catch at `:236-241` uses it, defaulting to the direct CN `本地检查失败：$error`. In `EditorPage`'s existing constructor call (`:523-526`), supply `(error) => StudioLocalizations.of(context).localAnalysisFailed(error.toString())`. Resolve localizations inside that later failure callback, not during `initState`. `_current` rejects disposed/stale requests before invocation.
- This optional formatter leaves existing controller callers valid. Keep raw `$error` detail and `unavailableReason` semantics across Problems (`editor_problems_bar.dart:6-13,54,92,130`), Output (`editor_page.dart:3236-3256`) and workbench tooltip (`:6007-6024`). Do not localize by parsing an error prefix or turn a failed check into “zero problems”. Existing timeout/provider-missing/snapshot-limit messages and one-in-flight bound stay unchanged.
- Herdr: `herdrStatusHint` is an inactive helper (exact symbol search finds its definition only). Add optional named `StudioLocalizations? labels` without breaking positional callers; use `(labels ?? const StudioLocalizations(Locale('zh', 'CN'))).agentStatusUnknown` only for the unknown arm. Keep active chips' existing `herdrStatusLabel`, icons/colors and all other arms. Do not invent a call site or claim the server omitted a field.

## Smallest implementation files and non-conflict map

- Eight source files: `lib/i18n/studio_localizations.dart`, `lib/widgets/project_card.dart`, `lib/pages/auth/login_page.dart`, `lib/pages/settings_page.dart`, `lib/editor/file_explorer.dart`, `lib/editor/editor_analysis_controller.dart`, `lib/editor/editor_page.dart`, `lib/remote_control/widgets/herdr_status.dart`.
- Two existing test files: `test/project_card_cloud_actions_test.dart` for C1's new state branch; `test/home_search_archive_test.dart` for its two existing title literals. No string-table test or new test file.
- No assigned path changed between merge parent `b3e5c3f35d985647e281d65bc3474e9ea4e084f7` and `acf0720` (`git diff --name-only <parent> <target> -- <listed paths>`). Earlier PR overlap in `workbench_agent_pane.dart` belongs to C8 and is excluded here.
- Only `lib/i18n/studio_localizations.dart` is expected to be shared with C6–C12/T1–T3 workers; root must serialize/merge its distinct getter additions. This report does not authorize another writer or any edit to their caller files. No AGENTS/workflow, canonical documentation or cross-app contract edit is included.

## Meaningful existing-widget verification plan (GitHub-hosted only)

1. In `test/project_card_cloud_actions_test.dart:48-92`, expand the existing cache-state fixture across timestamp absent/present for all four phases. Select the Tooltip ancestor of `ValueKey('cloud-cache-status')`, not the card/path tooltip. Assert its message contains `l10n.cacheSnapshotHint` iff `status.cachedAt != null`; assert `cloud-cache-time` has the same condition. Derive expected localized text from the getter: this tests branch truth, not duplicated translations.
2. For no timestamp, retain the phase/error/status details but no complete-snapshot hint or time. For a timestamp and zero files, retain the hint/time (a complete empty snapshot). For caching/failed with an older timestamp, retain it without calling live progress complete. Keep current `2 / 8`, `1.0 KiB`, timestamp, progress `0.25`, all four status and no-exception checks. Use explicit pumps rather than `pumpAndSettle` when progress is indeterminate.
3. Update `test/home_search_archive_test.dart:275,305` literal `系统暂不支持文件分享` → `系统文件分享不可用`. Preserve exact retained ZIP bytes, no false handoff success, cancellation, source and project-registration assertions (`:260-315`).
4. Retain `test/content_code_import_test.dart:909-936` loaded-catalog/snackbar behavior; it references the getter and needs no literal edit. Retain `test/editor_analysis_test.dart:215-245` timeout/unavailable/error-reason/clean separation and `test/external_explorer_listing_failure_test.dart:154-187` node retention, single notification, recovery and repeat failure. Existing archive MIME/unsupported/real-error cases stay intact.
5. Root runs complete PR gates on the implementation SHA. No local formatter/analyzer/test or cloud dispatch was run for this plan. Preserve tutorial/runtime/security facts, cache/source integrity and transport-delivery uncertainty. Stop here until root supplies an implementation worktree.
