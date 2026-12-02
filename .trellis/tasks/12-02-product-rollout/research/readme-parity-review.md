# README parity review

Resolution: the English draft now counts 54 lines and identifies `qflistudio-next` as the canonical sibling. The historical corrections below explain the review findings. For publication use the [revised English and developer drafts](readme-en-draft.md).

## Result

The user-facing drafts align on section order, capabilities, consumer labels/order, dependency snippet, license facts, and developer links. I counted the fenced English README directly: **54 content lines**, not the draft's reported 66. Each Chinese block has 58 content lines. All three meet the 40–100-line target.

## Mismatches and exact replacements

1. **Incorrect English line count** — `readme-en-draft.md`, introductory note immediately before the README fence. Replace the sentence claiming 66 lines with:

   ```text
   The following block contains 54 content lines, including blank lines and the dependency code fence.
   ```

2. **Operator path base is ambiguous** — proposed `docs/development.md`, operator-entry paragraph. The paragraph calls `../qflistudio/...` the path “when run from the Core repository root,” but the text is in `docs/development.md`. Replace that sentence with:

   ```text
   `../qflistudio/tool/verify_vibe_e2e.dart` is the sibling-checkout path from the Core repository root. From this document (`docs/development.md`), use `../../qflistudio/tool/verify_vibe_e2e.dart`.
   ```

3. **App-reference path base is ambiguous** — same proposed developer-document paragraph. Replace the sentence with:

   ```text
   `../qflistudio/docs/vibe-acceptance.md` and `../qflistudio/.trellis/spec/frontend/vibe-e2e.md` are sibling-checkout paths from the Core repository root. From this document (`docs/development.md`), use `../../qflistudio/docs/vibe-acceptance.md` and `../../qflistudio/.trellis/spec/frontend/vibe-e2e.md`.
   ```

   Keep the paths as code, not Markdown links. The sibling checkout's presence and these files' existence are not established by this review.

## Parity and readability

- All three proposals use `QFLIStudio Core` and the exact required language-selector links.
- They align on six source-backed capabilities, all 12 registered application labels and their order, the YAML dependency and required `re_editor` override, two related projects, Core's unspecified-license status, three third-party license references, and the developer-documentation target.
- Root README-relative links and `docs/`-relative links point to the intended locations. The referenced local license files exist. English sentences are direct and readable. The Chinese drafts follow 中文-顺 structure; Traditional Chinese uses Taiwan terms. No linter was run.
- No consumer revision, platform support, install workflow, or unmerged feature is claimed.

## Developer-fact relocation checklist

- Package identity, shared Flutter IDE role, patched `vendor/re_editor`, sibling checkout, path dependency, and per-app lockfile: preserved.
- `tool/vibe_e2e.dart`, `VibeCodingController`, headless debug upstream, JSON report, both `flutter test --no-pub` commands, missing-variable skip, and no credential-file read: preserved.
- Report host/model/key-presence/key-length fields, key exclusion, `<scratch>/.artifacts/vibe-e2e/` default, and its Git-root rationale: preserved.
- Operator environment check, live host, table output, app-side references, `dart run` Flutter limitation, live-host test rationale, CLI role, shared runner, `flutter analyze --no-pub`, and `flutter test --no-pub`: preserved. Clarify the path bases above before publication.

This review changes neither worker draft and is limited to the named research output.
