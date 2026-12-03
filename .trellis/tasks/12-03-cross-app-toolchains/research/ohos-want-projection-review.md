# OHOS Want metadata projection review

Status: **review proposal only; not adopted**. Current Next authority is revision 1 amendment 4, `bd9a9e5fd29ed2fbdaef3309efb719ea43fcbfcd`. Amendment 4 changes opaque-token rules only; this metadata projection remains proposed. The amendment-3 foundation is `2ceb001003b4185b01544242116bb7fb0d07e1e4`.

Scope: verify the Go report against exact Core and OpenHarmony sources, then propose an additive native-Want projection. No production changes, transport amendment, budget reduction, build, test, formatter, dependency installation, artifact download, or workflow dispatch accompanies this report.

## Conclusion

The reported compatibility conflict is confirmed **if the platform adapter forwards native Want parameters unchanged**. Core permits only three OS caller keys. The reviewed local runtime path additionally writes caller PID, ability name and clone index, and conditionally writes signature/native metadata. A legitimate request carrying any of these extra keys reaches Core's unknown-key rejection. This is a source-level integration finding, not a claim of an observed device failure.

Use a reviewed, exact-key native metadata projection before the existing closed protocol decoder. Preserve the authentication trio and every protocol field. Consume only explicitly reviewed optional OS metadata; reject unknown fields. Do not accept arbitrary `ohos.*` fields or project every unknown key away. Keep the existing snapshot budget. The separate IPC transport question remains with root and Next.

## Immutable source receipts

Core repository: `E:/MyNewProjects/Temp/qflistudio-core-toolchains-20261203`.

| Source | Immutable revision | Path | Git blob |
| --- | --- | --- | --- |
| Core request codec | `009fbc3c23860780f9383a4c994fa95b3334b6b8` | `interop/ohos/receiver/v1/request_codec.ets` | `e5f484422f915eed83e0edfa4d09ad7f1f6bbdc9` |
| Core identity normalization | same Core revision | `interop/ohos/receiver/v1/identity.ets` | `76127d26760cc5c09ff2d502ab3bf4b1e09471b5` |
| Core portable types | same Core revision | `interop/ohos/receiver/v1/types.ets` | `e781eadfe180c2db0d714890833817e35cf526a7` |
| `openharmony/ability_ability_runtime` | `7ac9d0eba2f0ae1b933c7f1b6b1075f2e3373582` | `services/abilitymgr/src/utils/update_caller_info_util.cpp` | `7413985adabd3fcb9bfa9116afbd6658a6a957ee` (15,908 bytes) |
| same runtime | same runtime revision | `services/abilitymgr/include/utils/update_caller_info_util.h` | `b1acd0df3ed9fc02f5a86a06d13da0b49fa46143` |
| same runtime | same runtime revision | `services/abilitymgr/src/ability_manager_service.cpp` | `6029af23576aaf9e58b444df9ff9acadc558228e` |
| `openharmony/ability_ability_base` | `9a6e5e01e41eb6398a49433ecc3464a334d24680` | `interfaces/kits/native/want/src/want.cpp` | `df2797aa6f9508e281c1a1a670af90f806be5185` (74,562 bytes; lines 194–202) |
| `openharmony/docs` | `f41b9345badd47c7ab0c263344cd7f4b5a549afb` | `en/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md` | `159d6e4eeb4b8b7a6e071ba922a7dea92053a2bf` |

Runtime `7ac9d0e` was resolved through GitHub commit metadata to the full runtime revision above. The utility blob was found through that revision's Git trees, not a mutable default branch. The `want.cpp` receipt is an independent key-string provenance pin at `openharmony/ability_ability_base@9a6e5e01e41eb6398a49433ecc3464a334d24680`, lines 194–202. It is **not manifest-paired** to runtime `7ac9d0eba2f0ae1b933c7f1b6b1075f2e3373582`; do not present the two source revisions as a jointly built product.

## Exact keys, types and injection control flow

In this table, `utility` means `openharmony/ability_ability_runtime@7ac9d0eba2f0ae1b933c7f1b6b1075f2e3373582`'s pinned `update_caller_info_util.cpp`; `base` means the independent `openharmony/ability_ability_base@9a6e5e01e41eb6398a49433ecc3464a334d24680` `want.cpp` key-string receipt, lines 194–202; `docs` means the pinned English Want API document. The base receipt is not manifest-paired to the runtime revision. The keys below are literal parameter names, not protocol keys inferred from C++ symbol names.

