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

## Proposed six-key input representation contract

This table closes the proposed input contract for the **six exact local metadata keys only**. It does not change current Core decoding or approve an SDK/route. The native column describes writes in the pinned utility, not values observed in ArkTS. The docs column describes the independently pinned API document, not a native-to-ArkTS conversion receipt. Neither the independent base key-string pin nor the docs pin establishes a jointly built SDK/runtime/device.

The following are research predicates, not new exported types or Want parameters:

- **I32**: a primitive `number`, finite and integral, in `-2147483648..2147483647` inclusive. Numeric negative zero counts as zero. Reject fractions, `NaN`, infinities and overflow. This proposed range follows native `int32_t` storage width only; it is not an observed ArkTS range or an identity-policy extension. Do not infer nonnegative metadata, a smaller maximum clone count or a PID-liveness requirement.
- **D32**: a primitive `string` equal to `0` or matching the complete ASCII decimal grammar `-?[1-9][0-9]{0,9}`, with its signed base-10 value in `-2147483648..2147483647` inclusive. Reject empty strings, a plus sign, negative zero, leading zeroes, whitespace, fractional/exponent notation, non-ASCII digits and overflow. This is a proposed PID-string grammar and native-width range; docs line 44 specifies `string` but supplies neither. Do not use permissive numeric coercion or `parseInt` prefix acceptance.
- **T**: any primitive `string`, including empty, with length zero or greater and no added per-field maximum or character grammar. The pins supply no string-length, nonempty or identifier-pattern rule for these ignored fields. This proposal deliberately adds none; it does not assert that native producers emit every ArkTS string. Do not trim, normalize, parse or copy the value into protocol input. Existing protocol validation and delivery/snapshot limits remain independent.

| Exact stripped key | Pinned native write type | Pinned docs type | Proposed raw ArkTS input when present |
| --- | --- | --- | --- |
| `ohos.aafwk.param.callerPid` | `int32_t`; utility 63, 68–69 | `string`; docs 44 | **I32 in candidate N**, or **D32 in candidate S**; these are mutually exclusive review alternatives, not an automatically accepted union |
| `ohos.aafwk.param.callerAbilityName` | String, possibly empty; utility 92, 98–99, 321–325 | `string`; docs 44 | **T** in either candidate |
| `ohos.param.callerAppCloneIndex` | `int32_t`, including the zero fallback; utility 93, 100, 327–331 | `number`; docs 44 | **I32** in either candidate; decimal strings are not admitted |
| `ohos.aafwk.param.callerAppId` | String; utility 101, 104–117 | `string`; docs 44 | **T** in either candidate |
| `ohos.aafwk.param.callerAppIdentifier` | String; utility 101, 104–117 | `string`; docs 44 | **T** in either candidate |
| `ohos.aafwk.param.callerNativeName` | String; utility 75–90 | `string`; docs 44 | **T** in either candidate |

Every key is optional: absence needs no replacement or default. When present, its value must satisfy its selected predicate before it is discarded. Reject `null`, `undefined`, booleans, arrays, objects, boxed primitives, functions, symbols and bigints for all six keys. Also reject any other value outside that key's predicate; never stringify or silently drop an unsupported representation. I32/D32 apply only to discarded metadata: they must not replace the trio's existing nonnegative signed-int32 normalization or nonzero-token requirement.

### SDK/route binding remains an adoption gate

| Review-only candidate | PID representation | Other five representations | SDK/route evidence status |
| --- | --- | --- | --- |
| N | I32 only | As specified above | The packaged SDK declaration receipt below supplies no PID/route binding or delivered-ArkTS receipt; native integer writes alone do not select N |
| S | D32 only | As specified above | The packaged SDK declaration receipt below supplies no PID/route binding or delivered-ArkTS receipt; the documented PID string alone does not select S |

Both candidates concern the **same proposed ordinary local, non-as-caller Ability-delivery boundary** already scoped above. They add no route. Before adoption, Core/Next must bind exactly one candidate to the installed adapter's immutable source revision, exact SDK/API build and selected delivery entrypoint, with actual cold/warm delivered-key/type evidence for that entrypoint. The `ability_manager_service.cpp` callsites are native control-flow receipts, not proof of those ArkTS representations. Record any runtime/base/SDK pairing only with its own manifest receipt; none is supplied here. The installed adapter selects the profile, never the incoming Want, and no numeric/string fallback or representation auto-detection is proposed.

This six-key table admits neither `callerRequestCode` nor the four documentation-only candidates, removed keys or DMS keys. Their separate review status is unchanged. It also does not prove OS provenance: fields can survive branches without being overwritten. Read the authentication trio from the original Ability-delivered system Want, retain current normalization and correlation, and require the existing OS-injection provenance evidence independently. A projected fixture or a caller-supplied map cannot establish that evidence. Do not use any of the six fields to repair missing/invalid identity. Authenticate/correlate before reporting a representation error: an untrusted caller remains silent; an authenticated unsupported representation fails as correlated `bad_request` before staging or runtime work.

