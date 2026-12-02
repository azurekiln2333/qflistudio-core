# Tool-result copy implementation plan — T1–T3

## Conclusion and authority

Implement the approved JWT/TLS/local-port copy in the existing tool sources and widget test, using the existing Netrix catalog and a small optional summary-key/arguments seam. Preserve decoded data, certificate inspection behavior, local lookup/null branches and runner signatures. Do not add string-mirror tests or run network probes to validate copy.

- Source inspected at Core **`acf0720a4b75f2b27ce800b0f7259be0ae68f0c6`** (`git rev-parse HEAD`); line references below describe this source. Root owns all Git/PR/merge and assigns the implementation worktree. This worker owns this report only; no source/Git mutations, local product validation or cloud dispatch occurred.
- Approved audit: `E:/MyNewProjects/Temp/qflistudio-next-readme-20261202/.trellis/tasks/12-02-next-product-rollout/research/ui-copy-audit.md:147-171` (T1–T3), local-address row `:177`, localization handoff `:196-201`.
- Prior local-address decision: Core `research/ui-postmerge-patch-plan.md`, “Final-review additional UI pairs and state contracts”; `research/ui-copy.md`, “Final planning disposition after coordinator caller review”. Retain its existing approved CN/TW wording rather than silently substituting the audit's alternative.
- Formal handoff/green postmerge workflows and root ownership return were coordinator-supplied. This research did not independently recheck CI. Cross-app contract work remains separate and unfrozen.

## Actual locale and rendering pattern

- `lib/tools/ported/netrix_localizations.dart:10-41` supports zh-CN/zh-TW/en/ja/ko. `of(context)` falls back to the host locale when its own delegate is absent; `_text` chooses region, language, then English per key. Keep that mechanism and all existing ja/ko entries.
- Active tools use `ported/catalog.dart:1-23` → `netrix_registry.dart`; batch lists select IDs (`batch1.dart:17-29`, `batch2.dart:15-53`, `batch3.dart:14-44`). `NetrixToolPage` calls `tool.run(values)` without a locale (`netrix_tool_page.dart:70-82`) and displays `ToolResultView(result: _result!)` (`:177-180`).
- `ToolResult` currently holds only plain `summary` (`models.dart:31-48`); `ToolResultView` displays it verbatim (`netrix_common.dart:37-40`). Thus adding catalog translations without a rendering connection would not implement CN/TW/EN.
- Duplicate TLS surface uses the distinct `NetrixToolResult` (`lib/tools/netrix/batch2/batch2_models.dart:39-56`) and `batch2_network_tools.dart:526-543`. Bounded consumer lookup found its registration and tests, not the active ported page. Keep both source surfaces aligned; do not delete or reroute either implementation.

## Exact catalog keys and copy

The five keys below are **planned additions**, not existing keys. Add identical semantic entries to `_catalog['zh']`, `['zh-TW']`, `['en']` in `lib/tools/ported/netrix_localizations.dart`. New keys use the existing English fallback for other catalogs; do not invent ja/ko translations.

| Planned key | zh-CN | zh-TW | en |
| --- | --- | --- | --- |
| `jwtDecodedSignatureUnchecked` | `已解码 Header 和 Payload。签名未校验。` | `已解碼 Header 和 Payload。簽章未驗證。` | `Header and payload decoded. Signature not verified.` |
| `jwtNoSignatureSegment` | `此 JWT 没有签名段。` | `此 JWT 沒有簽章區段。` | `This JWT has no signature segment.` |
| `tlsInspectionMode` | `证书读取模式：接受校验失败的证书。` | `憑證讀取模式：接受驗證失敗的憑證。` | `Inspection mode accepts certificates that fail validation.` |
| `portReferenceMatch` | `本地端口表：{port} → {service}` | `本機連接埠表：{port} → {service}` | `Local port table: {port} → {service}` |
| `portReferenceMissing` | `本地参考表没有收录此端口` | `本機參考表未收錄此連接埠` | `This port is not listed in the local reference table.` |

### Existing local-address key: retain its identity

The assignment's `localAddressUnavailable` refers to the existing **`failedLocalAddress`** getter/catalog key (`netrix_localizations.dart:113`). Do **not** rename it or add an alias/new key.

| Catalog / source line | Exact current → approved planned value |
| --- | --- |
| zh `:249` | `暂时无法读取本机地址` → `无法读取本机地址` |
| zh-TW `:656` | `暫時無法讀取本機位址` → `無法讀取本機位址` |
| en `:356` | `Unable to read local addresses` — unchanged |
| ja `:456`, ko `:556` | Existing values unchanged |

The bounded lookup found getter/catalog entries but no direct `.failedLocalAddress` UI call. Do not claim this resource edit repairs a live interface lookup or change `localInterfaces()`/`error_local_interfaces` (`services/network_service.dart:530-545`).

## Smallest coherent implementation by file