| Exact parameter key | Native value and control flow | Public JS documentation type | Proposed classification |
| --- | --- | --- | --- |
| `ohos.aafwk.param.callerBundleName` | String; local ability record or UID lookup; utility 74–100, 315–319; base 195 | string; docs 44 | Authentication trio: retain |
| `ohos.aafwk.param.callerUid` | `int32_t`; IPC caller, overwritten; utility 62, 66–67; base 200 | number; docs 44 | Authentication trio: retain |
| `ohos.aafwk.param.callerToken` | `int32_t` cast of IPC calling token; overwritten; utility 61, 64–65; base 194 | string; docs 44 | Authentication trio: retain and normalize string/integer |
| `ohos.aafwk.param.callerPid` | `int32_t`; IPC caller, overwritten; utility 63, 68–69; base 201 | string; docs 44 | Optional metadata: strip/ignore, never authenticate with it |
| `ohos.aafwk.param.callerAbilityName` | String; ability name or empty; utility 92, 98–99, 321–325; base 196 | string; docs 44 | Optional metadata: strip/ignore |
| `ohos.param.callerAppCloneIndex` | `int32_t`; app index or zero; utility 93, 100, 327–331; base 202 | number; docs 44 | Optional metadata: strip/ignore |
| `ohos.aafwk.param.callerAppId` | String; signature lookup when bundle manager exists; utility 101, 104–117; base 198 | string; docs 44 | Optional metadata: strip/ignore |
| `ohos.aafwk.param.callerAppIdentifier` | String; same conditional signature lookup; utility 101, 104–117; base 199 | string; docs 44 | Optional metadata: strip/ignore |
| `ohos.aafwk.param.callerNativeName` | String; set when no ability record and bundle remains unresolved; utility 75–90; base 197 | string; docs 44 | Optional metadata: strip/ignore; does not establish Studio identity |

The local start branch calls this utility from `ability_manager_service.cpp:1231–1235` when not starting as caller; `:1924–1926` shows the corresponding start-options branch. The utility replaces token/UID/PID before resolving the ability record. Its no-record branch returns at line 94; the ability-record branch reaches signature enrichment at line 101. Header line 37 makes `UpdateSignatureInfo(..., isRemote=false)` the local default. Thus the nine fields are conditional as described, not an assertion that every Want contains all nine. Presence of a metadata key is not proof that its value was system-written: `callerNativeName` and signature keys are not cleared on every branch when their producer is unavailable. Treat every projected metadata value as untrusted and discard it; never use it for authorization, routing or policy.

The other utility paths are distinct:

| Utility path | Verified behavior | Projection boundary |
| --- | --- | --- |
| `UpdateCallerInfoFromToken`, 225–253 | Uses an ability record for identity/PID, then ability/clone/signature metadata | Must retain the same trio; supported route needs its own adapter receipt |
| `UpdateAsCallerSourceInfo` and helpers, 120–222 | Clears caller fields, then chooses dialog, SA-token or stored-caller provenance | Do not assume ordinary IPC-caller provenance for these routes |
| `UpdateBackToCallerFlag`, 256–274 | Adds string `ohos.extra.param.key.callerRequestCode` only for positive request code with caller record; literal at 43 | Exact optional metadata candidate, not an authentication input |
| `UpdateDmsCallerInfo`, 277–313 | Uses separate source-caller fields; literals at 35–39 | Remote/DMS authentication is outside this local projection |

The exact DMS keys are `ohos.dms.param.sourceCallerBundleName`, `ohos.dms.param.sourceCallerAbilityName`, `ohos.dms.param.sourceCallerNativeName`, `ohos.dms.param.sourceCallerAppId`, and `ohos.dms.param.sourceCallerAppIdentifier`. Do not substitute them for the local authentication trio.

`ohos.anco.param.callerUid` and `ohos.anco.param.callerBundleName` are removed for non-Anco/non-broker callers (utility 40–41, 56–60). The utility also removes `ohos.aafwk.app.restart`, `isShellCall` and `ohos.ability.param.realCallerKey` (utility 42–44, 70–72). These removal sites do not establish a general right to accept or trust these keys on the supported local route.

### Documentation-only metadata, kept distinct from utility injection

Docs line 44 also lists the following system-assigned parameters. The inspected caller utility does **not** establish their insertion control flow. They may be included only as explicitly reviewed metadata cases for the selected SDK/route; their namespace does not imply approval of other keys.

| Exact parameter key | Documented type | Proposed treatment after adapter review |
| --- | --- | --- |
| `component.startup.newRules` | boolean | Optional metadata, never protocol control |
| `moduleName` | string | Optional metadata; distinguish it from the top-level Want field |
| `ohos.ability.params.abilityRecoveryRestart` | boolean | Optional metadata, not a reason to restart a Core session |
| `ohos.extra.param.key.showMode` | `wantConstant.ShowMode` enum | Optional metadata; use the selected SDK's enum representation |

## Why current Core rejects the raw map

- `identity.ets:4–6` names only bundle, UID and token. `:8–24` normalizes nonnegative signed-int32 decimal strings or integer numbers and requires a nonzero token. It does not use PID, clone index, ability name or signature metadata for authorization.
- `request_codec.ets:54–76` derives correlation from the normalized caller and the existing protocol/session binding. `:191–194` then checks every parameter key against the closed protocol set plus exactly those three caller keys. A valid native `callerPid` is absent from that set and therefore returns `bad_request`.
- `receiver_host.ets:85–95` authenticates/correlates before request decoding. The projection must preserve that ordering and silent handling of untrusted callers.
- `types.ets:2–10` describes the portable scalar/array map, not the native Want's general `Record<string,Object>`. A raw cast is neither metadata projection nor validation.

