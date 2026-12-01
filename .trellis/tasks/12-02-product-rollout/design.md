# Design
Coordinator exclusively owns Git mutations, task metadata, PR integration, archive tags, worktree moves and publication. Four Pi workers own disjoint policy, UI, portable-context/CI and branch-history reviews. Preserve concurrent changes.

Copy the approved collaboration block verbatim. Inspect Trellis provenance before changing allowlists. UI replacements use observable states without invented coverage dates or behavior changes.

Existing core-check and core-consumer-check remain cloud gates. Add missing pull_request triggers without weakening jobs. All code/workflow changes use a PR; merge only successful checks. Documentation changes are independent commits.

Compare branches to fetched origin/main using ancestry and git cherry. Preserve unique superseded histories under archive tags; finish recent needed work through a green PR. Inspect worktree status and ownership first. Verify absolute Temp-root containment before detaching and moving into ARecyclerBin. Detached worktrees remain intact and registered.
