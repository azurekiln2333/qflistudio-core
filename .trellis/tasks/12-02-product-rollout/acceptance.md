# Core rollout acceptance

PR #2 delivered the rollout on 2026-12-03. Source, documentation and hosted
validation are accepted. The rollout task remains open for R6/R7 repository-wide
closeout. The root coordinator owns the final branch, worktree and main inventory.

Repository: `azurekiln2333/qflistudio-core`.

## Immutable delivery

- PR: `#2`.
- Final head: `f435e57749e4e38a31a0eba380101a9e0b27e318`.
- Merge: `c2c3dd762f1e1f56bed60e511b8ef363cb6f8174`.
- Merged at: `2026-12-03T02:29:38Z`.
- The merge retains the final feature head as its second parent.

| Gate | Source revision | core-check | core-consumer-check |
| --- | --- | --- | --- |
| Final PR | `f435e57749e4e38a31a0eba380101a9e0b27e318` | `47018744997`: success, 7/7 jobs | `47018745028`: success, 2/2 jobs |
| Merged main | `c2c3dd762f1e1f56bed60e511b8ef363cb6f8174` | `47020136986`: success, 7/7 jobs | `47020136800`: success, 2/2 jobs |

The Core gate covers the main check, five interop layouts and screenshots.
The consumer gate covers the official and OHOS SDK consumers. These are hosted
library checks. Application packaging and production signing belong to their
owning repositories.

## Accepted scope

- R1: `335f1065138f33fd8c473036a7cf24a927a04182` records the README scope and
  distinct Pi recovery for local port exhaustion. `CLAUDE.md` was delivered
  separately at `3145f0bb4ea04b1dbb11741fd6d4b339ce32a32b`.
- R2: the tracked Trellis policies, adapters, scripts and research remain
  preserved under the provenance review in `research/trellis-ci.md`.
- R3: C1-C12 and T1-T3 are delivered. Cache hints follow completed snapshot
  timestamps, including empty snapshots. Error and unavailable states retain
  their observed causes. Model selection survives catalog failures. JWT, TLS
  and port summaries report the actual operation and its limits. The earlier
  sharing, folder, local-analysis, local-address and unknown-status edits are
  included. The detailed acceptance contract remains in `prd.md`.
- R4: both PR/main workflows and changed-Dart formatting passed on the final
  PR head and merged main revision above.
- R5: the three user READMEs and development guide were committed independently.
  The user documents share the capability/application list, language links,
  dependency override, theme and terminal setup. Developer operations remain
  in `docs/development.md`.

| Document | Initial delivery | Final accepted content commit |
| --- | --- | --- |
| `README.md` | `efa83b6db8488653c1560f1969cafb7d4fab8954` | `3f9bc2cd7657a81192876cd69f7494f9c4dcbd51` |
| `docs/README.zh-CN.md` | `a9089b5455b835c79fbcf9f668e6bd85b5df75f5` | `6f139f618cef4172e2a89714cf3b8dbe27ebed02` |
| `docs/README.zh-TW.md` | `7d9357d71092f731c41d316269f3c2d5de07c74f` | `f435e57749e4e38a31a0eba380101a9e0b27e318` |
| `docs/development.md` | `91b80a058489871bef2c7c00ad6a5155f8f397bc` | `91b80a058489871bef2c7c00ad6a5155f8f397bc` |

## Closure boundary

Remote tag inspection on 2026-12-03 confirmed `archive/ci/mobile-diag` at
`8a03c3077c65c728dccf9c2841f75ad1cde7b6d4` and `archive/wsui/integration` at
`0defbf39d1ef35e4eae43717e1a910da0f9cfbe5`. R6 final branch/worktree retirement
requires the root coordinator's cleanup receipt. R7 requires the final clean
main, branch, open-PR and current-SHA workflow inventory after bookkeeping.
The hosted gate in this receipt proves the immutable rollout merge above.

The root coordinator has detached and moved the rollout worktree to
`E:/MyNewProjects/Temp/ARecyclerBin/qflistudio-core-rollout-20261202` and removed
both local and remote `fix/rollout-copy` refs. Repository-wide R6/R7 remain open
while the separate CLI and S3 work continues.

Timeline presentation has its own acceptance receipt. CLI work and the Core S3
cross-app toolchain implementation remain separate active work. The contract
receipt in `research/cross-app-amendment-receipt.md` establishes the agreed
interface, not S3 implementation acceptance.

All validation ran on GitHub-hosted runners. Local activity for this receipt
was limited to source and Git/GitHub metadata inspection and document editing.