The string/integer discrepancy is real at the **source-contract** level: docs line 44 says caller PID/token are strings; utility 61–69 writes native integers. This review has not proved the native-to-ArkTS conversion for the selected device/SDK. Keep the existing token string/integer normalization and reject invalid/boolean/fractional/out-of-range identities. PID is ignored metadata and must not be added to `SystemCaller` or promoted to an authentication fallback.

## Additive projection proposal for Core/Next review

1. Add a platform-boundary helper for the actual Ability-delivered local Want. Keep existing portable receiver entrypoints and protocol schemas. Its reviewed runtime profile pins the SDK, local delivery route and exact metadata-key set above. Cross-device/as-caller/Anco/DMS routes are not implicitly admitted by this helper.
2. Read the authentication trio directly from the received system Want. Apply current normalization and Studio/session correlation; never replace it with application `callerBundle`, PID, app ID, clone index, a project field or caller-supplied metadata. Untrusted identity remains silent before staging, runtime work or callbacks.
3. Enumerate every own raw parameter key once. Keep the trio in the projected map because current `identity.ets` consumes it. Copy protocol keys unchanged, preserving their types and values. Strip/ignore only exact keys from the reviewed optional metadata set; never consume their values as application inputs or policy. Unexpected representations of an admitted metadata field fail the authenticated projection rather than gaining a new coercion rule.
4. Every remaining key is an unknown protocol input and must still fail. The helper may retain representable unknowns for the existing `request_codec.ets:194` rejection, or report the equivalent correlated `bad_request` when a value cannot fit the portable type. It must not build a protocol-key-only map that silently drops unknowns, and must not exempt keys by `ohos.*`, `component.*` or any prefix.
5. Pass the immutable projected map, original reviewed URI/flags/type and existing correlation to the shared receiver. This minimal compatibility shape needs no new public Want key, protocol revision, caller-selected runtime profile or broad object type. Keep metadata matching and protocol rejection in separate tables/functions so later additions receive source/SDK review.
6. Include the six extra local caller metadata key names in the initial proposed profile, solely so the adapter can strip/ignore them before closed protocol decoding. Their values are never trusted. `callerRequestCode` and the four documentation-only keys require explicit profile approval for the selected route; do not call them verified utility injections. Unsupported keys remain rejected until that review completes.

These are proposed internal adapter semantics only. The current raw-map entrypoint remains closed. The platform profile is selected by installed application code, not by a parameter in the incoming Want.

## IPC constraint: evidence only, no budget change

At docs commit `f41b9345badd47c7ab0c263344cd7f4b5a549afb`, the English file states a 100 KB Want constraint at **line 20**, and a 100 KB WantParams constraint plus alternate data-transfer guidance within **line 44**. English line 16 is the API-version note, not the size constraint. The Chinese file at the same commit distinguishes API 23+ (200 KB) from API 22 and earlier (100 KB), in lines 22–23; it is not a product/SDK adoption receipt.

This projection runs **after delivery** and cannot repair an IPC size failure. It cannot justify transmitting a 256 KiB snapshot inline, silently dropping source bytes, or shrinking the agreed snapshot allowance. Core's `request_codec.ets:12–13` retains `MAX_INPUT_BYTES=262144` and `MAX_INPUT_FILES=64`. Root/Next must resolve transport framing and overhead against the selected SDK separately. This report changes neither transport nor those budgets.

## Proposed hosted acceptance, not executed

- A valid correlated local request plus each approved metadata key still decodes; cover conditional absence and the complete normal-ability metadata set.
- Exercise token decimal-string and integer representations, preserving existing int32 validation. Exercise both documented/native PID representations as ignored metadata. Reject invalid admitted metadata types according to the reviewed profile.
- Spoofed/missing trio, wrong bundle, session/token/generation mismatch and a supplied app ID/PID/clone index cannot authenticate. Untrusted callers remain silent.
- Unknown ordinary keys and unknown `ohos.*`/`component.*` keys still reject. Unknown object/function-shaped inputs cannot disappear during scalar projection.
- Metadata cannot modify argv/options, URI/flags, callback route, cancellation binding, snapshot size, session generation or runtime profile. Preserve original protocol values and the independent finite-input checks.
- Use real cold and warm local Ability delivery to record actual parameter names/types under the exact SDK/runtime. A fixture proves helper behavior, not platform provenance or native-to-ArkTS representation.

## Handoff

Required before production edits: Core/Next review of the exact metadata profile and helper boundary; separate root/Next transport decision; exact implementation pin and hosted behavior checks; platform evidence for local OS provenance and represented types. No proposed change is adopted by this report.

All repository/source inspection was read-only. The only workspace write authorized for this task is this research document. No peer production files, Git state, artifacts or running product processes were changed.