1. **`lib/tools/ported/netrix_localizations.dart`** — add the five keys above and one narrow `resultSummary(String key, Map<String, String> arguments, {required String fallback})` resolver using `_text` and placeholder replacement (same replacement style as existing count methods `:48-54`). Unknown key must return `fallback`, not expose a raw key. Apply only the two local-address CN/TW edits. Keep locale resolution/delegate/error mappings unchanged.
2. **`lib/tools/ported/models.dart:31-48`** — add optional `String? summaryKey` and default-empty `Map<String, String> summaryArguments` to `ToolResult`. Preserve required title, existing summary fallback and all other fields/defaults. No change to `ToolRunner`, `ToolDefinition`, services, inputs or execution signatures.
3. **`lib/tools/ported/netrix_common.dart:12-40`** — use `NetrixLocalizations.of(context)` only to resolve a non-null `summaryKey`; otherwise retain `result.summary` verbatim. Keep card status/icon, summary position, rows, panels, copy actions and layout unchanged. Catalog lookup occurs at render time, not by capturing locale when an async run starts.
4. **`lib/tools/ported/netrix_registry.dart`** — attach keys/arguments and update CN fallback summaries only in `_runJwt` (`:1091-1103`), `_runTlsInspector` (`:1240-1255`) and `_runPortReference` (`:1275-1286`). Detailed branch requirements below. Do not localize unrelated tool titles, labels or descriptions in this patch.
5. Check the duplicate batch2 result surface for a renderer. Add locale metadata only where a consumer reads it. Preserve its existing direct result contract.
6. **`lib/tools/netrix/batch2/batch2_network_tools.dart:526-543`** — set TLS CN fallback to the exact new sentence and `summaryKey: 'tlsInspectionMode'`; leave arguments empty. Preserve all six rows and network-service call. No new duplicate renderer is needed; callers that render this result can consume the same catalog key. Do not claim a live localized batch2 page was found.
7. **`test/ported_tools_test.dart:355-358`** — update the one existing JWT literal assertion as below. All other test changes require root's separate review; no new test file, string table or forbidden-word sweep.

This optional metadata uses the existing catalog; it does not require a delegate registration, `ToolResult` redesign, global locale variable, result-text matching, or special-case interpretation of output text. Keep every non-target summary on its existing path. Recheck these exact hunks for concurrent changes in root's assigned worktree before implementation.

## Required branch and data preservation

### T1 — JWT

- Current branch `result.hasSignature ? '仅解码，不代表签名有效。' : '此 JWT 没有签名段。'` is at `netrix_registry.dart:1095`. Replace true fallback with the approved CN sentence; choose `jwtDecodedSignatureUnchecked` versus `jwtNoSignatureSegment` using **the same boolean**, no new verification logic.
- `decodeJwt` parses header/payload and sets `hasSignature` only from `parts[2].isNotEmpty` (`services/text_service.dart:82-115`). Keep three-segment/error checks, both Header/Payload panels, decoded content, titles and no-signature branch.
- A nonempty signature is not verified/valid/authenticated. The new wording must not imply verification, JWT trust, or authorization. No keys/crypto/network work belongs in this copy patch.

### T2 — TLS, both surfaces

- Replace `此工具为读取证书而接受无效证书，不代表证书可信。` in **both** `netrix_registry.dart:1247` and `batch2_network_tools.dart:533` with the CN `tlsInspectionMode` fallback and attach the same key.
- Both services explicitly set `onBadCertificate: (_) => true` (`ported/services/network_service.dart:499-519`; `netrix/batch2/batch2_network_service.dart:386-410`). This inspection behavior must remain visible; do not remove or change the callback as a wording fix.
- Retain host:port, Subject, Issuer, validFrom, validTo, DER size and their existing missing-value formatting (`netrix_registry.dart:1249-1254`; `batch2_network_tools.dart:535-540`). `TlsInfo` has no trusted/untrusted result (`ported/services/network_service.dart:125-142`; duplicate `:677-694`). Never add “trusted”, “verified”, “secure”, or an inferred chain/hostname validation result.

### T3 — local port table

- Keep `port = requirePort(...)` and nullable `_commonPorts[port]` lookup (`netrix_registry.dart:1275-1277`). When non-null, fallback becomes `本地端口表：$port → $service`, key `portReferenceMatch`, arguments `{'port': '$port', 'service': service}`; populate service only inside its non-null branch.
- When null, preserve `本地参考表没有收录此端口` as CN fallback and use `portReferenceMissing` with no service argument. Preserve title, port/service/transport rows, `service ?? '-'` and port-53 TCP/UDP condition (`:1278-1285`).
- No host input exists here, and no scan/connect call is made. The sentence labels a static reference table, not a discovered listening service. Do not add a network request, target-host claim, or fake “service running” status.

## Existing assertion and hosted checks

- Exact existing widget assertion: `test/ported_tools_test.dart:358`, `find.text('仅解码，不代表签名有效。')` → **`find.text('已解码 Header 和 Payload。签名未校验。')`**. Keep `JWT 已解码`, decoded `"sub": "1234"` assertions and supplied nonempty-signature input (`:344-358`). This is an existing tool execution/widget test, not a new text-only test.
- Retain `test/netrix_tools_contract_test.dart:39-93` registration/sample-run contracts and `:109-159` field/page checks. Their network tools can fail under the offline harness; those tests do not establish successful TLS trust/inspection or live service discovery.
- Retain `test/tools/netrix/batch2_tools_test.dart:168-250` validation-before-network checks (TLS whitespace refusal included) and existing batch2 registration/service tests. Do not add live TLS probes or a network-dependent test to check one sentence.
- Root runs the existing full **core-check** / **core-consumer-check** gates on the exact PR SHA through GitHub-hosted Actions and records terminal workflow/job results. Static review checks all five keys across CN/TW/EN, fallback behavior, placeholders and untouched service branches. No new string-mirror tests are requested and no validation is claimed here.

## Handoff

Root w6A:p1 owns source assignment, task activation, Git/PR/merge and publication. This report changes no implementation and supersedes no unrelated UI-copy/README drafts. Implement only after root assigns the worktree/files; coordinate `netrix_localizations.dart` with the existing local-address copy owner to avoid duplicate edits. Cross-app preflight is complete and remains gated on w6D:p1's separate 契约冻结.
