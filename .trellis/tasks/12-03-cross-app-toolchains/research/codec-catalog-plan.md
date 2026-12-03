# Cross-app toolchain codec and catalog plan

**Status:** READY for root review. Research proposal only; no product source was changed, no workflow was run, and no delivery or device claim is made.

## 1. Frozen inputs and evidence boundary

- Current frozen contract: `azurekiln2333/qflistudio-next` commit `9e74ae678acf87573700161c38bc83e4aa09334f`, with `design.md` blob `e791debc8f9518009ba3b412461cce8ca1244cae` and `implement.md` blob `fcd808d3917857a0b98220f04ae64ec35d1a2fd2`. The amended source is `.trellis/tasks/12-02-cross-app-toolchains/{design.md,implement.md}` read from those exact Git objects in the Next contract worktree.
- Amendment 2 clarifies Android request parsing and Next-owned project snapshot leases. Amendment 1 remains authoritative for capability and OHOS rules; amendment 2 does not change those sections. Root's exact remaining questions are pinned in Core commit `dd5b62c60427d42f3314f73f8fc22ef5e17cec1c`, `research/contract-questions.md` blob `e58e47897f0150df663c7d6fc825219da079f1cd`.
- The frozen capability matrix remains blob `4d1e1e3dd2ca97f4f4197e0c2cd23ac024a36e9b`. This note covers amended design §§1–4, 6–7, 11–12 and implementation §§0–1, S3, A7–A31. Do not use amendment-1 blob citations as the current Android parser/snapshot specification.
- Core research checkout: `E:/MyNewProjects/Temp/qflistudio-core-toolchains-20261203`, branch `feat/cross-app-toolchains`. Existing Core files were inspected in that worktree; no source/API is presumed implemented from the Next design.
- Existing compatibility surface: `lib/interop/interop_targets.dart`, `interop_protocol.dart`, `interop_transport.dart`, `interop_runner.dart`, `interop_background_transport.dart`, `ohos_runtime_catalog.dart`; existing tests include `test/interop_protocol_test.dart`, `interop_arkts_contract_test.dart`, `interop_runner_test.dart`, `interop_entry_decision_test.dart`, and `interop_background_transport_test.dart`.
- Relevant repository guidance: `.trellis/spec/backend/index.md`, `core-consumers.md`, `interop-fixtures.md`, and `.trellis/spec/guides/cloud-only-verification.md`. Preserve package identity `qfli_studio_core`, package-config based fixture lookup, and hosted-only validation.

Contract citations below use line numbers in the frozen Next blobs. Current Core source citations use the inspected research checkout.

## 2. Frozen capability document: complete schema-1 surface

Frozen source: `design.md:134–260`; implementation summary: `implement.md:93–107`, `A20–A24`.

### 2.1 Document and canonical bytes

| Path | Frozen type and constraint |
|---|---|
| root | Closed object; unknown keys reject the entire document. |
| `schema` | Integer exactly `1`. |
| `protocol` | String exactly `qfli-toolchain/1`. |
| `revision` | Integer `1..2147483647`; increment when capability content changes. |
| `language` | Catalog primary-language string. |
| `languages` | Unique sorted strings, count `1..16`, includes `language`. |
| `platforms` | Object with exactly `android` and `ohos`; no other platform key. |
| `platforms.<platform>.actions` | Required array, `0..7` ActionDescriptors. |
| `platforms.<platform>.commands` | Required object, `0..128` public command mappings. |
| `platforms.<platform>.delivery` | `jsonl`, `final`, or `none`. Implemented Android profile uses `jsonl`; implemented OHOS foreground profile uses `final`. An unimplemented profile uses empty actions/commands and `none`. |
| `platforms.<platform>.presentation` | `caller` or `receiver`. |
| `platforms.<platform>.nestedPath` | Required boolean. It is not a statement that PATH integration passed; Android advertises it only after its separate gate. |

Canonicalization is UTF-8; recursively sort object keys by Unicode code point; remove insignificant whitespace; preserve array order; reject duplicate object keys, floats, NUL, invalid Unicode, wrong types, unknown keys/enums, duplicate actions/commands, invalid extension/engine/mode/delivery/presentation/command kind, and any platform set other than exactly the two specified. The canonical document limit is **16 KiB UTF-8**, after canonicalization. Reject the complete document rather than returning a valid-looking subset. `capabilitiesDigest` is lowercase SHA-256 of the canonical `capabilitiesJson` UTF-8 bytes (`design.md:147–192, 1234–1241`).

The frozen text specifies Unicode-code-point key ordering but does not fully specify string-escape spelling (for example, whether non-ASCII scalar values remain literal or are escaped). Since producers compare canonical bytes and digest those bytes across Dart/ArkTS, freeze an exact serializer vector/escape policy before separate implementations produce canonical output. Do not silently rely on two runtimes' default JSON encoders to have identical escaping.

### 2.2 ActionDescriptor

Each descriptor is a closed object with these required members (`design.md:178–192`):

