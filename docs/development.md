# Developer documentation

## Package and checkout layout

The package identity is `qfli_studio_core`. QFLIStudio Core is the shared Flutter IDE package for QFLIStudioN and the language applications.

This repository also contains the patched `re_editor` package in `vendor/re_editor`.

Check out this repository beside `qflistudio-next` and the language application repositories. Each application references Core through a sibling path dependency and resolves its own lockfile. The older README called the QFLIStudioN checkout `qflistudio`. The canonical migrated sibling is `qflistudio-next`.

The consumer dependency contract is documented in [core-consumers.md](../.trellis/spec/backend/core-consumers.md). The Dart package name remains `qfli_studio_core`, even when the repository folder is `qflistudio-core`.

## Vibe Coding acceptance driver

From the Core repository root, `tool/vibe_e2e.dart` drives `VibeCodingController` headless against the debug upstream and writes a JSON report.

Run the following commands from the Core repository root on a GitHub-hosted runner. Do not run product verification in a local editing clone.

```bash
# Offline self-check of the report model and the scenarios.
flutter test --no-pub test/vibe_e2e_harness_test.dart test/vibe_e2e_runner_test.dart

# Live scenarios against the debug upstream. The whole file skips when any of
# the three variables is missing; the driver never opens a credential file.
flutter test --no-pub test/vibe_live_e2e_test.dart
```

The report stores the upstream host, model name, whether a key was present, and its length. It never stores the key.

Reports default to `<scratch>/.artifacts/vibe-e2e/`. The scratch directory defaults to the system temporary directory. This default keeps prompts and source snippets out of every Git root.

The older README named the operator entry `qflistudio/tool/verify_vibe_e2e.dart`. The canonical sibling checkout is now `qflistudio-next`.

From the Core repository root, the operator entry is `../qflistudio-next/tool/verify_vibe_e2e.dart`. From this document, `docs/development.md`, its path is `../../qflistudio-next/tool/verify_vibe_e2e.dart`.

The operator entry checks the environment, runs the live host above, and prints a table.

The older README referenced `qflistudio/docs/vibe-acceptance.md` and `qflistudio/.trellis/spec/frontend/vibe-e2e.md`. Those are historical checkout paths.

The canonical sibling files are `../qflistudio-next/docs/vibe-acceptance.md` and `../qflistudio-next/.trellis/spec/frontend/vibe-e2e.md` from the Core repository root.

From this document, their paths are `../../qflistudio-next/docs/vibe-acceptance.md` and `../../qflistudio-next/.trellis/spec/frontend/vibe-e2e.md`.

The Core-side hosted verification rules are in [cloud-only-verification.md](../.trellis/spec/guides/cloud-only-verification.md) and [vibe-coding.md](../.trellis/spec/frontend/vibe-coding.md).

`dart run` alone cannot load this package because it imports Flutter. The live host is a `flutter test` file for that reason.

`tool/vibe_e2e.dart` remains the CLI for an SDK-side adapter. It shares `tool/vibe_e2e_runner.dart` with the test. Both paths are relative to the Core repository root.

## Hosted verification commands

Run these commands from the Core repository root on a GitHub-hosted runner after its required dependencies are available:

```bash
flutter analyze --no-pub
flutter test --no-pub
```

The commands above are the complete analyzer and test examples from the former root README. Record hosted workflow results, immutable source SHAs, run IDs, job conclusions, and platform limitations in Trellis evidence.
