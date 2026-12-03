# QFLIStudio Core
[English](../README.md) | [简体中文](README.zh-CN.md) | 繁體中文

這是 QFLIStudioN 和語言應用程式的共用 Flutter 編輯器程式庫。

## 功能

- 瀏覽專案檔案，搜尋專案中的檔案。
- 儲存具名工作區，再次開啟其中的專案。
- 瀏覽教學和範例程式碼。
- 匯出和還原專案封存檔。
- 使用 Base64、URL 轉換、雜湊摘要和正規表示式工具。
- 選擇淺色、深色或跟隨系統的主題。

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

### 使用者

開啟上方任一應用程式，再於該應用程式中開啟專案。
Core 在所選的應用程式內執行。
支援的平台請查看該應用程式的儲存庫。

### 整合

將 Core 儲存庫與應用程式儲存庫放在同層目錄。
加入以下相依套件及編輯器和終端機覆寫設定：

```yaml
dependencies:
  qfli_studio_core:
    path: ../qflistudio-core
dependency_overrides:
  re_editor:
    path: ../qflistudio-core/vendor/re_editor
  xterm:
    path: ../qflistudio-core/vendor/xterm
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