| Member | Constraint |
|---|---|
| `action` | `compile`, `run`, `analyze`, `validate`, `format`, `query`, `preview`. Duplicate action names within one platform profile reject the full document. |
| `languages` | Nonempty subset of root `languages`. |
| `engine` | ASCII token, length `1..64`. The frozen text does not give its exact token regex. |
| `mode` | `artifact`, `source-interpreter`, `vm`, `native-shared-object`, `diagnostics`, `document`, `project-engine`, `document-preview`. |
| `inputs` | Unique array of `1..16` type tokens. |
| `outputs` | Unique array of `0..16` type tokens. |
| `analysisLevel` | Optional except required for `analyze`; then `syntax` or `semantic`. |
| `queryModes` | Optional and action-specific; SQL design gives `statement` and `script` (`design.md:708–725`). The global schema text does not define a complete cross-action enum. |
| `stdinPolicy` | Optional; if present: `request-only`, `request-preferred-project-input-file-fallback`, `project-input-file`, or `none`. No policy is inferred if absent. |
| `acceptedExtensions` | Optional unique canonical lowercase suffix list. |
| `commands` | Optional unique public command-name list; each advertised driver's parser must match the terminal delegate grammar. |

Type tokens match `[a-z][a-z0-9-]{0,47}`. Public Android command names match `[a-z][a-z0-9+._-]{0,47}`. Android command map values reference a `pie` native basename, not arbitrary paths; native basenames match `lib[A-Za-z0-9][A-Za-z0-9+._-]{0,119}\.so` (`design.md:389–400, 816–836`). The sample command mapping is `dart -> {file: libqfli_dart_command.so, kind: pie}` (`design.md:230–235`).

Frozen shared action meanings (`design.md:265–285`):

| Action | Meaning and constraint |
|---|---|
| `compile` | Produce reusable typed program output without executing user code; successful compile emits at least one typed program artifact. |
| `run` | Execute source or a compatible prior program artifact. Modes: `source-interpreter`, `vm`, `native-shared-object`. |
| `analyze` | Nonexecuting source diagnostics, with syntax/semantic scope; does not imply a program artifact. |
| `validate` | Return actual document/schema validity; no user-code evaluation. |
| `format` | Return a complete bounded transformed document as a `formatted-document` artifact; do not overwrite source. |
| `query` | Project-scoped SQL engine; statement/script mode must be declared. |
| `preview` | Present a document/site with explicitly owned resources and presentation. Not general JavaScript execution. |

Only the installed, trusted, negotiated profile for the current platform may authorize a menu or execution. Product identity, extension suffix, library presence, unknown data, or a declaration without the relevant gates cannot create support (`design.md:277–291`; `implement.md:10–13, A11, A17, A21–A24`).

## 3. Frozen JSONL/action contract and existing-protocol boundary

There are two different transports. Keep their codecs separate.

### 3.1 Android `qfli-toolchain/1` driver JSONL

Frozen source: amended `design.md:433–455, 662–762`; decisions: `implement.md:21–34`.

- Frame stream: strict UTF-8 JSON Lines, LF-terminated, stdout carries protocol frames only. Program stdout/stderr is carried in `text`; raw driver stderr is diagnostics only.
- Every frame has exactly the closed known fields for its event plus required `protocol`, `sessionId`, `seq`, and `event`; unknown JSON keys reject. `protocol` is `qfli-toolchain/1`; `sessionId` is 32 lowercase hex. `seq` starts at 1 and increments by exactly one.
- First frame is `accepted` and carries the complete matching `lease`. Event set is exactly `accepted`, `stdout`, `stderr`, `artifact`, `preview-ready`, `done`, `error`. An admitted JSONL request has exactly one terminal (`done` or `error`), followed by no frames.
- `stdout`/`stderr`: required actual-output `text`. `artifact`: required typed descriptor. `preview-ready`: required preview descriptor, at most one. `done`: `exitCode` integer `0..255`, `outputTruncated` boolean. `error`: known `code`, `text`, nonzero `exitCode` `1..255`, and `outputTruncated` boolean.
- Known error codes: `bad_request`, `unsupported_action`, `unsupported_language`, `manifest_invalid`, `signature_mismatch`, `package_changed`, `abi_unsupported`, `toolchain_unavailable`, `busy`, `payload_too_large`, `payload_integrity`, `insufficient_space`, `compile_failed`, `run_failed`, `output_limit`, `protocol_error`, `timeout`, `cancelled`, `internal` (`design.md:758–762`).
- `eventLineBytes` effective range is `1024..65536`, including trailing LF. Text is chunked to at most **4096 UTF-8 bytes before JSON escaping**; keep pending multibyte characters between source reads. `retainedOutputBytes` is `1024..131072` across stdout, stderr, and diagnostics. On overflow retain a Unicode-boundary prefix, set `outputTruncated=true`, and keep draining while discarding excess text. Separate whole-transport ceilings are **1 MiB serialized JSONL** and **8192 events**. A frame/transport overrun or malformed data cancels with protocol/output failure; never truncate an input document to make it fit.
- Serialize sequence assignment and writes through one writer. Preserve per-stream byte order; do not claim a global OS stdout/stderr order. Do not use an unbounded line read.
- Before trusted request/lease correlation, malformed envelope, wrong protocol, noncanonical session ID, or invalid lease produces **no JSONL**, one fixed UTF-8 raw-stderr diagnostic at most 4096 bytes including LF, and exit 2. After trusted correlation, semantic failures produce a structured `error`. EOF without terminal, exit/terminal mismatch, unexpected signal, lease mismatch, and trailing frames fail; do not fabricate success. Host may emit a local timeout/cancel terminal only after its supervisor confirms process-tree exit (`design.md:705–762`).
- Typed Android artifact descriptor: `id` ASCII token `1..64`; canonical relative regular-file `path`; type token; nonnegative `size`; lowercase SHA-256; ABI `arm64-v8a`, `x86_64`, or `none`; `runMode` in `none`, `vm`, `source-interpreter`, `native-shared-object`. Limits: **64 files**, **32 MiB decoded aggregate**. A compile artifact must be a program type; diagnostics/query-result/formatted-document cannot satisfy compile (`design.md:764–780`).

