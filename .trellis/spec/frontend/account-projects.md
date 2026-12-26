# Account projects

## 1. Scope / Trigger

Read this contract before showing, adding or changing projects of an account,
or the state of a project on a device.

## 2. Signatures

- `AccountProjectStore({required CloudProjectScope scope})` in
  `lib/workbench/account_project_store.dart`: `load`, `add`, `update`,
  `remove`, `resolve`, `sync`.
- `ProjectRegistryApi` is the server side. `AccountProjectRegistryApi` binds it
  to one `CloudSession`.
- `mergeAccountProject({base, mine, theirs})` merges two edits.
- `LocalCopyInspector.inspect(Project)` reads the state of a folder.
- `buildProjectCatalog(...)` joins every copy into `WorkbenchProject` items.

## 3. Contracts

- An edit lands on the device first. It works without a connection.
- The client creates the project ID (`aproj_` and 32 hex digits). A repeated
  upload therefore never creates a second project.
- Every upload names the version it started from. On a newer version the store
  merges by field. Backups merge by platform.
- When both sides changed one field, the store keeps both answers, uploads
  nothing and waits for `resolve`.
- An edit wins over a removal on another device.
- The same repository on two devices becomes one project.
- Each account has its own store and file. Create a new store after an account
  change.
- A binding holds a platform, an address and a repository number. `add` and
  `update` remove a token from an address before anything is written. The
  server refuses an address that still has one.
- A name alone never joins two copies. A copy without a match stays visible as
  a project of its own.
- Existing cloud projects and folders are inputs of the catalog. Nothing
  converts, moves or removes them.
- `LocalCopyInspector` reads local data only and never fetches.
- A null count is unknown. Do not show it as zero.

## 4. State on this device

| Phase | Meaning |
| --- | --- |
| `notDownloaded` | No folder on this device |
| `downloading` | A download runs. `progress` is null without a known total |
| `partial` | Recent history only, or files that were not all fetched |
| `complete` | All files, and the whole history of a repository |
| `failed` | The last download failed, or the folder cannot be read |

`unpushed` and `behind` count against the last fetch. They come from
`GitTrackingReader`, which the desktop Git backend implements. The native
plugin for phones has no such call yet, so both counts are null there.

## 5. Current state

No screen uses this list yet. The new home screen will create the store, run
`sync` while project sync is on, and pass the states to the catalog.

## 6. Tests Required

`test/workbench/` and the tracking case in
`test/git/cli_git_backend_integration_test.dart`.
