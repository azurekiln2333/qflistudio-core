# Branch and worktree inventory — planning handoff

## Current ownership override (2026-12-02)

The final PRD/design/implementation plan supersedes this report's historical ownership recommendations. **Next w6D:p1 exclusively owns PR #1, feat/agent-conversation-ui, its Temp worktree, Git/merge/recycling and App pins.** Freeze AGENTS.md and both workflows until that owner's integration/handoff. Core rollout owns only its later separate work and historical branch retirement. The owner uses PR-to-main and main-only push triggers. Before final acceptance, obtain evidence that PR #1's full history survives through an ancestry-preserving merge or a remotely verified archive tag at its final pre-rewrite tip; do not take over its Git operations. Preserve all snapshot evidence below.

## Conclusion

Finish `feat/agent-conversation-ui` through PR **#1**, not archival by default. Archive the unmerged `ci/mobile-diag` and `wsui/integration` histories before retiring those branch refs. The other ten non-main remote heads are already ancestors of main and need no content merge. Preserve the feature worktree and its dirty `AGENTS.md`; do not move it while its owner is still changing it.

Evidence: rollout requirements `.trellis/tasks/12-02-product-rollout/prd.md:12-14`; coordinator-only Git ownership `design.md:2`; the complete SHA/ancestry ledger below; PR <https://github.com/azurekiln2333/qflistudio-core/pull/1>; historical diagnostic/WSUI dispositions `.trellis/tasks/11-26-core-github-preservation/research/branch-dispositions.md:116-118`.

This is a recommendation and preservation ledger, **not an executed retirement or merge**. Root owns all Git writes, publication, live checks and acceptance. This worker wrote only this report, performed no product execution, and ran no task lifecycle commands.

## Snapshot and method

- Task date: 2026-12-02, local UTC+08. Final local observation: **2026-12-01T19:30:12Z**.
- Frozen comparison base **B = `285747a00c2b3e4b7b15f54c417bb4aeb20e5501`**, `docs(trellis): plan approved core product rollout`. At the last observation, local `main`, `origin/main`, and GitHub main advertised the same SHA.
- Initial task/product baseline was `bdf86f922eb259f191f4313508ed7156493b0cf1`. Root advanced main to B during research; B adds only the six rollout planning/context files. Counts below use **B**, not the initial baseline.
- Source inspection was limited to this checkout and the permitted core worktree `E:/MyNewProjects/Temp/agent-conversation-ui-20261201/qflistudio-core`. No sibling repository source was inspected.
- Read-only evidence commands: `git for-each-ref`, `git show-ref`, `git ls-remote --heads`, `git remote -v`, `git worktree list --porcelain`, `git status --porcelain=v2 --branch`, `git rev-list --left-right --count B...<tip>`, `git merge-base --is-ancestor`, `git cherry -v B <tip>`, `git range-diff --no-patch`, source/diff inspection, and `gh` PR/run/job/artifact metadata reads.
- **No fetch was run by this worker** because Git writes belong to root. Existing fetched `origin/*` refs were compared with live `ls-remote` advertisements; the last successful complete advertisement matched the ledger. Root must refresh/recheck before any retirement.
- `behind/ahead` means commit objects exclusive to B / exclusive to the ref. `+/-` means patch-unique / patch-equivalent output from `git cherry B <tip>`. Patch equivalence is not proof of complete semantic supersession.
- Inventory: **2 local branches, 14 GitHub heads, 14 matching origin tracking branches, and the symbolic `origin/HEAD` alias**. Fourteen distinct branch-tip SHAs are represented. Ten non-main heads are contained; three are non-contained.
- The union of the three non-contained histories contains **20 commit objects absent from B**: 10 feature, 2 mobile diagnostic, 8 WSUI. Across these histories, cherry reports 16 `+` and 4 `-` patches.
- Sole configured remote: `origin`, both fetch and push `https://github.com/azurekiln2333/qflistudio-core.git`.
- At the last successful tag inspection, this clone had no local tags and no remote `archive/*` tags were advertised. Proposed archive tags below are therefore **not yet established recovery refs**.
- Worker environment evidence: pane `w6A:p5`, `PI_PROVIDER=newapi`, `PI_MODEL=gpt-6.1-sol`, `PI_REASONING_LEVEL=max`.