Android request envelope (§6.1) is one UTF-8 JSON object no larger than **64 KiB**, mode 0600, containing `protocol`, 32-hex CSPRNG `sessionId`, advertised `action`, descriptor-supported `language`, canonical `projectRoot` (≤4096 UTF-8 bytes), canonical relative `entry` (≤240 UTF-8 bytes with the §6.1 path restrictions), host-owned `outputDir`, exact leased `assetsRoot`, bounded `timeoutMs`, boolean `stdinPresent`, finite `argv`, complete `lease`, and optional closed action-specific `options`. `stdinPresent=true` may forward zero bytes; false requires zero bytes. The host closes the pipe in both cases; no interactive TTY/REPL is defined (`design.md:540–569`).

Amendment 2 makes request syntax parsing independent of the capability-document canonicalizer (`design.md:674–703`). The Android request parser rejects duplicate decoded object keys, unknown top-level keys and unknown lease keys before correlation. After structural envelope and lease validation, semantic integer fields require integer lexical tokens and declared ranges; valid JSON fractions/exponents in those fields produce correlated `bad_request`, not pre-accept syntax failure. Keep capability JSON's separate no-floats/full-document rejection contract unchanged. The proposed Dart capability codec and Android driver request parser are separate APIs; do not reuse capability canonicalization as request syntax validation.

The request's Android installed lease is `{packageName,longVersionCode,abi,manifestSha256}`. Amendment 2 requires `longVersionCode` remain a string matching `^[1-9][0-9]{0,18}$` and numeric value ≤`9223372036854775807`; reject zero, leading zero, sign, whitespace, decimal/exponent and overflow (`design.md:674–703`).

Next owns the separate private Android project snapshot lease (`design.md:574–620`); it is outside Core's capability/catalog and shared receiver source boundary. The project snapshot must not be confused with the installed package/SDK asset lease or OHOS ZIP input.
The Android host-ceiling table (`design.md:433–455`) is distinct from OHOS limits:

| Limit | Frozen valid range / ceiling |
|---|---|
| `assetBytes` | `0..2147483648` decoded selected-ABI/common bytes (2 GiB) |
| `assetFiles` | `0..100000` |
| `stdinBytes` | `0..1048576` finite raw bytes |
| `argvCount` | `0..64` strings |
| `argvBytes` | `0..16384` aggregate; each string ≤4096 UTF-8 bytes and no NUL |
| `timeoutMs` | `1000..120000` |
| `eventLineBytes` | `1024..65536` serialized JSONL bytes including LF |
| `retainedOutputBytes` | `1024..131072` across both output streams and diagnostics |
| `artifactBytes` | `0..33554432` decoded aggregate |
| `artifactFiles` | `0..64` |

Effective package-specific limits may reduce, never exceed, these ceilings. The host uses the minimum of package and host values; it checks integers before arithmetic/allocation/extraction. These limits are not interchangeable with OHOS 256 KiB input, 4 KiB stdin or foreground 4 KiB terminal text (`design.md:430–452`).

### 3.2 OHOS foreground `qfli-interop/1`

This is **not** JSONL delivery. Preserve the current protocol, channel names, legacy fields/types and separate experimental Java background path (`design.md:1059–1112, 1184–1213`). Foreground delivery is one terminal `done`/`error` callback, `seq=1`, with `text` bounded to **4 KiB UTF-8** and Unicode-safe truncation. It does not promise accepted/progress/stdout streaming. An output artifact is a separate grant, never oversized text.

Legacy discovery remains the payload-free `action=analyze` handshake with legacy fields only, empty `entry`/`stdin`, canonical `files="[]"`, matching digest, and no revision-1 request fields (`design.md:1078–1083, 1243–1261`). Frozen §11 allows a new receiver to return revision 1 and `capabilitiesJson` additively here. This exchange is discovery only: it does not establish authenticated capability readiness, populate executable actions, or authorize a revision-1 operation. The explicit `purpose=capabilities` request is the separate readiness exchange; its response carries the canonical document, digest, installed receiver version, and authenticated receiver identity (`design.md:1084–1097, 1258–1261, 1283–1291`). This interpretation keeps discovery and readiness distinct without changing frozen field types. Legacy Java's reply remains probe-only.

