# Research: Simplified and Taiwan Traditional README review drafts

## Scope and source status

Planning-only output for `.trellis/tasks/12-02-product-rollout`. This worker owns only this report. The fenced documents below are proposals for root review, not edits to canonical READMEs. No Git write, task start, source change, workflow change or local product command was performed.

Read the task PRD/design/implementation plan, `research/readme-plan.md`, current README, consumer dependency contract, product-name registry and the requested writing skill/reference. Apply 中文-顺 structure rules and consistent terminology without claiming formal controlled-language certification.

Independent preparation preceded the English draft: `research/readme-en-draft.md` was absent at the initial directory inspection. It has since appeared, and the proposals below are aligned to its English user README. Each Chinese document body has 58 lines, including blank lines and the inner dependency-code fence. Both meet the required 40–100-line range. Product titles, repository URLs, package keys and paths remain unchanged across languages.

## Terminology and translation contract

| Concept | Simplified Chinese | Taiwan Traditional Chinese |
| --- | --- | --- |
| library / Flutter package | 程序库 / Flutter 包 | 程式庫 / Flutter 套件 |
| application | 应用 | 應用程式 |
| file / folder | 文件 / 文件夹 | 檔案 / 資料夾 |
| settings / software | 设置 / 软件 | 設定 / 軟體 |
| project / workspace | 项目 / 工作区 | 專案 / 工作區 |
| examples / code | 示例 / 代码 | 範例 / 程式碼 |
| license | 许可证 | 授權條款 |
| repository / dependency | 仓库 / 依赖 | 儲存庫 / 相依套件 |
| digest / regular expression | 哈希摘要 / 正则表达式 | 雜湊摘要 / 正規表示式 |

Verified facts come from `readme-plan.md` and the inspected source: existing README identifies the shared Flutter package; `lib/services/studio_profile.dart:32-44` names the apps; `.trellis/spec/backend/core-consumers.md:9-22` requires the root `re_editor` override; both vendor LICENSE files state MIT; `assets/fonts/roboto_mono/OFL.txt:1-3` states SIL Open Font License 1.1. Upstream third-party URLs come from the vendor manifests and that font notice. The approved rollout PRD maps language apps to repository names.

A guessed separate product-catalog file was absent (`ENOENT`); the catalog was found in `lib/services/studio_profile.dart`. No connection, port-exhaustion or 429 error occurred.

## Proposed `docs/README.zh-CN.md`

````markdown
# QFLIStudio Core
[English](../README.md) | 简体中文 | [繁體中文](README.zh-TW.md)

这是 QFLIStudioN 和语言应用的共享 Flutter 编辑器库。

## 功能

- 浏览项目文件，搜索项目中的文件。
- 保存命名工作区，再次打开其中的项目。
- 浏览教程和示例代码。
- 导出和恢复项目归档。
- 使用 Base64、URL 转换、哈希摘要和正则表达式工具。
- 选择浅色或深色主题。

## 使用此核心的应用