## Additive projection proposal for Core/Next review

1. Add a platform-boundary helper for the actual Ability-delivered local Want. Keep existing portable receiver entrypoints and protocol schemas. Its reviewed runtime profile pins the SDK, local delivery route and exact metadata-key set above. Cross-device/as-caller/Anco/DMS routes are not implicitly admitted by this helper.
2. Read the authentication trio directly from the received system Want. Apply current normalization and Studio/session correlation; never replace it with application `callerBundle`, PID, app ID, clone index, a project field or caller-supplied metadata. Untrusted identity remains silent before staging, runtime work or callbacks.
3. Enumerate every own raw parameter key once. Keep the trio in the projected map because current `identity.ets` consumes it. Copy protocol keys unchanged, preserving their types and values. For each of the six exact metadata keys, require the selected predicate in the proposed representation table, then strip/ignore the value; never consume it as application input or policy. An unsupported representation fails the authenticated projection rather than gaining a coercion rule or being discarded without validation.
4. Every remaining key is an unknown protocol input and must still fail. The helper may retain representable unknowns for the existing `request_codec.ets:194` rejection, or report the equivalent correlated `bad_request` when a value cannot fit the portable type. It must not build a protocol-key-only map that silently drops unknowns, and must not exempt keys by `ohos.*`, `component.*` or any prefix.
5. Pass the immutable projected map, original reviewed URI/flags/type and existing correlation to the shared receiver. This minimal compatibility shape needs no new public Want key, protocol revision, caller-selected runtime profile or broad object type. Keep metadata matching and protocol rejection in separate tables/functions so later additions receive source/SDK review.
6. Include only the six extra local caller metadata key names in the initial proposed strip profile, with the exact predicates and unresolved SDK/route binding above. Their values are never trusted. `callerRequestCode` and the four documentation-only keys require separate explicit profile approval for the selected route; do not call them verified utility injections. Unsupported keys remain rejected until that review completes.

These are proposed internal adapter semantics only. The current raw-map entrypoint remains closed. The platform profile is selected by installed application code, not by a parameter in the incoming Want.

## IPC constraint: evidence only, no budget change

At docs commit `f41b9345badd47c7ab0c263344cd7f4b5a549afb`, the English file states a 100 KB Want constraint at **line 20**, and a 100 KB WantParams constraint plus alternate data-transfer guidance within **line 44**. English line 16 is the API-version note, not the size constraint. The Chinese file at the same commit distinguishes API 23+ (200 KB) from API 22 and earlier (100 KB), in lines 22–23; it is not a product/SDK adoption receipt.

This projection runs **after delivery** and cannot repair an IPC size failure. It cannot justify transmitting a 256 KiB snapshot inline, silently dropping source bytes, or shrinking the agreed snapshot allowance. Core's `request_codec.ets:12–13` retains `MAX_INPUT_BYTES=262144` and `MAX_INPUT_FILES=64`. Root/Next must resolve transport framing and overhead against the selected SDK separately. This report changes neither transport nor those budgets.

## Proposed Core hosted checks, not executed

These are proposed helper checks after owner adoption, not additional acceptance requirements for the current frozen Core implementation.

- A valid correlated local request plus each of the six metadata keys still decodes under its explicitly selected candidate; cover absence and the complete normal-ability metadata set. Every retained trio/protocol value remains unchanged.
- Exercise existing token decimal-string/integer normalization independently of PID. For candidate N, PID accepts numeric `-2147483648`, zero and `2147483647` and rejects strings. For candidate S, PID accepts strings `-2147483648`, `0` and `2147483647` and rejects numbers, empty strings, `01`, `+1`, `-0`, whitespace, fractional/exponent notation, non-ASCII digits and overflow. Never retry a failed candidate as the other candidate.
- Clone index accepts numeric `-2147483648`, zero and `2147483647` in either candidate and rejects strings. I32 rejects fractions, `NaN`, infinities and values below/above its bounds. All four T fields accept empty and nonempty primitive strings and reject nonstrings; cover every six-key row with `null`, `undefined`, boolean, array, object and boxed-primitive failures. Unsupported function/symbol/bigint values cannot vanish during projection.
- Spoofed/missing trio, wrong bundle, session/token/generation mismatch and a supplied app ID/PID/clone index cannot authenticate. Invalid metadata does not change silent handling of untrusted callers; authenticated representation failures return correlated `bad_request` without staging or runtime work.
- Unknown ordinary keys and unknown `ohos.*`/`component.*` keys still reject. The unapproved documentation-only, request-code and DMS keys remain unknown. Unknown object/function-shaped inputs cannot disappear during scalar projection.
- Metadata cannot modify argv/options, URI/flags, callback route, cancellation binding, snapshot size, session generation or runtime profile. Preserve original protocol values and the independent finite-input checks.

## Separate consumer/device adoption evidence, not executed