The revision-1 request-purpose enum is exactly `capabilities`, `execute`, or `cancel`. `capabilities` is the readiness request; `cancel` is a purpose, not an action. The `action` enum remains separate (`design.md:1067–1076, 1223–1281`):

- All purposes carry legacy fields `protocol`, `sessionId`, `sessionToken`, `language`, `entry`, `action`, `stdin`, `timeoutMs`, `callerBundle`, `bridgeAction`, `files`, `filesDigest`.
- Revision-1 scalar types include `generation` as a finite safe native Want integer `1..9007199254740991`; `stdinPresent` remains a native boolean, not a string. `expectedReceiverBundle` is a string. A legacy probe omits revision-1 fields.
- `capabilities`: `extensionRevision="1"`, `purpose=capabilities`, `action=analyze`, empty legacy payload, `stdinPresent=false`, `expectedReceiverBundle`; no `payloadUri`, `argvJson`, or `optionsJson`. Response includes full canonical capability document, its digest, receiver version, and authenticated identity.
- `execute`: `extensionRevision="1"`, `purpose=execute`, advertised `action` and `language`, valid entry where required, timeout, expected bundle, native `stdinPresent`, canonical `argvJson`/`optionsJson`, files/digest, and granted `payloadUri` if file inputs are required. False requires `stdin=""`; true permits explicit empty input or finite UTF-8 input within 4 KiB and no NUL. Follow the descriptor's stdin policy; never infer one.
- `cancel`: `extensionRevision="1"`, `purpose=cancel`, all legacy fields, empty entry/stdin, `files="[]"` and its SHA-256, `stdinPresent=false`, generation and expected bundle; no payload URI/argv/options. Authenticate and match active binding before cancellation.
- For no-payload purposes, `filesDigest` is lowercase SHA-256 over UTF-8 bytes of `[]`, not an empty string. No-payload purposes omit `payloadUri`, `argvJson`, and `optionsJson`. Cancel timeout is acknowledgement grace, not an extension of the run deadline (`design.md:1245–1281`).
- Revision-1 response scalar types: exact session fields; `receiverVersion` canonical decimal string `^(0|[1-9][0-9]*)$`; `receiverBundle` string; `receiverUid` and `receiverToken` normalized native integers; `capabilitiesDigest` 64 lowercase hex SHA-256 of canonical JSON bytes. OS identity's bundle must be the expected per-session receiver, not merely any allowlisted bundle (`design.md:1165–1182, 1234–1241`).
- Every response has `protocol`, exact `sessionId`, `seq`, `event`, `text`; revision 1 also requires exact `sessionToken`, `generation`, `receiverVersion`, `receiverBundle`, `receiverUid`, `receiverToken`. Capability reply is `done`, `seq=1`, `exitCode=0`, and contains document+digest. Execute uses legacy-compatible event names and exactly one terminal (`design.md:1283–1307`).
- Terminal `resultJson` canonical shape has exactly `{status,exitCode,confirmedStop,reason,outputTruncated}`. `status`: `completed`, `failed`, `timed_out`, `cancelled`, `transport_failed`; `exitCode`: integer `0..255` and equal to legacy exitCode; `confirmedStop`: boolean true only after runtime/input/execution cleanup; `reason`: `completed`, `program_exit`, `timeout`, `cancelled`, `close`, `receiver_error`, `stop_unconfirmed`, `transport_lost`, `busy`; `outputTruncated`: boolean (`design.md:1292–1307`). Preview ready is internal and is not a final callback.

OHOS input ceilings remain **256 KiB decoded files**, **64 files**, existing `InteropPath` maximum **240 characters**, **4 KiB UTF-8 stdin**, timeout **1000..120000 ms**. Optional argv is at most 64 strings, 16 KiB aggregate, 4096 UTF-8 bytes each, no NUL (`design.md:1310–1328`).

### 3.3 Session identity, lifecycle and leases