- [QFLIStudioN](https://github.com/azurekiln2333/qflistudio-next)
- [QFLIScript](https://github.com/azurekiln2333/qflistudio-lua)
- [QFLIRustCore](https://github.com/azurekiln2333/qflistudio-rust)
- [QFLIGoShift](https://github.com/azurekiln2333/qflistudio-go)
- [QFLIJVMX](https://github.com/azurekiln2333/qflistudio-java)
- [QFLIWebForge](https://github.com/azurekiln2333/qflistudio-web)
- [QFLIPyFlow](https://github.com/azurekiln2333/qflistudio-python)
- [QFLIForge](https://github.com/azurekiln2333/qflistudio-cpp)
- [QFLIDartWing](https://github.com/azurekiln2333/qflistudio-dart)
- [QFLISQLab](https://github.com/azurekiln2333/qflistudio-sql)
- [QFLIJson](https://github.com/azurekiln2333/qflistudio-json)
- [QFLINote](https://github.com/azurekiln2333/qflistudio-note)

## 使用方式

将此仓库与应用仓库放在同级目录。
添加以下依赖和必要的编辑器覆盖设置：

```yaml
dependencies:
  qfli_studio_core:
    path: ../qflistudio-core
dependency_overrides:
  re_editor:
    path: ../qflistudio-core/vendor/re_editor
```

## 相关项目

- [QFLIStudioN](https://github.com/azurekiln2333/qflistudio-next)
- [QFLIStudio Git](https://github.com/azurekiln2333/qflistudio-git)

## 许可证

此仓库未指定 QFLIStudio Core 的许可证。
随附组件和字体使用各自的许可证：

- [re_editor](https://github.com/reqable/re-editor)：[MIT 许可证](../vendor/re_editor/LICENSE)。
- [xterm.dart](https://github.com/TerminalStudio/xterm.dart)：[MIT 许可证](../vendor/xterm/LICENSE)。
- [Roboto Mono](https://github.com/googlefonts/robotomono)：[SIL Open Font License 1.1](../assets/fonts/roboto_mono/OFL.txt)。

开发者文档：[docs/development.md](development.md)
````

## Proposed `docs/README.zh-TW.md`

````markdown
# QFLIStudio Core
[English](../README.md) | [简体中文](README.zh-CN.md) | 繁體中文

這是 QFLIStudioN 和語言應用程式的共用 Flutter 編輯器程式庫。

## 功能

- 瀏覽專案檔案，搜尋專案中的檔案。
- 儲存具名工作區，再次開啟其中的專案。
- 瀏覽教學和範例程式碼。
- 匯出和還原專案封存檔。
- 使用 Base64、URL 轉換、雜湊摘要和正規表示式工具。
- 選擇淺色或深色主題。

## 使用此核心的應用程式

- [QFLIStudioN](https://github.com/azurekiln2333/qflistudio-next)
- [QFLIScript](https://github.com/azurekiln2333/qflistudio-lua)
- [QFLIRustCore](https://github.com/azurekiln2333/qflistudio-rust)
- [QFLIGoShift](https://github.com/azurekiln2333/qflistudio-go)
- [QFLIJVMX](https://github.com/azurekiln2333/qflistudio-java)
- [QFLIWebForge](https://github.com/azurekiln2333/qflistudio-web)
- [QFLIPyFlow](https://github.com/azurekiln2333/qflistudio-python)
- [QFLIForge](https://github.com/azurekiln2333/qflistudio-cpp)
- [QFLIDartWing](https://github.com/azurekiln2333/qflistudio-dart)
- [QFLISQLab](https://github.com/azurekiln2333/qflistudio-sql)
- [QFLIJson](https://github.com/azurekiln2333/qflistudio-json)
- [QFLINote](https://github.com/azurekiln2333/qflistudio-note)

## 使用方式

將此儲存庫與應用程式儲存庫放在同層目錄。
加入以下相依套件和必要的編輯器覆寫設定：

```yaml
dependencies:
  qfli_studio_core:
    path: ../qflistudio-core
dependency_overrides:
  re_editor:
    path: ../qflistudio-core/vendor/re_editor
```

## 相關專案

- [QFLIStudioN](https://github.com/azurekiln2333/qflistudio-next)
- [QFLIStudio Git](https://github.com/azurekiln2333/qflistudio-git)

## 授權條款

此儲存庫未指定 QFLIStudio Core 的軟體授權條款。
隨附元件和字型各自採用以下授權條款：

- [re_editor](https://github.com/reqable/re-editor)：[MIT 授權條款](../vendor/re_editor/LICENSE)。
- [xterm.dart](https://github.com/TerminalStudio/xterm.dart)：[MIT 授權條款](../vendor/xterm/LICENSE)。
- [Roboto Mono](https://github.com/googlefonts/robotomono)：[SIL Open Font License 1.1](../assets/fonts/roboto_mono/OFL.txt)。

開發者文件：[docs/development.md](development.md)
````

## Same-facts review

- Compared with `research/readme-en-draft.md`, all three documents use the same title and section order: introduction, Features, Used by, How to use, Related projects, License, and the final developer-documentation link.
- The six capabilities, twelve application links in registry order, dependency snippet, two related projects, three component/font license references and final developer-documentation target match.
- The translations remove the provisional extra package-name sentence and related-project descriptions because those sentences are absent from the English draft.
- Used-by labels follow the product registry. No consumer revision, platform coverage or universal feature availability is claimed.
- The dependency snippet preserves the exact package identity, sibling paths and required consumer-level `re_editor` override. It does not add an xterm override or a package/API rename.
- Core's own unspecified license stays distinct from third-party licenses. No invented root LICENSE link is present.
- Relative links resolve from the intended `docs/` location. Language selectors match the requested text exactly. The final developer link points to the root-owned planned `development.md` in the same directory.
- User draft bodies contain no CI, build, testing, signing, internal evidence, workflow, task or script instructions. No screenshot or unmerged feature is added.
- English alignment is complete for the inspected draft: section order, capability scope, application/link order, required dependency override, unspecified Core license, third-party licenses and upstream links agree. Each Chinese draft has 58 body lines. The Taiwan draft uses 程式、檔案、設定、軟體 and Taiwan-specific terms such as 儲存、相依套件、覆寫 and 字型.
- This is a textual planning comparison, not canonical publication or verification of the reported merged source. The coordinator's PR #1 merge update does not change this worker's ownership or release the source/policy/workflow freeze.

## Root publication boundary

Review these proposals against the English draft and integrated main before copying them to canonical paths. Root owns each document's prescribed commit and all cloud validation. This report alone is this worker's output.
