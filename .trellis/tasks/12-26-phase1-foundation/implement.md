# Implementation

Work through the items in order. Each item is one pull request against `main`.
Update this file in the same pull request, so another agent can continue.

| # | Repository | Branch | Content | State |
| --- | --- | --- | --- | --- |
| 1 | core | `feat/github-session-renewal` | Session renewal, push with the signed-in account | Green, core PR #13 |
| 2 | core | `feat/host-interface` | `lib/host` and the GitHub adapter | Green, core PR #14, builds on item 1 |
| 3 | server | `feat/project-registry` | New tables and API for the account project list | Green, server PR #3 |
| 4 | core | `feat/account-projects` | Project model, merge, state on this device, sync client | In review, core PR #15, builds on item 2 |
| 5 | next | `chore/core-pin` | Move `CORE_REF` after the core merges | Waits for merges |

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
