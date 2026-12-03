# Agent CLI adapters: accepted hosted validation

## Conclusion and revision identity

**PR #4 and the integration merge passed both required workflows.** Evidence
was read through GitHub REST metadata and hosted job logs on December 3, 2026
UTC (December 4 local). The latest observed `main` revision was
`81e0352b78feb4712e2bbef9d005fbdd0d9c8657`; both workflows for that revision
were completed with `success`.

Repository: `azurekiln2333/qflistudio-core`.
PR: <https://github.com/azurekiln2333/qflistudio-core/pull/4>.
GitHub reports `merged=true`, `state=closed`, merge time
`2026-12-03T23:13:08Z`, and the following distinct source identities:

| Identity | Exact revision | Evidence |
| --- | --- | --- |
| Accepted PR head / final formatter commit | `5eccd0d732f06001e3b05a98b48d9a2e6a24e9e7` | PR API head; both accepted PR run APIs' `head_sha`. |
| Synthetic PR merge checked out by CI | `618c132a6fc80f8e349abbce19655715d86375cd` | `git log -1 --format=%H` in PR check job `144661909467` and both PR consumer logs. The check log also records `CURRENT_SHA` with this value. |
| PR base used by that synthetic merge | `06d9800e6f42a56c0103599e39118ef10ca881d5` | PR checkout log: merge of the accepted head into this base. |
| Actual merge / validated main | `81e0352b78feb4712e2bbef9d005fbdd0d9c8657` | PR merge API, main branch API, both main run APIs, and checkout logs for main check and both consumers. |

The PR runs are associated with the exact accepted head, but their checked-out
source is the synthetic merge above. It is not the actual integration merge.
Main validation independently covers the actual merge. No later documentation
commit inherits these results without its own revision-specific evidence.

## Accepted PR workflows: attempt 1

