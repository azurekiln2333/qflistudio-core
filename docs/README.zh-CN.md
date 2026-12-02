# QFLIStudio Core
[English](../README.md) | 简体中文 | [繁體中文](README.zh-TW.md)

这是 QFLIStudioN 和语言应用的共享 Flutter 编辑器库。

## 功能

- 浏览项目文件，搜索项目中的文件。
- 保存命名工作区，再次打开其中的项目。
- 浏览教程和示例代码。
- 导出和恢复项目归档。
- 使用 Base64、URL 转换、哈希摘要和正则表达式工具。
- 选择浅色、深色或跟随系统的主题。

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

### 用户使用

打开上方任一应用，再在应用中打开项目。
Core 在所选应用内运行。
支持的平台请查看对应应用仓库。

### 集成

将 Core 仓库与应用仓库放在同级目录。
添加以下依赖及编辑器和终端覆盖设置：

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