## Complete ref ledger and per-tip preservation

All comparisons below are against frozen B. “Contained” means `merge-base --is-ancestor <tip> B` returned 0. “Divergent” means neither tip is an ancestor of the other. A retirement recommendation never authorizes this worker to alter a ref.

### Local heads

| Ref | Full tip SHA | Behind / ahead | Cherry + / - | Ancestry | Proposed disposition / preservation |
| --- | --- | ---: | ---: | --- | --- |
| `refs/heads/main` | `285747a00c2b3e4b7b15f54c417bb4aeb20e5501` | 0 / 0 | 0 / 0 | Equal B | Keep as integration branch; preserve B and its ancestors in main. |
| `refs/heads/feat/agent-conversation-ui` | `cfd2317cc47b66248ab670be59a93d12b6440393` | 1 / 10 | 10 / 0 | Divergent | Finish/review PR #1 with owner; retain ref and worktree until successful integration and dirty-file handoff. Preserve exact history by ancestry-preserving merge, or push `archive/feat/agent-conversation-ui` at the final tip if using squash/rewrite/abandonment. |

### Remote tracking refs and corresponding GitHub heads

Each `refs/remotes/origin/<name>` below matched GitHub `refs/heads/<name>` in the last successful `git ls-remote --heads origin` read. These rows cover **all** remote heads, not just branches reported by `git branch --merged`.

