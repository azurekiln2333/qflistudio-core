# QFLIStudio Core
English | [简体中文](docs/README.zh-CN.md) | [繁體中文](docs/README.zh-TW.md)

QFLIStudio Core is the shared Flutter editor library for QFLIStudioN and language applications.

## Features

- Browse and search project files.
- Save named workspaces and reopen their projects.
- Browse tutorials and example code.
- Export and restore project archives.
- Use Base64, URL conversion, hash digest, and regular expression tools.
- Choose a light or dark theme, or follow the system theme.

## Used by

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

## How to use

### For users

Open any linked app and open a project in that app.
Core runs inside the app you choose.
Check that app's repository for its supported platforms.

### For integrations

Place this checkout beside a consumer repository. Add the shared package and the editor and terminal overrides:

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

## Related projects

- [QFLIStudioN](https://github.com/azurekiln2333/qflistudio-next)
- [QFLIStudio Git](https://github.com/azurekiln2333/qflistudio-git)

## License

This repository does not specify a license for QFLIStudio Core.

The bundled [re_editor](https://github.com/reqable/re-editor) and [xterm.dart](https://github.com/TerminalStudio/xterm.dart) components use MIT licenses.
Read the [re_editor license](vendor/re_editor/LICENSE) and [xterm.dart license](vendor/xterm/LICENSE).
[Roboto Mono](https://github.com/googlefonts/robotomono) uses the [SIL Open Font License 1.1](assets/fonts/roboto_mono/OFL.txt).

Developer documentation: [docs/development.md](docs/development.md)
