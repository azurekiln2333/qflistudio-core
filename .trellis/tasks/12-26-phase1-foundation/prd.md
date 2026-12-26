# Phase 1 foundation

User authorized on December 26, 2026: open branches and start, mainly in
`qflistudio-core` and `qflistudio-next`.

## Goal

Write the parts of the workbench plan that do not wait for the new UI.

## Outcomes

1. A GitHub sign-in renews itself. Phone push uses the signed-in account.
2. Hosting platforms sit behind one interface that declares capabilities.
   GitHub uses the same interface as later platforms.
3. A project belongs to the account. Local, cloud and GitHub copies of one
   project become one entry with a clear state on this device.
4. The server stores that list when the user is signed in with project sync on.
   It stores no code and no platform token.

## Decisions by the user

- One project is one repository. GitHub Actions only builds and tests.
- Projects are not split into cloud and local projects.
- Existing cloud projects and their data stay as they are.
- Merging waits for the user's word on the named pull request.

## Out of scope

Visible UI changes, the AI-to-build loop, encrypted token sync, runners,
remote connections and deploys. New behaviour stays off until the UI is ready,
except the sign-in and push fixes in outcome 1.
