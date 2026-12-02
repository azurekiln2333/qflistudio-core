# Research: User README rewrite and developer-note relocation

- Query: Establish verified Core facts, the three README outlines, and a lossless relocation map for developer notes.
- Scope: Internal. Read Core source/docs plus the authorized rollout PRD and writing skill; no sibling repository source inspection.
- Date: 2026-12-02

## Findings

### Required structure and writing rules

The authoritative rollout PRD section 5 requires `README.md`, `docs/README.zh-CN.md`, and `docs/README.zh-TW.md`, each 40–100 body lines. All three use `QFLIStudio Core`, the same section order, and the same facts. Core is a library, so replace application Platforms / Getting started / Privacy sections with Used by and How to use. Do not claim Core is a standalone installable application.

Read `E:/MyNewProjects/Skill/asd-ste100-skill-zh/SKILL.md` and its `references/writing-rules.md`. Use 中文-顺: active sentences, one topic per paragraph, no semicolon action chains, no marketing or empty phrases, explanation sentences at most 40 Chinese characters, and at most six sentences per paragraph. English explanations stay within 25 words per sentence. Preserve factual conditions rather than turning uncertainties into guarantees. No local writing linter was run.

Language links must be exactly:

- English: `English | [简体中文](docs/README.zh-CN.md) | [繁體中文](docs/README.zh-TW.md)`.
- Simplified: `[English](../README.md) | 简体中文 | [繁體中文](README.zh-TW.md)`.
- Traditional: `[English](../README.md) | [简体中文](README.zh-CN.md) | 繁體中文`.

Use Taiwan terms such as 程式、檔案、設定、軟體. End English with `Developer documentation: [docs/development.md](docs/development.md)`; Chinese files link `development.md` in the same directory.

### Files and verified facts

| File / anchor | Fact usable in the rewrite |
| --- | --- |
| `README.md:3`, `pubspec.yaml:1-4` | Shared Flutter IDE package for QFLIStudioN and language apps; Dart package name stays `qfli_studio_core`; package is not published to pub.dev. |
| `lib/editor/file_explorer.dart:39`, `:126`, `:1355` | Shared file browser supports searching project files. |
| `lib/workspace/saved_workspace.dart:177`, `lib/workspace/workspace_store.dart:169`, `lib/workspace/saved_workspaces_tab.dart:19` | Save and reopen named workspaces with their member projects. |
| `lib/services/tutorial_service.dart:40`, `:53`, `lib/pages/local_content_pages.dart:113` | Shared tutorial loading and tutorial/example browsing surfaces. |
| `lib/services/project_archive_service.dart:38`, `:82` | Export and restore project archives. |
| `lib/tools/offline_tools.dart:16`, `:43`, `:106`, `:458`, `lib/widgets/tools_browser.dart:96` | Shared tools include Base64, URL conversion, digests, regular expressions, and searchable tool browsing. |
| `lib/theme/app_theme.dart:9-10`, `lib/pages/settings_page.dart:637` | Shared light/dark themes and theme selection. |
| `lib/services/studio_profile.dart:32-44`, `:47-59`, `:67-82` | Canonical application names and language mapping. |
| `.trellis/spec/backend/core-consumers.md:9-22` | Canonical sibling dependency path and required root-level re_editor override. |
| `vendor/re_editor/LICENSE:1`, `vendor/xterm/LICENSE:1` | Both third-party component license files state MIT. |
| `assets/fonts/roboto_mono/OFL.txt:1-3` | Roboto Mono uses SIL Open Font License 1.1. |

The six capability bullets above are deliberately about existing shared surfaces. Do not advertise unmerged agent-conversation work, universal native execution, breakpoint debugging, or application platform acceptance from the mere presence of contracts.

### Parallel README outline

Use about 50–75 lines per file with identical ordering:

1. `# QFLIStudio Core`, language selector, one-sentence introduction explaining that this is the shared editor library behind QFLIStudio apps.
2. Features / 功能 / 功能: six bullets for file browsing/search, saved workspaces, tutorials/examples, project archives, text tools, and light/dark themes.
3. Used by / 使用此核心的应用 / 使用此核心的應用程式: application-family names from `StudioProductCatalog`, linking the corresponding GitHub repositories listed in the approved PRD.
4. How to use / 使用方式 / 使用方式: one sentence naming the sibling `qflistudio-core` checkout, then the dependency snippet below.
5. Related projects / 相关项目 / 相關專案: QFLIStudioN and QFLIStudio Git links. Avoid duplicating the whole Used by list.
6. License / 许可证 / 授權: factual top-level license status plus one sentence linking the component licenses and font license.
7. Final developer-documentation link.