- Revision-1 `sessionId`: exactly 16 CSPRNG bytes encoded as **32 lowercase hex** (`^[0-9a-f]{32}$`). Legacy session IDs retain the current grammar. Revision-1 `sessionToken`: exactly 32 CSPRNG bytes encoded as **64 lowercase hex**. Session token is unrelated to OS `callerToken` (`design.md:1128–1182`).
- OS caller `callerBundleName` must equal `com.azurekiln.qflistudio`. OS `callerUid` is normalized to nonnegative signed 32-bit; OS `callerToken` to positive signed 32-bit. Number and strict unsigned decimal-string forms normalize identically; negative, empty, malformed and overflow fail. Authenticate in both cold and warm Ability paths before pending request replacement, state mutation, URI access, stop/cancel or callback (`design.md:1113–1163`; `implement.md:A30`).
- Bind active work to `(expectedReceiverBundle, receiverBundle, receiverUid, receiverToken, sessionId, sessionToken, receiverVersion, generation)`. One authenticated pending item per receiver readiness queue; queue wait consumes the original deadline; a full queue or active runtime returns correlated busy; recheck generation/deadline before copying payload or dispatching. A stale generation cannot complete a new session (`design.md:1145–1182`).
- Caller-owned correlation/deadline/mailbox state and receiver-owned execution state are separate. The caller registers its session and deadline before dispatch, buffers at most one authenticated early terminal, and may report `cancelRequested` if its deadline expires without a terminal. That local state cannot mutate the receiver's generation/busy registry or confirm a stop. A cancel Want changes receiver execution state only after the receiver authenticates the caller and matches the exact active binding; the receiver registry remains authoritative (`design.md:1145–1163, 1193–1210`; `implement.md:D2`).
- Timeout range: **1000..120000 ms**. Android deadline begins before asset preparation and includes preparation, waiting, action and cleanup. OHOS begins before URI copy and includes requested timeout plus **3-second callback grace**; readiness and listener wait count. Expiry requests cancel; the caller reports timeout; package lease remains until real cleanup. No terminal means no stop confirmation (`design.md:433–455, 622–625, 1193–1210`).
- Android immutable installed lease fields: `{packageName,longVersionCode,abi,manifestSha256}`. `longVersionCode` is a canonical positive decimal string bounded to signed int64 (`^[1-9][0-9]{0,18}$`, numeric maximum `9223372036854775807`); ABI is supported and digest is 64 lowercase hex. Cache key is `packageName + longVersionCode + ABI + manifestSha256`. Validate installed package/version/current signer/native directory/manifest before acquisition and again after preparation and just before launch. Never retarget a running lease after package update. Release only after process tree and streams are cleaned (`design.md:477–498, 674–685`).
- OHOS output artifact URI grant: `{schema:1,uri,size,sha256,files}`; max **32 MiB** decoded, **64 regular files**, canonical paths and per-file/aggregate hash checks. Fixed expiry is **900000 ms** from creation, monotonic, no renew/release request. Preserve the original deadline across restart in the same monotonic epoch; never reset it. If it cannot be recovered, expire. Cleanup only grant-owned data, idempotently. Artifact retention cannot extend runtime, preview or session, and cannot delay stop confirmation (`design.md:1330–1348`).

## 4. Eleven-product registry: exact IDs, sourced labels and unresolved catalog fields

Frozen identity source: `design.md:45–68`, table has 11 repository/primary-language rows with Android extension ID and OHOS bundle ID. Do not derive extension IDs from existing Android application IDs. Existing Core labels are observations only (`lib/services/studio_profile.dart:18–86`, `lib/interop/ohos_runtime_catalog.dart:66–139`); they are not part of the initial catalog input until provenance is reviewed.

| Repo / primary language | Android toolchain ID (frozen) | OHOS bundle (frozen) | Existing Core product label (observation only) |
|---|---|---|---|
| cpp / cpp | `com.azurekiln.qfli.cpp.toolchain` | `com.azurekiln.qfli.cpp` | `QFLIForge` |
| dart / dart | `com.azurekiln.qfli.dart.toolchain` | `com.azurekiln.qfli.dart` | `QFLIDartWing` |
| go / go | `com.azurekiln.qfli.go.toolchain` | `com.azurekiln.qfli.go` | `QFLIGoShift` |
| java / java | `com.azurekiln.qfli.java.toolchain` | `com.azurekiln.qfli.java` | `QFLIJVMX` |
| json / json | `com.azurekiln.qfli.json.toolchain` | `com.azurekiln.qfli.json` | `QFLIJson` |
| lua / lua (`script` product key) | `com.azurekiln.qfli.script.toolchain` | `com.azurekiln.qfli.script` | `QFLIScript` |
| note / markdown | `com.azurekiln.qfli.note.toolchain` | `com.azurekiln.qfli.note` | `QFLINote` |
| python / python | `com.azurekiln.qfli.pyflow.toolchain` | `com.azurekiln.qfli.pyflow` | `QFLIPyFlow` |
| rust / rust | `com.azurekiln.qfli.rust.toolchain` | `com.azurekiln.qfli.rust` | `QFLIRustCore` |
| sql / sql | `com.azurekiln.qfli.sql.toolchain` | `com.azurekiln.qfli.sql` | `QFLISQLab` |
| web / web | `com.azurekiln.qfli.web.toolchain` | `com.azurekiln.qfli.web` | `QFLIWebForge` |

The identity values above are frozen. The last column records current Core labels; it is not a field in the initial generated catalog. Frozen §2 does not supply target ability names, display-language labels, accepted file suffixes, or a complete alias map, despite `implement.md:S3.4` saying labels/extensions come from design §2. Current sources are partial: `InteropTargets` has exactly Java, C/C++, Python and their `InteropAbility` name (`lib/interop/interop_targets.dart:12–71`); `StudioProductCatalog.languageProducts` maps Lua/JavaScript/TypeScript/Shell to Script, C/C++ to Forge, Markdown to Note, etc. (`studio_profile.dart:67–83`); `ohosRuntimeApps` has eight language apps plus Studio, omitting Script/Lua, JSON and Note and assigning JavaScript/TypeScript also to Web (`ohos_runtime_catalog.dart:66–139`). These values are not frozen interop aliases or action suffixes.

