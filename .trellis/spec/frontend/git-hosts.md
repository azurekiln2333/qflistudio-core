# Git hosts

## 1. Scope / Trigger

Read this contract when adding a hosting platform, or when a feature needs
repositories, change requests, builds, logs or build files.

## 2. Signatures

- `GitHost` in `lib/host/git_host.dart` is the interface of every platform.
- `GitHostRegistry(Iterable<GitHost>)` finds a host by ID, remote or capability.
- `RemoteIdentity.parse(String)` compares HTTPS and SSH addresses.
- `PlainGitHost` serves any Git service with an address and a token.
- `GitHubHost({required GitHubAuthController auth, required GitHubApi api})`.

## 3. Contracts

- A host declares its capabilities. Callers check `can(...)`. They never test
  for a concrete platform or its ID.
- An undeclared capability throws `HostErrorKind.unsupported`. An adapter does
  not override the method.
- GitHub uses the same interface. It has no private path around it.
- `GitHubHost` shares the session of `GitHubAuthController`. The connection
  panel, the repository list and the clone flow behave as before.
- A host never exposes a token, except through `gitCredentials()`.
- `merge` applies only to `ChangeRequest.headCommit`.
- `openChange` returns the open change request of the branch when one exists.
- A log or an artifact redirects to a storage host. That request carries no
  GitHub token.
- `failedLog` returns raw build output. Remove secrets before it leaves the
  device.

## 4. Add a platform

1. Write one adapter under `lib/host/<platform>/`.
2. Add one entry where the app creates its `GitHostRegistry`.
3. Run `testGitHostContract` from `test/host/git_host_contract.dart` for it.

## 5. Current state

No screen uses the registry yet. The new home screen will create it.

## 6. Tests Required

`test/host/host_registry_test.dart` and `test/host/github_host_test.dart`.