No Core screenshots were found in the inspected image inventory. Images are product icons, vendor sample icons, and vendor artwork. Omit screenshots; do not repurpose vendor artwork as a Core screenshot. No new image is needed. No separate Not supported section is needed for the bounded capability list.

The registered app labels are QFLIStudioN, QFLIScript, QFLIRustCore, QFLIGoShift, QFLIJVMX, QFLIWebForge, QFLIPyFlow, QFLIForge, QFLIDartWing, QFLISQLab, QFLIJson, and QFLINote (`studio_profile.dart:32-44`). Core's existing README confirms the general language-app consumer relationship. Its workflows explicitly reference qflistudio-next and qflistudio-java (`core-check.yml:38,44`; `core-consumer-check.yml:39`). Registration alone is not a fresh checkout audit of every consumer's dependency revision; do not invent those revisions or say all consumers are on the latest Core.

### Dependency snippet and path constraint

The useful minimal snippet must retain the required consumer override:

```yaml
dependencies:
  qfli_studio_core:
    path: ../qflistudio-core
dependency_overrides:
  re_editor:
    path: ../qflistudio-core/vendor/re_editor
```

Core directly selects its bundled xterm (`pubspec.yaml:34-36`), so an additional xterm override is optional. Do not use only the Core dependency and imply it is a complete consumer setup: `.trellis/spec/backend/core-consumers.md:22` states that re_editor's root override remains required. Keep internal explanation about dependency resolution and vendor history in development.md; the essential path in the required dependency snippet is the smallest usable example. A package title/import rename to `qflistudio-core` would be incorrect.

### Lossless developer-note relocation map

| Existing text | Destination in `docs/development.md` |
| --- | --- |
| `README.md:3` patched re_editor sentence | Shared-source layout; preserve the vendor fact. |
| `README.md:5` sibling checkout and per-app lockfile explanation | Consumer integration, with link to `../.trellis/spec/backend/core-consumers.md`. Update the canonical repository folder spelling. |
| `README.md:7-19` acceptance driver and both test examples | Vibe Coding acceptance driver; preserve all command examples but explicitly frame execution as GitHub-hosted only. |
| `README.md:21-24` report content, key-presence/length behavior, scratch report destination | Acceptance-report data handling. Retain the precise no-key-content fact and report location. |
| `README.md:26-29` operator entry and app-side acceptance/spec references | Historical/operator integration references. Preserve the original qflistudio logical paths; do not silently fabricate sibling file existence. |
| `README.md:31-33` Flutter import restriction and shared runner relationship | Driver execution model. |
| `README.md:35-40` analyzer and suite commands | Hosted verification. Keep examples as hosted-runner commands, not local setup steps. |

Link existing Core specs rather than copying them: `../.trellis/spec/guides/cloud-only-verification.md`, `../.trellis/spec/backend/core-consumers.md`, and the relevant frontend specs. Workflow descriptions and exact SHA/run evidence belong here or in linked Trellis records, never the user READMEs. The current README has no signing record to relocate.

### Paths, commits, and verification

There is currently no root Chinese README and no `docs/` directory in the inspected Core tree. A non-vendor search found no existing old `README.zh-*` links. `vendor/re_editor/README_CN.md` belongs to the third-party component and is not a root Core README; leave it alone. New docs can be created without `git mv`.

Commit each output file separately using the four user-prescribed messages. Add the README rule to repository AGENTS in its own policy change. No Chinese lint workflow was found among the current two Core workflows; do not invent a local lint step. Root should inspect every new Markdown link, compare translated facts, then record exact main SHA and both hosted workflow conclusions.

## Caveats / Not Found

- No top-level `LICENSE`, COPYING, or NOTICE file was found. Do not call Core MIT because its dependencies are MIT, and do not add a license on the owner's behalf. A direct truthful sentence is “This repository does not specify a license for QFLIStudio Core.” Link the actual third-party licenses separately. This resolves accurate reporting without fabricating a LICENSE link.
- Research is based on the current Core source supplied as the main checkout; no Git commands were run by this researcher, and no sibling manifests were inspected.
- Only this research file was written. No README, product source, workflow, package metadata, or other agent file was changed.