| Tracking ref | Full tip SHA | Behind / ahead | Cherry + / - | Ancestry | Proposed disposition / preservation |
| --- | --- | ---: | ---: | --- | --- |
| `refs/remotes/origin/main` | `285747a00c2b3e4b7b15f54c417bb4aeb20e5501` | 0 / 0 | 0 / 0 | Equal B | Keep GitHub main and tracking ref. |
| `refs/remotes/origin/ci/agents-tabs` | `d2eca95626726961fd5461e94e5c50c1389fd088` | 32 / 0 | 0 / 0 | Contained | Retire after root's refreshed ownership/ref check; exact tip already survives in main ancestry. No merge needed. |
| `refs/remotes/origin/ci/mobile-diag` | `8a03c3077c65c728dccf9c2841f75ad1cde7b6d4` | 36 / 2 | 1 / 1 | Divergent | **Archive**, not merge: push `archive/ci/mobile-diag` at this exact SHA, verify remote tag, then retire branch. Retains both diagnostic and equivalent-test commits. |
| `refs/remotes/origin/ci/mobile-files` | `d3d899571382121d3b5d69dd36b60222e5fa0b37` | 35 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/feat/agent-conversation-ui` | `cfd2317cc47b66248ab670be59a93d12b6440393` | 1 / 10 | 10 / 0 | Divergent | **Finish/merge PR #1**, subject to exact candidate PR gates and owner handoff. Same preservation requirement as local feature row. Do not retire now. |
| `refs/remotes/origin/feat/large-screen-workbench` | `ee83f1c0d72708547d0692e6cd05498d3539ce02` | 23 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/release/studio-git-ui-20261120` | `c619f9ff0e83341f4efb548ea58eb7af42a9f51f` | 147 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/release/v5.0.5-preview.1` | `72c0b0955e4ddd5215dc818327fa5a67a4be22f7` | 159 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/remote/cloudterminal-core` | `b8d08a6703afd480374807b11e0ff16d1276e246` | 244 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/thinking/contract` | `9a7cf78f0fd48bd32bb0fa5cdd8160a319d396e2` | 240 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/thinking/loop` | `f38db122020c0de48b54e7635d45b8a18c3ef60e` | 231 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/thinking/transport` | `05c7eb02c04397b4bb05986bd1fab533e42b419f` | 237 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact tip survives in main ancestry. |
| `refs/remotes/origin/thinking/ui` | `bac24058b97bbab1dfc3141c6fa7f2567bae1372` | 236 / 0 | 0 / 0 | Contained | Retire after refreshed check; exact merge tip survives in main ancestry. |
| `refs/remotes/origin/wsui/integration` | `0defbf39d1ef35e4eae43717e1a910da0f9cfbe5` | 20 / 8 | 5 / 3 | Divergent | **Archive/defer**, not wholesale merge: push `archive/wsui/integration` at this exact SHA and verify it before retiring. Keep semantic adoption review in the preserved-followups task. |

### Symbolic alias

`refs/remotes/origin/HEAD` points to `refs/remotes/origin/main`, resolving to **`285747a00c2b3e4b7b15f54c417bb4aeb20e5501`**. It is not an extra branch or unique history. Root must decide whether the literal final `git branch -a` requirement also removes this conventional local alias; its presence must not be mistaken for an unmerged branch.

## Non-contained histories: why finish versus archive

### 1. Conversation UI: needed active feature candidate, not superseded

**Recommendation: finish the existing PR, preserving current ownership.** All original eight feature commits are patch-unique relative to main; `lib/agent_ui` does not exist in B's tree. The later two commits add collaboration rules and PR workflow triggers, bringing the last observed feature tip to ten unique commits. No evidence establishes that current main replaces this delivery.

Evidence at feature SHA `cfd2317cc47b66248ab670be59a93d12b6440393`:

- `.trellis/spec/frontend/agent-conversation-ui.md:5-8`: shared conversation/local loading, standalone PC/tablet and Herdr workspace scope; local wave first, remote integration deferred.
- `lib/agent_ui/README.md:3-6`: provider-neutral models, bounded paging, lazy rows and inward adapter boundary.
- `.trellis/spec/frontend/agent-conversation-ui.md:34-99`: exact source identity, A-B-A generation guards, stable IDs, independent leases, hidden-view suspension, bounded append/history readers and explicit replacement/errors.
- Same spec `:127-135` and README `:112-120`: hosted regression requirements; device latency and production signing are outside those checks.
- Merge-base diff at the original product tip `cc67ceafc97cf20df07b4868946a5ff875815e8d`: **80 files, 16,854 insertions / 1,210 deletions**. At latest observed tip cfd2317: **81 files, 16,895 insertions / 1,210 deletions**. This is substantial product work, not a disposable diagnostic branch.
- `git diff --name-status bdf86f9...cfd2317 -- .trellis/tasks` showed no feature-authored task-file changes. The tracked task inventory had no dedicated conversation UI PRD/design/implementation directory; the current source spec and README are the available feature contracts. README `:13` refers to a “task's frozen API” without identifying that task. Root should link the original approval/API task before claiming complete requirement coverage.
- PR #1 body explicitly describes standalone local sessions, lazy shared conversation details, exact source binding, independent views and bounded readers. It defers remote integration and states the existing persisted tool/history text retains its 8Ki-character tail limit; do not enlarge this acceptance scope by inference.

Original feature commit chain, oldest first; all are `git cherry +` against B:

| SHA | Subject |
| --- | --- |
| `263642506cdba3938164de44be498bff6814dc71` | feat(agent-ui): share conversation timeline and cache local sessions |
| `b43c530a19a6411a28e8187a35401bfb1a73f27d` | fix(agent-ui): preserve tool status and expanded conversation actions |
| `52a64fd2fb6275f74c03ce8fee147acf272e8b91` | test(agent-ui): fix hosted formatting and listener inspection |
| `6cfc76475280c6b38afcd52a67f83c5b54af8afd` | feat(agent-ui): add standalone local sessions and incremental transcripts |
| `b82843380865b16b226898f6a8f8a778eb51b68f` | fix(agent-ui): repair hosted integration and cursor invalidation |
| `d1c53da266207d64434cc7c510e8f87d039be5a1` | test(agent-ui): align standalone fixtures and diagnose lease stalls |
| `cb392295025c67aafb686b3145a78f4c5d9ea75b` | test(agent-ui): keep lease cleanup in the real async zone |
| `cc67ceafc97cf20df07b4868946a5ff875815e8d` | test(agent-ui): repair retained workbench and workspace cleanup fixtures |
| `457e035c38e75fdc2e45d3e532304192e060163c` | docs(agents): adopt workspace collaboration rules |
| `cfd2317cc47b66248ab670be59a93d12b6440393` | ci: run Core checks for pull requests |

The first commit's parent is original baseline `bdf86f922eb259f191f4313508ed7156493b0cf1`. B's extra planning commit explains feature's one behind count; do not equate it with a missing product fix.

### 2. Mobile diagnostics: archive the history, do not narrow main CI

**Recommendation: archive exact tip `8a03c30`, then retire the branch.**

`git cherry -v B origin/ci/mobile-diag`:

- `+ 8d512245b3650aadcc8434ca134ab9b7c923d00c` — diagnostic workflow change only. Its `.github/workflows/core-check.yml` patch changes timeout **45 → 5 minutes** and replaces the complete suite with four selected mobile/sync suites while retaining the “complete test suite” label. This should not replace current full-suite gates.
- `- 8a03c3077c65c728dccf9c2841f75ad1cde7b6d4` — semantics-disposal test fix; patch-equivalent to main-contained `d3d899571382121d3b5d69dd36b60222e5fa0b37`.

Corroborating durable disposition: `.trellis/tasks/11-26-core-github-preservation/research/branch-dispositions.md:17,32,101,116` explicitly excludes the narrowed workflow and records the already-present test delta. Tip run **45164778222**, `core-check`, was success, job **137658782519**, but it used this narrowed historical workflow and is not full current acceptance.

Recovery target: **`archive/ci/mobile-diag` → `8a03c3077c65c728dccf9c2841f75ad1cde7b6d4`**. Preserve both commits through that tip, even though only one patch is unique.

### 3. WSUI rewrite: archive/defer unique polish, not a missing-feature merge

**Recommendation: archive exact tip `0defbf3`; retain future minimal-hunk review, not wholesale merge.** Three patches are equivalent to accepted history; five differ. This does **not** mean every remaining hunk is superseded or safe to discard.

`git range-diff --no-patch b8feb3e..476a30a b8feb3e..0defbf3` pairs the same eight workbench deliveries, with three `=` and five `!` entries. Accepted main already contains the other series ending at `476a30acee21dc486ee2849dd8064a7be665e4d5`.

| Branch SHA | Cherry | Main series counterpart | Subject |
| --- | --- | --- | --- |
| `c2ec08c722cb6e452217ba64261807bae6cf4af3` | + | `c7052282e7ed02989cb00ddec3bce079a7164160` | Simplify workbench chrome/editor shortcuts |
| `329f1782318b047e9a86fc930a2c6320a765598d` | - | `55d1927b747150215160ce0e887effe93d6ff9f5` | Open sessions in their own project/chat |
| `131baedef643dd0992320577e6305a885e728701` | - | `22306a7ec4eae0c20b344859e675dd6f7364c912` | Global UI zoom/large-screen settings |
| `a114dd6c518961c5e31e4185ff9cc29610c56f84` | + | `dd13e1fa30f3d99dcb2b4d2d210ae0e741a7505b` | MD3 shell/explorer |
| `2a3e7d2f98321bb0ccd10efe316344279ac5b8a6` | + | `79118c70c32eacd24ef5d60df23c9e043bba9eb5` | Material 3 editor visuals |
| `3134e1ab46850bed3a2dcdf32719b3d170948006` | - | `43b88ec9a08e37162ec32c74ad94b9d7e5ebd39c` | Agent density/adaptive intake |
| `9cb9e1b52ed01178f8f534ed562365b31594b51b` | + | `78512a9dd92bd82a2cb47cc81d3f9e9aa753b599` | Large-screen page layouts |
| `0defbf39d1ef35e4eae43717e1a910da0f9cfbe5` | + | `476a30acee21dc486ee2849dd8064a7be665e4d5` | Opt-in workbench screenshot job |

- Direct tree comparison `476a30a` → `0defbf3` still has **21 files, 2,326 insertions / 350 deletions**, including Explorer/header, Agent chrome, menu/rail/theme, settings and screenshot-test variants. These are real differences to preserve, not a zero-delta duplicate.
- Exact-tip hosted run **45687708978** is **failure**: `check` job **139464597278**, `screenshots` job **139464597589**, both failure. Do not cite the successful earlier run on different SHA `476a30a` as this tip's result.
- Durable evidence `.trellis/tasks/11-26-core-github-preservation/research/branch-dispositions.md:19,83,112,118,123` explicitly defers wholesale activation and preserves original/derivative provenance.
- `.trellis/tasks/11-27-core-preserved-followups/prd.md:12-15,28-29` keeps UI variants in planning and records original history in the external bundle. That historical backup was **not inspected or moved** by this worker.

Recovery target: **`archive/wsui/integration` → `0defbf39d1ef35e4eae43717e1a910da0f9cfbe5`**. This maintains public recovery after deleting the current public branch. Archive does not cancel the separate semantic follow-up task or release protected historical worktrees outside this inspection scope.

## Registered worktrees, live ownership and dirty preservation

Exactly two worktrees were registered in the final local snapshot:

| Worktree | Branch / observed HEAD | Status and ownership | Preservation decision |
| --- | --- | --- | --- |
| `E:/MyNewProjects/QFLIProjects/qflistudio-core` | `main` / `285747a00c2b3e4b7b15f54c417bb4aeb20e5501` | No tracked dirt; untracked rollout `research/` belongs to concurrent assigned workers. Root coordinator pane `w6A:p1` owns Git integration. | **Keep in place.** Outside Temp; report-only, no move. Stage owned reviewed research only. |
| `E:/MyNewProjects/Temp/agent-conversation-ui-20261201/qflistudio-core` | `feat/agent-conversation-ui` / `cfd2317cc47b66248ab670be59a93d12b6440393` | **Dirty `AGENTS.md`**, unstaged. No staged changes or nonignored untracked files reported at last check. Feature branch advanced twice during research; active work, not an abandoned checkout. | **Keep in place now.** Root must coordinate dirty-file ownership, finish PR gate, then detach at preserved exact SHA and use `git worktree move` to an unused `E:/MyNewProjects/Temp/ARecyclerBin/…` destination before retiring local branch. Never remove/delete it. |

### Ownership conclusion and limits

- Integration authority is **root coordinator `w6A:p1`**, per rollout `design.md:2` and the worker assignment. PR #1 uses the repository owner's `azurekiln2333:feat/agent-conversation-ui`; feature commits identify `azurekiln2333` as author. These identities are not evidence that a different live agent has relinquished the worktree.
- Herdr's final core-filtered snapshot showed exactly **five core panes**: root Codex `w6A:p1` plus Pi `w6A:p2`, `p4`, `p3`, `p5`, all with canonical core cwd. No pane had the exact Temp feature cwd. This does **not** establish inactivity: branch reflog shows new commits at **2026-12-02 03:23:19+08** (`457e035`) and **03:25:06+08** (`cfd2317`), and `AGENTS.md` changed again afterward.
- A distinct original feature-agent identity/handoff is **not established** by the inspected docs/metadata. Root must resolve that handoff through Herdr before moving the worktree; do not infer ownership from absence of a matching cwd.
- Historical owner `w5H:p1` is documented as no longer live in `.trellis/tasks/11-26-core-github-preservation/prd.md:9-10`; that same passage explicitly protects continuing WSUI work and requires renewed ownership coordination. It is not permission to delete old work.

### Dirty `AGENTS.md`: observed evolution and immutable content identities

Concurrent edits changed this file while the inventory was in progress. All of these observations are preserved as evidence; **this worker did not edit it**.

1. Initial feature HEAD **`cc67ceafc97cf20df07b4868946a5ff875815e8d`**: `git status --porcelain=v2` reported `.M AGENTS.md`, index/HEAD blob **`c3be9350aeb9194bb7a50b715873567ccb092779`**. Unstaged diff was **10 added lines** containing PR gates, worktree recycling and single-main preservation rules. File SHA-256 **`47925A321AEDC90A29200F090F83872D2A61B1C391FB3B513254D448D75CAF5A`**, length **6,656** bytes, last-write **2026-12-01T19:11:10.1838038Z**.
2. Concurrent feature commit **`457e035c38e75fdc2e45d3e532304192e060163c`** added **37 lines** to `AGENTS.md`. The worktree briefly reported clean. File SHA-256 at that observation: **`940B173959D0BB8A304FC9381B0BEF3605ED1C8120F7755F13F2F5CF31CE0C08`**.
3. Final snapshot at feature HEAD **`cfd2317cc47b66248ab670be59a93d12b6440393`**: unstaged `AGENTS.md`, index/HEAD blob **`3fc43474cda96aa9fd6c582b6339a04aa8688e1c`**. Diff **13 insertions / 10 deletions** relocates the existing Temp/canonical-path/Chinese-writing block and adds an English required-CI/tag-publication-skip statement. File SHA-256 **`29817615FBDB1964CFCFB98C565893ED74F2C8910D2D5F6CAEA838EC942186AB`**, length **9,581** bytes, last-write **2026-12-01T19:27:00.6099145Z**. Current dirty lines include the approved collaboration block at `AGENTS.md:76-112`; its relocation and new CI exception require the policy owner's review, not automatic staging by this worker.

A pushed tag preserves committed history only, **not these uncommitted bytes**. Preserve the full registered worktree and obtain the dirty-file owner's reviewed disposition. Do not reset, stash away, overwrite or assume a prior SHA-256 is the current content when root takes over.

## Open PR inventory and exact-SHA cloud state

### Open PRs

Initial open/all PR reads returned no PRs. During research the feature owner/integrator created the only subsequently observed PR:

| PR | Title | Head → base | State / owner / next gate |
| --- | --- | --- | --- |
| [#1](https://github.com/azurekiln2333/qflistudio-core/pull/1) | `feat(agent-ui): add local conversations and bounded session loading` | `feat/agent-conversation-ui` **`cfd2317cc47b66248ab670be59a93d12b6440393`** → `main` **B** | OPEN, non-draft; repository owner/source `azurekiln2333`, root `w6A:p1` owns integration acceptance under this task. Created `2026-12-01T19:23:54Z`, updated `19:25:12Z`; last metadata said mergeable true / unstable, **not green approval**. |

No other open PR was returned in the last successful complete list. PR counts and head SHAs are live state; root handles any later changes.

### Current candidate — not accepted by this report

At feature SHA **`cfd2317cc47b66248ab670be59a93d12b6440393`**, commit adds `pull_request` triggers to both workflow files. Last successful run reads showed:

| Run ID | Workflow | Event | Last observed state |
| --- | --- | --- | --- |
| **46726105907** | core-check | pull_request | queued, no conclusion |
| **46726106037** | core-consumer-check | pull_request | queued, no conclusion |
| **46726091473** | core-check | push | queued, no conclusion |
| **46726091498** | core-consumer-check | push | in_progress, no conclusion; updated `2026-12-01T19:28:24Z` |

Run URL form: `https://github.com/azurekiln2333/qflistudio-core/actions/runs/<ID>`.

