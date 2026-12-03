# Agent CLI adapters implementation plan

## Ownership

All product code belongs in shared Core. The App lead owns Core branch integration, commits, PR and GitHub Actions. App changes only if a Core dependency pin/workflow update is required; App must not add parallel settings or CLI-host code.

| Owner | Exclusive files/responsibility | Dependency |
| --- | --- | --- |
| p2 discovery | lib/harness/cli_tools/{cli_tool_spec.dart,cli_tool_catalog.dart,cli_tool_result.dart,cli_tool_resolver.dart,windows_environment.dart,cli_tool_store.dart,cli_tool_controller.dart} and test/cli_tools | Freeze DTO/store API and CliToolInvocation/resolveInvocation before UI or host wiring. Own fresh launch environment and shell-shim support decisions. Inject registry, process and file access. |
| p9 protocol seam | lib/harness/protocol/{protocol_types.dart,protocol_transport.dart,protocol_session_pool.dart,adapter_registry.dart} and test/harness/protocol/protocol_contract_test.dart; legacy {agent_protocol.dart,protocol_session.dart,protocol_registry.dart} are export-only compatibility shims | Own bounded ProtocolHistoryPage/readRecentHistory, typed event/control projections, request ID correlation, supervised transport, independent leases, readiness and bounded history/live replay. No duplicate declarations in shims. |
| p8 Codex | lib/harness/protocol/codex.dart and fake-transport tests | p9 API frozen; fixture pinned to verified app-server schema. |
| p7 Claude and ACP | lib/harness/protocol/{claude.dart,acp.dart} and fake-transport tests | p9 API frozen; pin Claude CLI version and verified stdio-control fixture before enabling permission controls. Use negotiated ACP methods only. |
| pA Pi | lib/harness/protocol/pi.dart and fake-transport tests | p9 API frozen; use documented RPC only. |
| App lead | lib/harness/local/local_harness_host.dart and host integration tests; cross-owner routing, CI/PR/merge, task evidence | p2, p7-p9 contracts frozen. Resolve fresh launch invocations, replay protocol history and preserve both typed projections. Do not edit Herdr session references or timeline UI. |
| p4 Settings UI | lib/pages/command_line_tools_page.dart, its widget tests and the single route in lib/pages/settings_page.dart | p2 controller frozen. Preserve category indexes and visibility gates. |

The App lead owns LocalHarnessHost, so no adapter worker edits it. The App lead retains the Core worktree and branch.

## Execution order

1. Freeze the design DTOs and public methods, including fresh invocation resolution, bounded history reads, both shared event projections and tagged request IDs. p2 and p9 provide compile-ready contracts before dependent work begins.
2. Implement catalog, injectable Windows environment reader, bounded version probe, qfli_cli_tools.json store/controller, and provider override precedence. Resolve current environment/path again for every actual launch, enforce shell-shim support and preserve legacy custom provider data.
3. Implement supervised JSON-line stdio transport, type-preserving JSON-RPC request correlation, bounded input, stderr drainage, startup/exit errors, adapter registry and independent session leases. Keep request maps scoped to transport generation and session.
4. Implement Codex, Claude, ACP and Pi against fake transports and pinned official schemas. Build bounded history and live events through the same typed decoder. Enable Claude permission controls only for the verified CLI version/control schema. Keep protocol methods in adapters, not widgets.
5. Route protocol listing/open/resume/history through LocalHarnessHost. Use file inventory only for session references when a protocol has no list operation. Keep the PTY/file fallback for providers without a verified adapter; a selected adapter failure stays retryable for that exact identity. Do not touch Herdr host or session-reference code.
6. Add the Settings page from the shared catalog/controller. Wire it into the existing Editor Settings section and prove route entry does not initialize a host or process.
7. Verify typed event, permission and question projection. Preserve timestamps, source order, file paths/counts/diffs, plan/tool status and command details. Prove numeric/string request IDs return their original wire type, decisions stay exact and Codex encrypted_content never reaches UI, cache, persistence, logs or transcript fallback.
8. Run required hosted pull_request checks. Record exact App/Core SHAs, run IDs and job conclusions. Merge only when required PR checks succeed. Then verify main CI and preserve all unrelated work.

## GitHub Actions validation

Do not run local builds, tests, analyzers, formatters, lint, dependency resolution, install, product execution, WSL work or artifact downloads. Run every validation on GitHub-hosted PR workflows.

| Area | Hosted checks |
| --- | --- |
| Windows environment | Injected HKLM/HKCU/volatile registry cases; case-insensitive keys; PATH merge and variable expansion; PATHEXT ordering; inherited fallback; registry values are re-read on redetection and actual launch; quoted paths and .cmd/.bat metacharacters. |
| Resolver and store | Override precedence; invalid override retained; legacy provider fallback; cached detection never binds an executable launch; resolveInvocation returns current merged environment; fixed launch arguments; unsafe shims return unsupportedShellShim; prompt text stays on stdin; probe timeout/output cap; injected storage; writes serialize; absent fields default safely; unsupported platforms spawn nothing. |
| Settings page | Exactly 13 ordered rows; saved path/version/status; save/clear/recheck; unsupported mobile state; page open creates no host, mux, PTY or process. |
| Transport | Fragmented and multiple JSON lines; malformed/oversized frames; numeric 1 and string "1" correlate independently and respond with the original type; out-of-order replies; unknown/stale/cross-session IDs send nothing; stderr drain; early exit; bounded startup; idempotent close; supervisor owns only the spawned child. |
| History and projections | Bounded recent pages and exclusive cursors; original source order; live/history overlap replaces the same stable ID; timestamps agree in both projections; file path/additions/deletions/diff, plan/tool status and command details survive; approval/question IDs and options agree; unknown counts stay absent; replay overflow is explicit; no raw private fields enter model extra maps. |
| Codex | Initialize; paged thread/list; exact thread read/resume; prompt/interrupt; exact permission decision; schema/capability errors; encrypted_content excluded from both typed projections, model extensions, cache, persistence, logs and fallback. |
| Claude | Stream-json request/response; exact --resume ID; protocol history; file inventory only for listing; version-pinned control_request/control_response fixture and exact typed IDs; unsupported version/schema hides permission controls and sends no control response; no fabricated permissions; retryable process and decoding errors. |
| Pi | RPC startup; exact switch_session path; file inventory references only; protocol history; prompt/abort; no interactive picker or guessed identity. |
| ACP | Negotiated list/load/resume/prompt/cancel/permission; replay history supplied by a supported load/resume operation without inventing a history wire method; cursor/filter retention; auth method delegation; unsupported method is never sent. |
| Host and leases | Existing PTY/transcript regressions for providers without a verified adapter; protocol route uses a fresh invocation; opened protocol rows replay protocol history; file inventory never supplies protocol transcript content; selected-adapter failure creates no replacement or file fallback; exact identity; both typed projections reach the existing harness seam; view leases detach independently; shutdown leaves user daemon alone. |

All required workflows must trigger on pull_request. Record App/Core revisions and exact run IDs/conclusions in task evidence. Hosted checks do not establish device behavior or production signing.
