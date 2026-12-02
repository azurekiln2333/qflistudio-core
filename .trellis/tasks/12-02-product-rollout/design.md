# Core rollout design

Core owns the merged source at `acf0720a4b75f2b27ce800b0f7259be0ae68f0c6`. Use one task for the shared acceptance revision, with independently reviewable documentation commits, UI changes and history preservation. The handoff, review points and CI evidence are in the PRD.

## UI boundaries

Use the existing Studio localization layer at widget boundaries and the existing Netrix catalog in the tools UI. For context-free diagnostics, retain typed causes and variables until formatting at a display boundary where practical. Keep non-UI callers compatible. Avoid translating by parsing rendered error text or adding a second locale registry. The root integrates edits to shared localization files through one writer.

C1 changes a tooltip condition. Evaluate `cachedAt != null` independently of phase and counts. Preserve the prior manifest when a later cache operation runs or fails. C2 uses the catalog that survived a load failure. C8 changes what the chip/menu reports, not the selection used to send a message. Preserve auth, empty, loading and error distinctions across producer and display. C9–C12 retain actual status values and safe diagnostics.

Use the existing Netrix result view to render localized summaries for T1–T3 and preserve supported callers that read the result directly. Keep the TLS inspection setting, certificate fields, JWT decoder and local dictionary lookup. Avoid unused metadata on the duplicate batch2 surface. For inactive catalog entries and helpers, update existing text without inventing callers or public extension points.

The CI test adjustment with the greatest behavioral impact is the cache tooltip: exercise null and present timestamps, including a completed empty snapshot and a later failed/caching state. Exercise a retained selected model with a missing list and preserve the existing send behavior. Retain meaningful assertions for archive bytes, cancellation, custom examples, agent errors and JWT decoding. Prefer existing suites and test fixtures.

## Documentation and collaboration rules

The three READMEs use the same order, six verified capabilities, twelve app entries, dependency and override, and actual license facts. The development guide retains the existing operator commands and explains which directory relative paths use. Use the requested writing skill with 中文-顺 and current canonical sibling `qflistudio-next`. Keep historical checkout names identified as historical. Commit each of the four files separately.

The merged workflows already run on PRs and main. Treat their seven plus two jobs as the gate. Add only the missing README rule and align the existing Pi recovery instructions with the user's port-exhaustion clarification.

## Integration and preservation

The root assigns non-overlapping work in a Core Temp worktree, stages exact paths after checking status, pushes each completed unit, and owns the PR. Use a passing PR for every source/workflow change. Recheck the two archive tips and verify the remote tag targets before retiring their refs. Keep the already recycled detached PR #1 worktree intact. The final inventory includes the canonical checkout and preserved detached worktrees. Cross-app research has a separate downstream contract gate.