Intermediate feature SHA **`457e035c38e75fdc2e45d3e532304192e060163c`** runs **46725748336** / **46725748339** were subsequently **cancelled**. They do not validate cfd2317. Main B had `core-check` **46724771637** queued and `core-consumer-check` **46724771883** success at the last successful read. Root must establish terminal results on the actual final candidate/main SHAs.

### Green original product tip — useful evidence, not the current PR gate

Both original feature-tip workflows at **`cc67ceafc97cf20df07b4868946a5ff875815e8d`** succeeded. Job metadata identifies GitHub Actions runners with `ubuntu-24.04`, runner group `GitHub Actions`.

| Run | Successful jobs |
| --- | --- |
| **46654460206**, core-check, push, completed `2026-12-01T13:25:05Z` | `check` **142667251392**; screenshots **142667250608**; interop canonical **142667251143**; legacy **142667251325**; relocated **142667251235**; missing-app-root **142667251183**; invalid-java-root **142667251410**. All seven jobs success. Main/legacy/canonical/relocated full-suite steps and screenshots ran successfully; expected conditional alternative steps were skipped, not whole verification jobs. |
| **46654460207**, core-consumer-check, push, completed `2026-12-01T13:17:32Z` | OHOS consumer **142667038196**, SDK `3.41.10-ohos-1.0.1` / `adaf911c35c9136a7d18fc424d714c9ec7724e60`; official consumer **142667038723**, SDK `3.50.1` / `ae9b586f34a8443573f82ef57c3bf914a908cbf7`. Both success. |