Use real cold and warm local Ability delivery at the exact selected SDK/API, adapter revision and entrypoint to record parameter names, raw ArkTS types and representative values. Bind the reviewed candidate to those receipts and establish local OS-injection provenance separately. These remain consumer/device gates, distinct from Core hosted fixture acceptance. A fixture proves helper behavior, not platform provenance, native-to-ArkTS conversion, a runtime/base/SDK pairing or device execution.

## Handoff

Adoption requires Core/Next approval of the exact six-key predicate table, one SDK/route representation binding and the helper boundary. A separate root/Next decision still owns transport. Any implementation must carry its own exact source pin and hosted behavior checks; consumer/device receipts must separately establish delivered representations and local OS provenance. No proposed change is adopted by this report.

All repository/source inspection was read-only. The only workspace write authorized for this task is this research document. No peer production files, Git state, artifacts or running product processes were changed.

## Java packaged SDK declaration receipt — supplement only

Java receipt: `4b6efd1bd76ea157219ed173e139dfdeccba431b`, `.trellis/tasks/12-03-cross-app-toolchains/research/hosted-sdk-identity.md:7–53` (blob `ab0560ad5d5211dfaafc12b87a3e0629a7f44c30`). Independently checked against exact Git objects and the hosted job log; no local SDK or artifact download.

- **Source/result distinction:** run `47194481820`, attempt 1, reports PR head `f939bac506d65fe91ad2a9adb60b190714409c36`. OHOS job `144575648671` actually checked out synthetic merge `8c22c74fb8aff6c7b71f911969c57f9f94455e04` (log `2026-12-03T20:38:08.7060090Z`). Both revisions have identical complete tree `cb8c9dd632eaf8f514071a1cfa2eb48f0a5b14a5`. The OHOS job succeeded; the whole run failed, including separate Android extension job `144575648296`. Neither the PR source nor the later receipt commit is a fully green acceptance receipt.
- **Packaged SDK:** the job log at `2026-12-03T20:39:41.4767676Z` prints `ohos-sdk-identity-api.json`, schema 1/status `success`, release `26.0.0.821`, API 26, archive SHA-256 `0cbdf7ac5c1be1e42694d448ffaee0c0be0ba9a948197e2bc5b61ca5bdc481f2`. `default/sdk-pkg.json` is 322 bytes, SHA-256 `285eded3340dc45d56395792eea52cbc60cfb62cfcb7abed923a0505fac05724`. At the PR source above, `tools/ci_app_package.py:503–518` verifies the archive before collecting declarations.

Declaration paths below are relative to `default/openharmony/ets/api`. Hashes identify raw packaged bytes; line numbers identify the report's declaration/comment excerpts.

| File | Bytes | SHA-256 | Recorded declarations/comments |
| --- | ---: | --- | --- |
| `@ohos.app.ability.Want.d.ts` | 9237 | `01fe0cb09dec5add50713939b915c4170dd04ada26cd3614718f0591a687f1bc` | L161: `parameters?: Record<string, Object>;`. Attached comments: system-assigned/manual-settings-ineffective note L112; `ohos.aafwk.param.callerBundleName` string L116; `ohos.aafwk.param.callerToken` string L122; `ohos.aafwk.param.callerUid` number L123–124. These trio types are comment-contract evidence, not per-key runtime declarations. |
| `@ohos.bundle.bundleManager.d.ts` | 77405 | `028179012ff719ab9468f0ea77ff5fbecc9d119fce0e62ac4227ac9198f70d83` | `GET_BUNDLE_INFO_DEFAULT=0` L60; `GET_BUNDLE_INFO_WITH_APPLICATION=1` L70; `getBundleInfoForSelf` Promise overload L1011 and callback overload L1027; `getBundleInfoForSelfSync` L1041. |
| `bundleManager/BundleInfo.d.ts` | 15724 | `5985add501834928e4db59d01d0b90d8c31af6877b7f7da9863f361736c4e673` | `name: string` L45; `versionCode: number` L65; `appInfo: ApplicationInfo` L106. |
| `bundleManager/ApplicationInfo.d.ts` | 17470 | `5bcaf115d406116662aedc334ff6e256144ee8aeab302f395b3898970a26d1b0` | `accessTokenId: number` L195; `uid: number` L204. |

**Remaining boundary:** this closes packaged declaration presence only. At the same PR source, `tools/ci_ohos_sdk_identity.py:361–418` captures the Want map/comment/trio, not any of the six metadata fields; report omission does not establish field absence. All six metadata representation/route bindings remain unselected; neither PID candidate N nor S is selected. Their I32/D32/T predicates remain proposals. No delivered cold/warm types, reserved-field overwrite/provenance, native-to-ArkTS conversion, runtime/base/SDK pairing, upstream source ancestry, cross-device authentication, executed self lookup or equality/range relation between `accessTokenId` and Want `callerToken` is established. Existing trio normalization and the native-integer/documented-string discrepancy remain unchanged. The job used Core `8e031313ffc8d531c5a6b4d131f721f35da04c86`, not a Core S3 acceptance revision. No projection, protocol, transport, budget or production change is adopted.
