# English README and developer-notes review draft

Planning-only draft for `.trellis/tasks/12-02-product-rollout`. This file proposes content for the future `README.md` and `docs/development.md`. It does not edit either canonical file. The claims below use the inspected Core baseline and do not describe unmerged work.

## Proposed `README.md`

The following block contains 54 lines, including blank lines and the dependency code fence, and keeps user-facing content separate from developer commands and CI details.

````markdown
# QFLIStudio Core
English | [简体中文](docs/README.zh-CN.md) | [繁體中文](docs/README.zh-TW.md)

QFLIStudio Core is the shared Flutter editor library for QFLIStudioN and the language applications.

## Features

- Browse and search project files.
- Save named workspaces and reopen their projects.
- Browse tutorials and example code.
- Export and restore project archives.
- Use Base64, URL conversion, digest, and regular expression tools.
- Choose a light or dark theme.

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

Place this checkout beside a consumer repository. Add the shared package and its required editor override:

```yaml
dependencies:
  qfli_studio_core:
    path: ../qflistudio-core
dependency_overrides:
  re_editor:
    path: ../qflistudio-core/vendor/re_editor
```

## Related projects

- [QFLIStudioN](https://github.com/azurekiln2333/qflistudio-next)
- [QFLIStudio Git](https://github.com/azurekiln2333/qflistudio-git)

## License

This repository does not specify a license for QFLIStudio Core.

The bundled [re_editor license](vendor/re_editor/LICENSE) and [xterm.dart license](vendor/xterm/LICENSE) are MIT. Roboto Mono uses the [SIL Open Font License 1.1](assets/fonts/roboto_mono/OFL.txt). The upstream projects are [re-editor](https://github.com/reqable/re-editor), [xterm.dart](https://github.com/TerminalStudio/xterm.dart), and [Roboto Mono](https://github.com/googlefonts/robotomono).

Developer documentation: [docs/development.md](docs/development.md)
````

### README review notes

- The six feature bullets map to the inspected file explorer, saved workspace, tutorial/content, archive, offline-tools, and theme surfaces.
- The `Used by` names come from `StudioProductCatalog` and link to the corresponding repository names already present in the workspace. They do not claim a specific consumer revision or release state.
- The dependency example preserves the package identity `qfli_studio_core`, the sibling folder `qflistudio-core`, and the required root `re_editor` override. It does not rename the Dart package or add an optional `xterm` override.
- The repository has no top-level license file in the inspected baseline. The draft states that fact and separates it from the actual bundled component license files.
- The draft contains no platform, installation, build, test, CI, signing, evidence, screenshot, or unmerged-feature claim.

## Proposed `docs/development.md`

The following block preserves the current README's developer facts and command examples, adjusts sibling paths for a document under `docs/`, and states that verification runs on GitHub-hosted runners.

````markdown
# Developer documentation

## Package and checkout layout

The package identity is `qfli_studio_core`. QFLIStudio Core is the shared Flutter IDE package for QFLIStudioN and the language applications.

This repository also contains the patched `re_editor` package in `vendor/re_editor`.

Check out this repository beside the canonical `qflistudio-next` checkout and the language application repositories. The original README called that application checkout `qflistudio`. Each application references Core through a sibling path dependency and resolves its own lockfile.

The consumer dependency contract is documented in [core-consumers.md](../.trellis/spec/backend/core-consumers.md). The package name remains `qfli_studio_core`, even when the repository folder is `qflistudio-core`.

## Vibe Coding acceptance driver

`tool/vibe_e2e.dart`, relative to the Core repository root, drives `VibeCodingController` headless against the debug upstream and writes a JSON report.

Run the following commands from the Core repository root on a GitHub-hosted runner. Do not run product verification in a local editing clone.

```bash
# Offline self-check of the report model and the scenarios.
flutter test --no-pub test/vibe_e2e_harness_test.dart test/vibe_e2e_runner_test.dart

# Live scenarios against the debug upstream. The whole file skips when any of
# the three variables is missing; the driver never opens a credential file.
flutter test --no-pub test/vibe_live_e2e_test.dart
```

The report stores the upstream host, the model name, whether a key was present, and its length. It never stores the key.

Reports default to `<scratch>/.artifacts/vibe-e2e/` so prompts and source snippets stay out of every Git root.

The former README named `qflistudio/tool/verify_vibe_e2e.dart` as the operator entry. The current canonical sibling is `qflistudio-next`. From the Core repository root, use `../qflistudio-next/tool/verify_vibe_e2e.dart`. From this document, use `../../qflistudio-next/tool/verify_vibe_e2e.dart`. The operator entry checks the environment, runs the live host above, and prints a table.

The former README named `qflistudio/docs/vibe-acceptance.md` and `qflistudio/.trellis/spec/frontend/vibe-e2e.md`. The current canonical paths are `../qflistudio-next/docs/vibe-acceptance.md` and `../qflistudio-next/.trellis/spec/frontend/vibe-e2e.md` from the Core repository root. From this document, use `../../qflistudio-next/docs/vibe-acceptance.md` and `../../qflistudio-next/.trellis/spec/frontend/vibe-e2e.md`. The Core-side hosted verification rules are in [cloud-only-verification.md](../.trellis/spec/guides/cloud-only-verification.md) and [vibe-coding.md](../.trellis/spec/frontend/vibe-coding.md).

`dart run` alone cannot load this package because it imports Flutter. The live host is a `flutter test` file for that reason.

`tool/vibe_e2e.dart` remains the CLI for an SDK-side adapter. It shares `tool/vibe_e2e_runner.dart` with the test. Both paths are relative to the Core repository root.

## Hosted verification commands

Run these commands from the Core repository root on a GitHub-hosted runner after the required dependencies are available there:

```bash
flutter analyze --no-pub
flutter test --no-pub
```

The commands above are the complete analyzer and test examples from the former root README. Hosted workflow results, immutable source SHAs, run IDs, job conclusions, and any platform limitations belong in Trellis evidence rather than in the user README.
````

## Source-to-development content mapping

| Current `README.md` source | Preserved destination in the proposed developer document |
| --- | --- |
| Lines 1–5: package identity, shared Flutter IDE role, patched `re_editor`, sibling checkouts, path dependencies, and per-app lockfiles | `Package and checkout layout` |
| Lines 7–10: `tool/vibe_e2e.dart`, `VibeCodingController`, headless debug-upstream run, and JSON report | `Vibe Coding acceptance driver` opening paragraph |
| Lines 12–19: both `flutter test --no-pub` commands and the missing-variable / credential-file behavior | The first hosted command block and its comment |
| Lines 21–24: report fields, key exclusion, and `<scratch>/.artifacts/vibe-e2e/` default | Report-handling paragraphs |
| Lines 26–29: operator entry, environment check, live host, table output, and app-side acceptance/spec references | Operator-entry and reference paragraphs with sibling-relative paths |
| Lines 31–33: `dart run` Flutter limitation, live-host file choice, CLI role, and shared runner | Final paragraphs of `Vibe Coding acceptance driver` |
| Lines 35–40: analyzer and full test commands | `Hosted verification commands` |

## Review boundary

This is a planning prototype. Root should compare it with the integrated source baseline, align it with the Chinese drafts, review Markdown links, and publish canonical files only after task review. No canonical README, developer document, source file, workflow, or policy file is changed by this draft.