Selected immutable artifact metadata, all unexpired at the successful read; **no artifacts downloaded**:

| Artifact ID / name | Digest | Expiry UTC |
| --- | --- | --- |
| **15490807913**, `core-verification-cc67ceafc97cf20df07b4868946a5ff875815e8d` | `sha256:1bd69c74b8d37e758228eb05235a7c9907f86f817fe367a033efa83c6d3aeeef` | `2027-03-01T13:15:41Z` |
| **15490452464**, `workbench-screenshots-cc67ceafc97cf20df07b4868946a5ff875815e8d` | `sha256:6da705feb0e88b993e9abfd1ffccf634586b9285236b1d9a4eace022b3278a25` | `2027-03-01T13:15:41Z` |
| **15492142149**, `core-consumer-official-cc67ceafc97cf20df07b4868946a5ff875815e8d-1` | `sha256:a9d5fb0425b41d56bcf06d440b9a2adf1aa64f8419806416cfe8581df8eea713` | `2026-12-15T13:16:42Z` |
| **15491202444**, `core-consumer-ohos-cc67ceafc97cf20df07b4868946a5ff875815e8d-1` | `sha256:5b299c4dcef2275428e31e61f734798a9480785dab2b6659890584e253785935` | `2026-12-15T13:17:26Z` |

