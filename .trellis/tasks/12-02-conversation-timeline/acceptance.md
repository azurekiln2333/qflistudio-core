# Shared conversation timeline acceptance

PR #3 delivered the shared timeline on 2026-12-03. The final PR and merged main
revision passed both hosted workflows. The final PR retains paired baseline
and candidate screenshots on GitHub.

Repository: `azurekiln2333/qflistudio-core`.

## Immutable delivery

- PR: `#3`.
- Final head: `35138501b235d851952169f575b24bff7d48ea75`.
- Full-history merge: `f1e3b5d1fe508cd4210ae87ea49ea4d5c5140517`.
- Merged at: `2026-12-03T03:04:39Z`.
- Merge parents: rollout `c2c3dd762f1e1f56bed60e511b8ef363cb6f8174`, then
  timeline `35138501b235d851952169f575b24bff7d48ea75`.

| Gate | Source revision | core-check | core-consumer-check |
| --- | --- | --- | --- |
| Final PR | `35138501b235d851952169f575b24bff7d48ea75` | `47022529126`: success, 7/7 jobs | `47022529108`: success, 2/2 jobs |
| Merged main | `f1e3b5d1fe508cd4210ae87ea49ea4d5c5140517` | `47024815820`: success, 7/7 jobs | `47024815892`: success, 2/2 jobs |

The seven Core jobs cover the main check, five interop layouts and screenshots.
Both official and OHOS SDK consumer jobs succeeded.

## Accepted behavior

- Final answers, filenames, supplied addition/deletion counts, errors and
  pending actions remain visible outside collapsed process detail.
- Adjacent process events group by known turn and parent. Disclosure defaults
  open the latest running step and close completed detail. Explicit user choices
  survive updates, regrouping, history prepends and lazy row disposal.
- Session changes reset disclosure choices. History prepends preserve reading
  position, while live updates follow the bottom only for readers already there.
- The transcript uses normal body line height, responsive padding and a centered
  width up to 760 logical pixels. User messages use light bubbles. Process detail
  uses an inset and fine left rule.
- Existing entry points, file navigation and action builders remain covered.
  Collapsed text is constructed lazily. Recorded facts supply summaries and
  metadata without inventing counts or timing.

The detailed contract is in `.trellis/spec/frontend/agent-conversation-ui.md`.
Hosted coverage includes `test/agent_ui/agent_conversation_widgets_test.dart`
and `test/screenshots/conversation_timeline_screenshots_test.dart` alongside
the complete Core suite and consumer checks.

## Hosted screenshot provenance

| Field | Recorded value |
| --- | --- |
| Final PR run | `47022529126` |
| Artifact ID | `15680810263` |
| Artifact name | `conversation-timeline-4f8d8def5707b15edff6be0f050b59ca5eed8157-1` |
| SHA-256 digest | `c55c8ab7795ef60c6abf5d8ba31cf968ba88b4a3dfed91569b7f99064b56088a` |
| Candidate checkout | `4f8d8def5707b15edff6be0f050b59ca5eed8157` |
| Event head | `35138501b235d851952169f575b24bff7d48ea75` |
| Captures | Before/after at `390x844` and `1440x900`, four PNGs |
| Retention | Expires `2026-12-17T02:51:40Z`; unexpired at the 2026-12-03 metadata check |

The artifact name uses the workflow's `github.sha`: the PR test merge checkout
`4f8d8def5707b15edff6be0f050b59ca5eed8157`. Run and artifact metadata identify
the event head as `35138501b235d851952169f575b24bff7d48ea75`. These identifiers
describe the checkout and PR event respectively, so their difference is expected.

The screenshot workflow uses the same fixture for both phases. It loads the PR
base versions of the timeline, event tile and text files for the baseline, then
restores all three candidate files before the after capture. It requires all
four PNGs and publishes the artifact link in the run summary. The captures
cover the full viewport, final answer and recorded file counts.

This receipt records hosted capture and artifact provenance. No artifact was
downloaded for this receipt. Physical-device latency and production signing
remain outside these library checks. The root coordinator records branch and
worktree retirement separately. CLI settings and S3 toolchain work have their
own active tasks.
