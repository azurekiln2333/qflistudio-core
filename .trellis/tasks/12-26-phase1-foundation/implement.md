# Implementation

Work through the items in order. Each item is one pull request against `main`.
Update this file in the same pull request, so another agent can continue.

| # | Repository | Branch | Content | State |
| --- | --- | --- | --- | --- |
| 1 | core | `feat/github-session-renewal` | Session renewal, push with the signed-in account | Green, core PR #13 |
| 2 | core | `feat/host-interface` | `lib/host` and the GitHub adapter | Green, core PR #14, builds on item 1 |
| 3 | server | `feat/project-registry` | New tables and API for the account project list | Green, server PR #3 |
| 4 | core | `feat/account-projects` | Project model, merge, state on this device, sync client | Checks running at handover, core PR #15, builds on item 2 |
| 5 | next | `chore/core-pin` | Move `CORE_REF` after the core merges | Waits for merges |

## Handover, 2026-12-26

The owner paused code work on 2026-12-26 and wants plans only. Start again only
on the owner's word. All work is pushed. No pull request is merged.

| Pull request | Checked commit | Checks |
| --- | --- | --- |
| [core #13](https://github.com/azurekiln2333/qflistudio-core/pull/13) | `af67c37` | All green, [core-check](https://github.com/azurekiln2333/qflistudio-core/actions/runs/51940523270) |
| [core #14](https://github.com/azurekiln2333/qflistudio-core/pull/14) | `828f6cb` | All green, [core-check](https://github.com/azurekiln2333/qflistudio-core/actions/runs/51941656751) |
| [core #15](https://github.com/azurekiln2333/qflistudio-core/pull/15) | `6b15efa` | `core-consumer-check` green. [core-check](https://github.com/azurekiln2333/qflistudio-core/actions/runs/51942538030) was still running, read its result first |
| [server #3](https://github.com/azurekiln2333/azurekiln-qfli-server/pull/3) | `ba1e84c` | All green |

The run before `6b15efa` failed on one test and on formatting. Both are fixed in
`d964042`. This note was pushed without a build, so the head of #15 has no
checks of its own. The next push starts them.

What is left, in order:

1. Read the `core-check` result of #15. Fix it if it is red.
2. On the owner's word for each one, merge core #13, #14 and #15 in this order.
3. The owner backs up the server database. Then merge server #3 on their word.
4. Open `chore/core-pin` in `qflistudio-next` and move `CORE_REF`.
5. The owner sets `Contents: write` on the QFLI GitHub App.
6. Connect the list to the new home screen when its design is final.

## Item 1 notes

- Contract: `.trellis/spec/frontend/github-session.md`.
- GitHub's documentation requires no client secret to refresh a device-flow
  token. Never add one to the app.
- The QFLI GitHub App needs `Contents: write` before a push can succeed. Only
  the app owner can set it. Until then the push falls back to the token prompt.

## Item 2 notes

- Contract: `.trellis/spec/frontend/git-hosts.md`.
- No screen uses the registry yet.

## Item 3 notes

- A branch push runs `verify` only. The image job runs for `main` and `v*` tags.
- The user backs up the database before that merge. Add tables only.

## Item 4 notes

- Contract: `.trellis/spec/frontend/account-projects.md`.
- Nothing in the app creates the store yet. The new home screen connects it.
- Next, not started: a commit count call in the native plugin
  (`qflistudio-git`), so phones can show unpushed and missing commits.

## Order of the merges

Core items 1, 2 and 4 build on each other, so merge them in this order. After a
fix on an earlier branch, merge that branch into the later ones. Do not rebase.

## Rules for a successor

- Validate in GitHub Actions only. Do not run Flutter or Dart locally.
- `core-check` runs for pull requests with base `main`.
- Do not merge. Do not delete branches or files. List them for the user.
