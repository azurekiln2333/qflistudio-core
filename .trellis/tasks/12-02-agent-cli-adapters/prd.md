# Agent CLI adapters

User authorized on December 2, 2026. Priority precedes README closeout.

## Outcomes

1. Diagnose and report source file/line evidence for failed herdr discovery,
   each session-list source, and disabled historical-session input before code changes.
2. Discover herdr, codex, claude, pi, gemini, opencode, qwen, kimi,
   cursor-agent, copilot, git, gh and node from runtime PATH/PATHEXT. On Windows
   reload current Machine and User registry PATH rather than relying solely on
   the environment inherited by Explorer at application launch.
3. Add a Command-line tools settings page. Every row directly displays resolved
   path, version and status. Support explicit path overrides, redetection and
   persistence. Keep discovery failures distinct from authentication/protocol errors.
4. Use program interfaces for listing, opening, resuming, messaging, interrupting
   and approvals: Codex app-server JSON-RPC stdio, Claude Code stream-json,
   Pi RPC and generic ACP for supported other CLIs. Verify actual official
   docs and versioned source before implementation. Never invent methods or features.
5. File session inventory is permitted only when the relevant interface lacks
   listing. Historical transcripts do not replace protocol execution. Resume
   through the provider's interface; do not disable the composer solely because
   the session originated from history. Surface unavailable capabilities truthfully.
6. Reuse the shared conversation timeline and structured events. Show Codex
   reasoning summaries only; exclude encrypted_content from display, persistence
   and transcript fallback. Preserve command/file approval identities and raw
   provider decisions; unsupported operations stay hidden or explicitly unavailable.

## Related timeline request

Core owns shared UI implementation with w6A:p1. No process cards, backgrounds,
shadows or rounded containers. Center content in a maximum 760 logical pixels
with narrow-window margins. Only user messages may use a light bubble.
Group adjacent process records with two-level disclosure, real aggregate facts,
running/latest behavior and stable user expansion state. Normal line height and
comfortable message/group spacing replace the earlier compact-spacing request.
Keep final answers, changed filenames and real line counts, errors, approvals
and questions directly visible. Fold only process reasoning/output/read/search
and detailed tool records. Hosted golden tests produce before/after PR images.

## Validation and integration

No local build, test, analysis, lint, dependency install, simulator, product run,
WSL or artifact download. Use GitHub Actions for all validation. All code/workflow
changes use PRs; merge only after exact-head required checks succeed. Retain
unrelated agents' changes. Root commits each completed change and pushes.
Record exact source pins, run IDs and job conclusions. Validate main after merge.
No production signing or physical-device result is inferred from host CI.

## Investigation ownership

| Pane | Exclusive output |
| --- | --- |
| w6D:p2 | research/tool-discovery.md |
| w6D:p8 | research/session-inventory.md |
| w6D:p9 | research/read-only-composer.md |
| w6D:p4 | research/tool-settings-ui.md |
| w6D:pA | research/timeline-acceptance.md |
| Core w6A:p1 | Shared timeline code ownership and Core PR |
| Next root | Protocol research, design, integration, Git and direct CI polling |

This task starts from App 685f1fbb3689a05e406934f5d807823474e8f675 with
Core acf0720a4b75f2b27ce800b0f7259be0ae68f0c6. Reconcile the ongoing conversation
and product PRs before main integration. Do not overwrite their uncommitted files.