The current sources disagree on JavaScript/TypeScript product association: `StudioProductCatalog.languageProducts` maps them to Script, while `ohosRuntimeApps` lists them under Web (`studio_profile.dart:67–83`; `ohos_runtime_catalog.dart:116–121`). Treat this as an unresolved observation. Do not add it to the identity catalog or infer support from either list.

### 4.1 Proposed canonical record and generation

Start with the identity-only eleven-product registry proposed in the pinned root research: `id` (frozen repository slug), `primaryLanguage` (frozen §2 value), `androidExtensionId`, and `ohosBundleName`. Preserve the frozen table order. Generate these identity fields for Dart and ArkTS/Next query consumers from one Core input. Validate uniqueness of product IDs, extension IDs, and receiver bundles. Keep legacy `InteropTargets` routing unchanged.

Do not include `productName`, display labels, ability names, aliases, or accepted suffixes in this initial input unless root pins their provenance and approves them as catalog fields. Unknown ability values remain absent and cannot route execution. Do not encode support/verified booleans. Keep identity, caller allowlist, installed state, negotiated capabilities, and action support separate.

Do not add the Studio caller as a twelfth language receiver. Keep `InteropStudio.bundleName` and fixed callback constants as caller identity (`interop_targets.dart:34–44`); the §2 catalog is the eleven language products.

## 5. Concrete additive Dart source/API proposal

Keep existing public files and legacy semantics; add a parallel typed API and then migrate consumers deliberately. These are proposed names/signatures, not already-exported APIs.

```dart
// lib/interop/interop_capabilities.dart
class ToolchainCapabilities {
  static ToolchainCapabilities decode(List<int> utf8Bytes);
  Uint8List get canonicalUtf8;
  String get sha256;
  int get schema;
  String get protocol;
  int get revision;
  String get language;
  List<String> get languages;
  ToolchainPlatformProfile profile(String platform); // exact android|ohos
}

class ToolchainPlatformProfile {
  List<ToolchainActionDescriptor> get actions;
  Map<String, ToolchainCommand> get commands;
  String get delivery;
  String get presentation;
  bool get nestedPath;
  ToolchainActionDescriptor? action(String name);
}

class ToolchainActionDescriptor {
  String get action;
  List<String> get languages;
  String get engine;
  String get mode;
  List<String> get inputs;
  List<String> get outputs;
  String? get analysisLevel;
  List<String>? get queryModes;
  String? get stdinPolicy;
  List<String>? get acceptedExtensions;
  List<String>? get commands;
}
```

`decode` should strict-decode UTF-8, parse duplicate keys without a lossy `jsonDecode` map overwrite, validate the entire closed schema, canonicalize once, enforce canonical byte size, and compute digest from those exact bytes. Keep immutable collections; expose a platform projection but do not merge profiles. A decoder must reject JSON number tokens containing decimal/exponent notation even when numerically integral. Do not normalize Unicode text unless the frozen schema is amended to say so. Validate type tokens, list uniqueness/counts, cross-field relations and enum sets before constructing public values.

```dart
// lib/interop/toolchain_catalog.dart (generated identity data + stable facade)
class ToolchainProduct {
  String get id; // frozen repository slug
  String get primaryLanguage;
  String get androidExtensionId;
  String get ohosBundleName;
}

abstract final class ToolchainProducts {
  static List<ToolchainProduct> get all; // eleven identity records, immutable
  static ToolchainProduct? byId(String id);
  static ToolchainProduct? byAndroidExtensionId(String id);
  static ToolchainProduct? byReceiverBundle(String bundle);
}
```

The initial identity API deliberately has no display label, Ability name, alias, accepted-extension, or runnable-support field. Add such fields only after immutable owner-source provenance and contract review. An identity row does not imply installation or action availability.

### Proposed separate protocol types

```dart
// lib/interop/interop_jsonl.dart (Android event stream only)
class ToolchainLease { /* closed packageName/version/abi/manifestSha256 value */ }
class ToolchainJsonlDecoder {
  ToolchainJsonlDecoder({required String sessionId, required ToolchainLease lease,
    required ToolchainProtocolLimits limits});
  List<ToolchainEvent> add(List<int> bytes);
  void finish({required int processExitCode, required bool supervisorConfirmedStop});
}
```

This is a proposed bounded decoder for Android driver JSONL events, not the Android request-file parser. Amendment 2 defines the request parser's independent syntax and correlation behavior in `design.md:674–703`. Do not reuse capability-document canonicalization for request-file syntax. The event decoder should bound before frame allocation, strictly decode UTF-8, validate event fields/lease/sequence, and reject overlong frames, transport limits, duplicate/missing terminal, trailing data, and exit mismatch. Keep its event types separate from existing `InteropEventKind`.