These are core verification/consumer/screenshot evidence, not application installers, production-signing evidence or physical-device performance acceptance. PR #1 also cites a paired App focused run; this worker did not independently audit that sibling-owned run and does not use it to certify core integration.

## Remaining root decisions and preservation gates

1. **Confirm feature ownership/requirements handoff.** Root integration authority is clear; a separate original feature-agent handoff and the README's referenced frozen-API task are not recorded in inspected core task docs. Keep the feature worktree protected while resolving them through Herdr and linking the governing requirement artifact.
2. **Review the dirty policy edit.** Reconcile the exact current `AGENTS.md` with the policy worker and approved rule source before committing or moving anything. This report records its bytes/hash, not policy approval of the added CI exception.
3. **Choose exact-history preservation for PR #1.** Prefer an ancestry-preserving merge. If root uses squash/rewrite or decides not to deliver it, preserve the final pre-integration tip with a pushed archive tag before retiring refs. Original cc67cea and intermediate 457e035 are ancestors of cfd2317; preserving the final chain preserves them too.
4. **Create and remotely verify both historical archive tags** at the exact mobile-diag / WSUI SHAs above before retiring those branches. Prior bundle/derivative preservation is not a substitute for keeping the currently public unique histories publicly recoverable when their branches disappear.
5. **Keep WSUI semantic follow-up distinct from branch cleanup.** Archival is the recommended rollout disposition. It does not assert every polish hunk is superseded or authorize applying the deferred research patches.
6. **Root completes live PR and main CI gates.** Required PR workflows were still pending on cfd2317 in this snapshot. Earlier success on cc67cea cannot substitute. Record final PR head, merge/main SHA, runs/jobs, archive-tag targets and worktree destination after root performs the operations.
7. **Move only after delivery/preservation and owner release.** Temp worktree may then be detached and moved intact with `git worktree move` under ARecyclerBin. Canonical outside-Temp checkout stays in place. Re-read status before the move and do not delete any files or use `git worktree remove`.
8. **Reconcile final refs/PRs after concurrency settles.** Refresh remote advertisements, recompute ancestry/cherry for moved tips, verify no new worktree ownership/dirt, retire reviewed ancestor refs, and decide the `origin/HEAD` alias interpretation. The desired single-main/no-open-PR state is not yet achieved by this report.

GitHub reads near the end returned EOF, forcibly closed connections and a Git HTTPS TLS handshake failure. Remote polling stopped; no newer CI or tag result is claimed. Root handles live checks and any session/network recovery. Research is complete at the snapshot boundary above.
