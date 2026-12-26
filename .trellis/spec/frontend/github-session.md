# GitHub session

## 1. Scope / Trigger

Read this contract when changing `lib/github`, or when code needs a GitHub token
for an API request, a clone, a fetch or a push.

## 2. Signatures

- `GitHubApi.refreshUserToken({required String clientId, required String refreshToken})`
  returns a `GitHubTokenGrant`.
- `GitHubTokenSession.decode(String)` and `encode()` own the vault format.
- `GitHubAuthController.freshCloneCredential()` returns a usable credential, or
  null when nobody is signed in or GitHub refused the renewal.
- `GitOperationException.authKind` marks a refused account.

## 3. Contracts

- A device-flow token refresh sends `client_id`, `grant_type` and
  `refresh_token`. It never sends a client secret, and the app holds none.
- The access token and the refresh token are one vault value. A token without a
  refresh token keeps the plain string format of earlier versions.
- GitHub accepts a refresh token once. All controllers in the process share the
  exchange for one stored value.
- A finished exchange replaces only the vault value that it started from. It
  never restores a value that a sign-out removed.
- A token is renewed five minutes before it expires, or after one 401.
- `buildCloneRequest` is synchronous. Await `freshCloneCredential()` before it.
- The native push and fetch read the token for each operation. They offer it
  only to an HTTPS `github.com` origin on port 443.
- The token prompt stays. It appears for other hosts, for signed-out users and
  after GitHub refuses the signed-in account.
- OpenHarmony has no vetted vault, so sign-in there stays unavailable.

## 4. Validation & Error Matrix

| Condition | Result |
| --- | --- |
| Refresh token refused, or no client ID in the build | Status 401, sign in again, connection entry stays |
| Network failure, access token still valid | Use the current token |
| Network failure, access token expired | Error is recorded, vault value stays |
| Vault rejects the new pair | Session continues, next renewal writes again |
| Push refused with 401, 403 or 404 | Token prompt |
| Any other push failure | Error message, no prompt |

## 5. Good / Base / Bad

- Good: `await controller.freshCloneCredential()` for each network operation.
- Base: `cloneCredential` for a check that starts no network operation.
- Bad: keep a GitHub token in a page field. It stops working after the renewal.

## 6. Tests Required

`test/github_session_renewal_test.dart`, `test/git_local_view_widget_test.dart`
and `test/git/native_git_backend_test.dart`.

## 7. Wrong vs Correct

Wrong: call `refreshUserToken` directly and write the result to the vault.

Correct: let the controller renew, so concurrent users share one exchange.