```dart
// lib/interop/interop_toolchain.dart (public additive barrel)
export 'interop_capabilities.dart';
export 'interop_jsonl.dart';
export 'toolchain_catalog.dart';
export 'toolchain_protocol.dart';
```

`lib/interop/interop_toolchain.dart` can re-export existing stable classes if desired, but do not rename or remove old imports. Preserve `interop_protocol.dart` as the `qfli-interop/1` client/legacy codec. Do not add Android JSONL events (`accepted`, `artifact`, `preview-ready`) to `InteropEventKind` and broaden the OHOS event parser.

### 5.1 Compatibility/migration contract

- Preserve `InteropTargets.java`, `.cpp`, `.python`, `InteropStudio` constants, `InteropTarget` constructor/fields, and current `InteropTargets.forLanguage`, `forEntryFile`, `installHint` signatures and historical outcomes initially (`interop_targets.dart:12–110`). In particular, `forEntryFile('main.go')` remains `null` until explicit negotiated product/action selection is integrated; the existing test documents this (`test/interop_entry_decision_test.dart:63–65`).
- Do not redefine `InteropTargets.all` as “everything that can run.” Either keep its existing legacy scope during migration or document a deliberate source-compatible expansion while adding a separate `ToolchainProducts.all` identity list. Prefer separate APIs so adding ten identities cannot make `InteropRunner.supports` falsely advertise ten runnable integrations.
- Keep `InteropRequest`, `InteropEvent`, `InteropEventSequencer`, existing legacy wire strings and fields unchanged for qfli-interop/1 (`interop_protocol.dart:17–23, 68–89, 246–523, 676–708`). Keep `InteropTransport.probe/start` and `InteropLaunch` behavior as compatibility boundary (`interop_transport.dart:31–128`).
- Do not reinterpret legacy `analyze` as source analysis or populate an execution menu from the legacy probe. Negotiate full revision-1 capabilities and a trusted receiver identity/version first. Keep Java legacy foreground and experimental background transport separate (`design.md:1059–1109`; `interop_background_transport.dart`).
- Availability must be a new result derived from `(product identity, current platform, installed receiver/version, authenticated negotiated capability digest, descriptor)`. Unknown/malformed/absent data means unavailable. No language-name fallback, online fallback, package-name heuristic, or “catalog row means runnable.”
- Keep `InteropTargets` and existing `InteropRunner` tests active. Add new tests for the additive API, then migrate the transport only after the caller/receiver contracts are reviewed. Do not break current import paths or package identity.

## 6. Malformed vectors and hosted tests

All execution belongs in the repository's GitHub Actions. The following is a test plan, not test evidence.

### Capability codec and catalog

1. Canonical positive vectors: frozen Dart example; nested object keys in mixed BMP/supplementary order; stable UTF-8 bytes and SHA across producer/consumer; arrays keep original order; repeated encoding is byte-identical. Use the exact candidate escaped-string vector in the pinned `research/contract-questions.md`; do not freeze expected bytes or digest until the contract owner adopts it.
2. Duplicate root, profile and nested descriptor keys. Duplicate `languages`, action names, action languages, input/output tokens, extension suffixes, commands, and public command-map keys.
3. Reject decimals/exponents (`revision:1.0`, `1e0`), out-of-range/negative integers, strings in integer positions, integer in boolean positions, unknown roots/profile/action keys, extra/missing platform keys, unknown action/mode/delivery/presentation/analysisLevel/stdinPolicy values, and invalid delivery/profile combinations.
4. Reject malformed UTF-8, unpaired escaped surrogates, NUL in every string-bearing position, invalid control data, wrong casing where lowercase/canonical is required, empty/non-ASCII engine tokens, invalid type tokens, noncanonical suffixes and malformed command/native-file names.
5. Boundary vectors: revision `1`/`2147483647`; languages 1/16/17; actions 0/7/8; commands 0/128/129; descriptor input 1/16/0/17; output 0/16/17; token length 48/49; engine 1/64/65; canonical bytes exactly 16 KiB and one byte over. Verify limits are measured after canonical UTF-8 serialization.
6. Projection returns only `platforms.android` or only `platforms.ohos`; an action exclusive to the other profile never leaks into selection. Unknown document is wholly unavailable.
7. Catalog generator: assert all eleven frozen extension IDs and receiver bundles byte-for-byte; deterministic double generation; generated Dart/ArkTS/query identity sets agree; duplicate IDs fail. Leave ability, label, alias, and suffix metadata absent until source revisions are pinned. Existing `InteropTargets` routing remains unchanged.
8. Existing `InteropTargets` constants, language routing, entry-file outcomes, install hints, probe decisions and consumer fixture resolution remain covered unchanged.

### Amendment-2 Android request/result/grant vectors