- `core-check`: [run 47220717313](https://github.com/azurekiln2333/qflistudio-core/actions/runs/47220717313), `pull_request`, all **7/7 jobs success**.
- `core-consumer-check`: [run 47220717286](https://github.com/azurekiln2333/qflistudio-core/actions/runs/47220717286), `pull_request`, both **2/2 jobs success**.

| Workflow | Job | Exact job ID | Conclusion |
| --- | --- | --- | --- |
| core-check | `check` | `144661909467` | success |
| core-check | `screenshots` | `144661909314` | success |
| core-check | `interop-path-contract`: legacy layout | `144661909511` | success |
| core-check | `interop-path-contract`: canonical layout | `144661909627` | success |
| core-check | `interop-path-contract`: relocated roots | `144661909455` | success |
| core-check | `interop-path-contract`: missing App root | `144661909572` | success |
| core-check | `interop-path-contract`: invalid Java root | `144661909445` | success |
| core-consumer-check | official Flutter consumer | `144661906211` | success |
| core-consumer-check | OHOS Flutter consumer | `144661905793` | success |

Job IDs resolve under
`https://github.com/azurekiln2333/qflistudio-core/actions/runs/<run>/job/<job>`.
The API truncates the relocated job's display name; the table identifies its
matrix role without inventing the omitted display-name suffix.

## Main workflows: attempt 1

Both are `push` runs on `main`, with exact `head_sha`
`81e0352b78feb4712e2bbef9d005fbdd0d9c8657`:

- `core-check`: [run 47225247922](https://github.com/azurekiln2333/qflistudio-core/actions/runs/47225247922), completed, **7/7 jobs success**.
- `core-consumer-check`: [run 47225247911](https://github.com/azurekiln2333/qflistudio-core/actions/runs/47225247911), completed, **2/2 jobs success**.

| Workflow | Job | Exact job ID | Conclusion |
| --- | --- | --- | --- |
| core-check | `check` | `144677727065` | success |
| core-check | `screenshots` | `144677726701` | success |
| core-check | `interop-path-contract`: legacy layout | `144677727298` | success |
| core-check | `interop-path-contract`: canonical layout | `144677727316` | success |
| core-check | `interop-path-contract`: relocated roots | `144677727296` | success |
| core-check | `interop-path-contract`: missing App root | `144677727273` | success |
| core-check | `interop-path-contract`: invalid Java root | `144677727290` | success |
| core-consumer-check | official Flutter consumer | `144677727527` | success |
| core-consumer-check | OHOS Flutter consumer | `144677727923` | success |

## Check logs, consumers and fixture inputs

Both `check` job APIs mark changed-Dart formatting, analysis and the complete
test suite `success`. Their logs independently report:

| Evidence | Accepted PR check `144661909467` | Main check `144677727065` |
| --- | --- | --- |
| Formatter | 48 files, 0 changed | 48 files, 0 changed |
| Analyzer | 0 errors, 0 warnings, 131 infos | 0 errors, 0 warnings, 131 infos |
| Complete suite JSON terminal record | `{"success":true,"type":"done","time":338868}` | `{"success":true,"type":"done","time":352399}` |

The analyzer's `131 issues found` summary describes informational diagnostics;
it is not a clean-diagnostics claim. The hosted analyzer step succeeded.

All four consumer logs report `No issues found!` and `+2: All tests passed!`.
These are focused consumer checks, not an additional full-suite claim.
The official consumer uses Flutter `3.50.1` at
`ae9b586f34a8443573f82ef57c3bf914a908cbf7`.
The OHOS consumer uses `3.41.10-ohos-1.0.1` at
`adaf911c35c9136a7d18fc424d714c9ec7724e60`.
Both PR/main check logs and the consumer logs identify App fixture
`69656b4ab14e706e85907ef4c4205d8cd35a1338`.
The check logs additionally identify Java fixture
`60d97c783f29da767fafe503980812101f6aa61f`.
These are hosted fixture pins, not proof of a later App dependency integration.

## Historical findings and final formatter repair

Earlier working-snapshot blockers are preserved, explicitly superseded, in
[the independent review](research/local-host-independent-review.md) and
[the formatter/fixture review](research/hosted-format-and-host-fixture-review.md).
Their old line numbers, hashes and provisional diagnoses are historical data,
not outstanding defects or instructions to expand the task scope.

Pre-final run `47208485110`, job `144619194410`, at head
`37d55ecebbb1869c914cc30ecefc795480b22d84` passed analysis and the complete
suite but failed changed-Dart formatting on one file. Its three-hunk diff
changed only `test/harness/local/local_protocol_host_test.dart` from blob
`30bd7b3509843810ef554a791615c2479e2af7a4` to
`ab1784e73ede718934ad3a1014858ee43b32dcd4`.
Root committed that exact formatting repair as `5eccd0d`; the commit API lists
only this fixture file. The final PR and main runs above supersede the failed
formatter gate.

GitHub content API confirms these blobs at both accepted head and actual merge:

| File | Git blob SHA-1 |
| --- | --- |
| `test/harness/local/local_protocol_host_test.dart` | `ab1784e73ede718934ad3a1014858ee43b32dcd4` |
| `test/harness/local/local_harness_host_test.dart` | `ed1bb4945a97f0f2291116cf03b413a23151b7ed` |
| `lib/harness/local/local_harness_host.dart` | `b0e24bfa7c58e949800f8ad159c52f5795a98cda` |
| `lib/harness/local/protocol_transcript.dart` | `8f7e008b40f6f1db45eb07f096cc19566dc54f09` |

## Retained GitHub evidence and limitations

Main run `47225247922` exposes the following artifact metadata. These are
GitHub API archive digests, not locally downloaded or independently rehashed
member files:

| Artifact | ID | API SHA-256 | Expires at (UTC) |
| --- | --- | --- | --- |
| `core-verification-81e0352b78feb4712e2bbef9d005fbdd0d9c8657` | `15783812115` | `9b78ec7c0f39fdf6ed3daaf6bcce43feb097d75dd65568ff41565adc6d19c3ac` | `2027-03-03T23:13:12Z` |
| `conversation-timeline-81e0352b78feb4712e2bbef9d005fbdd0d9c8657-1` | `15782683958` | `fca7aedb9d4bbc23361823bc2af87e919bc06e3b5bf458fd80e0c127f6d5b79a` | `2026-12-17T23:14:20Z` |
| `workbench-screenshots-81e0352b78feb4712e2bbef9d005fbdd0d9c8657` | `15782379155` | `2c89722efd3cc32add5950cef6ae4f70312c48ec6f2e08194b1e783689cb04c3` | `2027-03-03T23:13:12Z` |

All three were nonexpired when queried. Artifacts remain on GitHub. Existing
local `hosted-format-*.patch` and `hosted-format-*.txt` captures are not part of
the durable commit set; root owns their preservation/recycling disposition.
Do not commit these raw captures or delete another editor's files.

This docs-only reconciliation ran no local formatter, analyzer, test, build,
installation, dependency restore or artifact download. It changed no product
source, test source, workflow, task status or public interface. The existing
one-line protocol-seam ownership correction in `implement.md` is preserved;
root owns the documentation commit and subsequent worktree recycling.

Hosted fake-transport, host-suite, screenshot and consumer results do not prove
physical-device behavior, real authenticated provider accounts, live CLI
interoperability beyond the pinned source/fixtures, or production signing.
Task archival/completion, App integration and repository cleanup remain root
operations; this document does not perform or silently declare them complete.