1. Request parser vectors follow amendment 2: duplicate decoded keys, unknown top-level key, or unknown lease key reject before correlation; malformed JSON syntax rejects before `accepted`; a valid JSON fractional/exponent token in an integer semantic field (such as `timeoutMs:1000.0` or `1e3`) is a correlated `bad_request` after `accepted`, never silently rounded/stringified. Capability JSON remains its independent strict no-floats parser. Test exact lease version bounds and lexical failures: `1` and `9223372036854775807` accepted as strings; zero, leading zero, sign, whitespace, decimal/exponent spelling, and `9223372036854775808` rejected. Reference the frozen request-parser rules at `design.md:674–703`; do not duplicate its grammar in the capability codec tests.
2. Frame stream vectors: first event not `accepted`; wrong protocol; missing/extra fields per event; malformed UTF-8; split multibyte rune across input buffers; invalid JSON; blank line; missing LF; unescaped newline; frame at max-1/max/max+1 including LF; 4096-byte chunk boundary with multibyte character; overlong single program line; transport 1 MiB/1 MiB+1; 8192/8193 events.
3. Sequence vectors: seq starts at 1; duplicate, gap, reorder, overflow, session mismatch, duplicate terminal, post-terminal event, EOF without terminal, terminal/exit mismatch, trailing frame; accepted lease exactly equals request/selected snapshot.
4. Event vectors: each known event succeeds with exact required members; unknown event/error code/key fails; done exit `0`/`255` and error `1`/`255` boundaries; truncation boolean; program output appears only in event text; raw diagnostic bounded to 4096; terminal emitted only after child output drain and artifacts.
5. Lease vectors: exact package/version/ABI/manifest hash; wrong package, noncanonical version decimal, unsupported ABI, uppercase/short digest, changed installed version/signer/native directory/manifest; do not retarget an active session. Retain lease until confirmed tree/stream cleanup.
6. Session/action vectors: CSPRNG bytes encode expected lowercase 32/64-character identifiers; uppercase/short/long/malformed rejected; generation `1`, max safe integer, `0`, negative, fraction, NaN/infinity, and `2^53` rejected as applicable. Test compile never executes source, unknown action never falls back, stdin false/nonempty rejects, true/empty accepted, no default stdinPolicy, and timeout endpoints.
7. Unicode output retention across stdout/stderr/diagnostic reaches 128 KiB boundary; retain complete code points, set truncation, continue drain. Artifact descriptor path/count/size/digest/type/ABI/runMode rejects each violation; compile cannot succeed with diagnostics-only output.

### Amendment-1 OHOS request/result/grant vectors

1. Native Want bool accepts actual `true/false` only; reject missing, strings, numeric, and contradictory `stdinPresent=false` with nonempty stdin. Execute `true` with empty input stays distinguishable from false. Legacy probe omits v1 fields; capabilities/cancel require false.
2. `sessionId`/`sessionToken`, `generation`, receiver version, bundle, UID/token, capability digest exact types and boundaries; number/string UID normalization; zero/negative/overflow/malformed; caller-token never equals protocol-token by assignment. Wrong caller/receiver/callback identity must not mutate pending state or be acknowledged to a caller-selected destination.
3. Purpose fixtures: legacy probe, capabilities, execute, cancel; exact required/forbidden fields; no payload URI/argv/options on no-payload calls; `files="[]"` digest; cancel only exact active generation/session; old/late callbacks cannot finish a current request.
4. Correlation/queue races: authenticated request queues once; second queue/active request receives busy without replacing it; readiness delay consumes deadline; cancel/expiry during wait prevents dispatch; recheck generation/deadline after each await; cleanup precedes `confirmedStop=true`; process loss yields no invented success.
5. Terminal `resultJson` strict fields/status/reason/type and exitCode agreement; exactly one terminal seq=1; text at 4096 UTF-8 byte boundary with Unicode-safe truncation; ready/pause/switch-away are not terminal.
6. ZIP and grant: reject non-granted URI, wrong session URI, unsafe path/link/duplicate/prefix conflict, too many files/bytes/digest mismatch; copy into a fresh session root before dispatch; exact 900000 ms TTL at just-before/at/after; no renewal; restart with same epoch does not extend; unknown epoch expires; cleanup idempotent and confined to grant-owned data; artifact retention does not hold runtime lease.
7. Negotiation stages: (a) legacy probe uses only legacy fields and never authorizes execution, even if the new receiver returns its revision/document additively; (b) explicit capabilities request requires revision-1 scalar types and authenticated receiver binding, and only a valid response marks readiness; (c) legacy Java remains probe-only; (d) changed receiver version invalidates cached readiness and requires a new exchange. Do not collapse discovery and readiness into one cached boolean.

## 7. Handoff boundary

The listed capability-schema and OHOS facts remain amendment 1; Android request-parser and project-snapshot facts follow amendment 2. The Dart APIs, file layout, identity-only catalog input/generator, and test plan are research proposals. The three remaining codec/catalog questions are tracked in the root note cited in §1; this file makes no alternate decisions. Core pure-port code and hosted lifecycle tests need not wait for Android device or real Ability evidence; platform execution and packaging acceptance remain separate gates. Source implementation starts only after review and reconciliation of Core `design.md` and `implement.md`. No product source implementation or validation was done here; this note asserts no API pass or Android/OHOS action acceptance.