# OHOS Want transport proposal

Status: **READY for Core/Next review; proposed, not adopted**. The current Next authority is revision 1, amendment 4, `bd9a9e5fd29ed2fbdaef3309efb719ea43fcbfcd`. Amendment 4 changes decoded opaque-token rules only; it does not adopt this transport proposal. The amendment-3 design pin below remains the source for the unchanged transport contract. This research owns this file only. Root owns Git and any contract handoff.
p6 owns native OS metadata projection; this proposal does not change that work.

## Conclusion

The frozen request cannot carry its full permitted input inline in an OHOS Want.
The pinned official docs disagree across languages: the English Want reference says 100 KB for both Want (line 20) and WantParams (line 44), while the Chinese Want reference says API version 23+ supports 200 KB and API version 22 and earlier supports 100 KB (lines 22–23); its line 47 says WantParams follows the Want limit. Even using the larger Chinese API 23+ limit, one 262144-byte file needs `4 * ceil(262144 / 3) = 349528` base64 characters/bytes, before paths, JSON, other parameters or IPC overhead. That exceeds both documented maxima. The sources do not define KB as 100000 or 102400 bytes, but the example exceeds either interpretation.

Recommend an explicitly negotiated, **request-only OHOS extension revision 2** that places
large request metadata and content in one read-granted ZIP. Keep the exact
legacy `files` serialization and its `filesDigest` check inside that ZIP, plus
independent ZIP inventory/byte checks. Preserve the **256 KiB decoded project /
64 project-file** allowance and every legacy decoder. Send the new execute shape
only after the explicit opt-in below. Keep the existing reply shape; oversized
replies produce a bounded error, never successful delivery with missing metadata.
Amendment 4 remains the current authority and changes decoded opaque-token rules only; it does not adopt the proposed revision-2 Want transport or change the reviewed amendment-3 request contract cited above. Any transport wire change still needs a separate explicit Next amendment and freeze receipt.

## Source evidence

| Source | Exact evidence |
| --- | --- |
| Official English docs | `openharmony/docs` commit `f41b9345badd47c7ab0c263344cd7f4b5a549afb`, `en/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md`, blob `159d6e4eeb4b8b7a6e071ba922a7dea92053a2bf`, 17572 bytes. Line 20: “The maximum data supported in the **Want** field is 100 KB.” Line 44 separately says WantParams supports a maximum of 100 KB and recommends WriteRawDataBuffer or URI mode above that limit. Lines 42–45 define actual `uri`, MIME `type`, parameters and URI read-grant flags. Retrieved through read-only GitHub contents API at the immutable ref and decoded in memory; no source download file. |
| Official Chinese docs | Same `openharmony/docs` commit, `zh-cn/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md`, blob `07d87699be3fe11a1ad916dfcbd71f9eb469c339`, 16952 bytes. Lines 22–23: “API version 23开始” supports 200 KB; API version 22 and earlier supports 100 KB. Line 47 says WantParams maximum data follows the Want limit and recommends WriteRawDataBuffer or URI mode above it. Read-only GitHub contents API at the same immutable ref; decoded in memory, no source download file. |
| Frozen Next design | Amendment-3 base at `2ceb001003b4185b01544242116bb7fb0d07e1e4`, design blob `8117175f49c174d190b340e29d4851a4bc8dba34`, defines the original OHOS revision-1 request/response tables and probe sequence. Current authority is amendment 4, `bd9a9e5fd29ed2fbdaef3309efb719ea43fcbfcd`, design blob `9ea3fe76c25afe3e007d338c06b15d4dd84892fc`; it leaves fields, schema and protocol intact. Revision 2 therefore needs a new amendment and freeze receipt. The base design's input limits and exact files/digest checks remain unchanged. |
| Frozen Next implementation plan | Same commit, `.trellis/tasks/12-02-cross-app-toolchains/implement.md`, blob `c5eb251fbd2a0a9fbdd7443fd0b24914a45c1d77`: lines 125–145 fix revision-1 fields/scalars; 197–207 require unchanged 256 KiB/64 and both serialization and ZIP checks. A10/A14/A35 at 541/545/566 preserve grant validation, legacy compatibility and source provenance. Read with `git show`, not the peer's dirty working-tree documents. |
| Core legacy request | `lib/interop/interop_protocol.dart:68–77` defines 256 KiB, 64 files and 240-character paths. `:115–124` base64-encodes content. `:319–344` serializes `[{path,content}]` to `files` and hashes its exact UTF-8 bytes. `:434–474` validates count, paths, decoded aggregate, entry membership and digest. These are product-input limits, not IPC parcel limits. |
| Core legacy caller/ZIP | `lib/interop/interop_transport.dart:215–224` validates/creates all inline launch parameters, then adds caller-local `zipPath`. `lib/interop/interop_zip.dart:40–45` builds a ZIP from the same regular-file bytes. The current writer clears the shared output directory at `:29–37`; the new path must use session/generation-owned storage rather than reuse this cleanup policy. |
| Core shared receiver | `interop/ohos/receiver/v1/request_codec.ets:12–13,97–117,188–239`: 262144/64, exact digest before strict files parsing, canonical base64, closed keys, explicit revision `1`, required inline files, entry membership and URI. `receiver_host.ets:82–96,164–199` authenticates before decode/admission and independently compares granted ZIP count, path, length and SHA-256 against decoded files before materialization. |
| Frozen Next legacy bridge implementation | Same pinned Next commit, `ohos/entry/src/main/ets/interop/StudioInterop.ets:171–240,313–352`: locally validates inline `files` from the Dart channel, then creates Want parameters containing scalars and a `payloadUri` parameter, plus actual `Want.uri/type/flags`; it does **not** forward `files` or `filesDigest`. `:443–458` uses a separate payload-free probe. This is existing legacy caller behavior, not implementation of the frozen revision-1 field table or the new Core receiver. |
| Response exposure | Core `event_writer.ets:35–59,74–81` writes revision 1, full capability JSON, and for an artifact repeats the descriptors in both `artifactGrantJson.files` and `artifactDescriptorsJson`. The frozen design requires these at 1098–1101/1310–1332/1355–1373 but supplies no complete Want-size check. URI delivery of artifact bytes alone does not bound this duplicated metadata. |

Official immutable links:
- English: <https://github.com/openharmony/docs/blob/f41b9345badd47c7ab0c263344cd7f4b5a549afb/en/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md#L18-L45>.
- Chinese: <https://github.com/openharmony/docs/blob/f41b9345badd47c7ab0c263344cd7f4b5a549afb/zh-cn/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md#L18-L47>.
At the final read-only inspection, Core HEAD was
`91eae62cafbc6ef6ff26984f967bfd4abacf9dba`.
The unchanged request codec blob was `e5f484422f915eed83e0edfa4d09ad7f1f6bbdc9`;
the unchanged legacy protocol blob was `56001d18e5ba40aba3922d8e6e4bf17ed8fdb68f`.
Other Core file/line references describe the inspected research worktree; peers
are editing other receiver files concurrently. These are source observations,
not an implementation acceptance receipt or a device result.

## Proposed revision and negotiation

Keep `protocol="qfli-interop/1"`, the existing channels, action/purpose
vocabularies, identity/session grammar and legacy field types. Add OHOS
`extensionRevision="2"` as a separate request-only profile; do not redefine
revision 1.

### Explicit opt-in; no probe advertisement

The existing payload-free legacy `action=analyze` probe stays unchanged. Do not
add `supportedExtensionRevisionsJson` or any revision-2 advertisement field to
that response or to any revision-1 response. Follow the pinned Next revision-1
probe/capabilities behavior exactly; do not turn the legacy Java probe into a
capability result.

A caller may try revision 2 only after it received and validated the existing
revision-1 `purpose=capabilities` response from the same receiver: canonical
capabilities JSON and digest, receiver version, bundle, UID and token must be
bound to that candidate through the existing OS-authentication checks. Capability
data itself does not authenticate the endpoint or establish revision-2 support.

The sole revision-2 opt-in is this empty capabilities request. Every listed
application parameter is required; these are existing revision-1 keys, with an
explicitly different `extensionRevision` value. No new advertisement key is used.

| Request parameter | Exact type and value |
| --- | --- |
| `protocol` | String `"qfli-interop/1"` |
| `purpose`, `extensionRevision`, `action` | Strings `"capabilities"`, `"2"`, `"analyze"` |
| `sessionId`, `sessionToken` | Fresh strings matching the complete lowercase hex grammars of 32 and 64 characters |
| `generation` | Native integer in `1..9007199254740991`; registered before launch |
| `callerBundle` | String `"com.azurekiln.qflistudio"`; never a substitute for OS identity |
| `expectedReceiverBundle`, `bridgeAction` | Strings equal to the bound receiver and installed adapter's fixed Studio action |
| `language` | String from the validated revision-1 receiver language list |
| `timeoutMs` | Canonical decimal string representing `1000..120000`, with no leading zero |
| `entry`, `stdin`, `files` | Strings `""`, `""`, `"[]"` |
| `stdinPresent` | Native boolean `false` |
| `filesDigest` | Lowercase 64-hex SHA-256 of the exact two UTF-8 bytes `[]` |

No URI, MIME type, URI-grant flag, envelope, `argvJson`, `optionsJson` or other
application parameter is admitted. Actual OS identity/projection stays separate.
The receiver accepts this request only if it implements the complete revision-2
request profile and has a successful revision-1 handshake for the same caller,
receiver identity/version and capability digest. Opt-in does not replace an
active execution or reset its deadline. The successful reply contains exactly the existing capability
reply fields: string `protocol`, matching string `sessionId`/`sessionToken`, string
`seq="1"`, string `event="done"`, string `text=""`, string `exitCode="0"`, string
`extensionRevision="2"`, matching native integer `generation`, string
`receiverVersion`/`receiverBundle`, native integer `receiverUid`/`receiverToken`,
string `capabilitiesJson`/`capabilitiesDigest`, and native string-array `languages`.
The full canonical capability bytes/digest and receiver identity/version must
match the validated revision-1 exchange. No `code`, `resultJson`, artifact field
or advertisement field appears in this successful reply.

Only that valid revision-2 reply permits revision-2 execute or cancel. Cache
success by the full caller and receiver bundle/UID/token bindings, receiver
version, capability digest and revision. Invalidate it when any bound value
changes. The receiver records successful negotiation only after its bounded
reply is sent within the original deadline; the caller records it only after
authentication and correlation. A failed or late exchange records no success.

An old Java peer is never sent a revision-2 request: its legacy probe does not
supply the validated revision-1 capability response required above. A revision-1
receiver that does not implement revision 2 rejects the explicit request before
negotiation or session mutation. Its existing decoder maps the unknown revision
to `bad_request`; the frozen receiver terminal mapping is exactly:

```text
protocol             string "qfli-interop/1"
sessionId            exact request string
sessionToken         exact request string
seq                  string "1"
event                string "error"
text                 string ""
exitCode             string "1"
code                 string "bad_request"
extensionRevision    string "1"
generation           exact request native safe integer
receiverVersion      validated canonical decimal string
receiverBundle       exact authenticated bundle string
receiverUid          exact authenticated native integer
receiverToken        exact authenticated native integer
resultJson           canonical JSON string below
capabilitiesJson     absent
capabilitiesDigest   absent
languages            absent
artifactGrantJson    absent
artifactDescriptorsJson absent
```

```json
{"confirmedStop":false,"exitCode":1,"outputTruncated":false,"reason":"receiver_error","status":"failed"}
```

The caller recognizes “revision 2 unavailable” only when this exact error is
correlated to its explicit revision-2 capabilities request and to the previously
validated receiver identity/version. It does not retry or downgrade that request.
A revision-2 receiver maps a malformed but correlated revision-2 request to the
same fields and result, with `extensionRevision="2"` and `code="bad_request"`;
it never labels malformed input as unsupported revision. The response is absent
if trusted caller correlation or OS authentication fails. If no correlated reply
arrives by the existing deadline, preserve the transport timeout result
(`transport_failed`, `transport_lost`, `confirmedStop=false`); timeout alone
proves neither support nor lack of support.

Do not add a key to the closed schema-1 capability document or use its product
`revision` as an OHOS transport version. Any adoption still requires a separate
Next amendment and immutable freeze receipt.

Except for the explicit empty opt-in sent to an already validated revision-1
endpoint, an unnegotiated peer receives only its existing revision-1 shapes.
No new execute key or payload envelope is sent before opt-in succeeds. Every
launch must pass the complete native Want budget. An oversized legacy/revision-1
launch fails locally with the
existing `payload_too_large` refusal; it is never truncated, split into invented
requests or retried as another action. This IPC feasibility gate does not lower
the decoded 256 KiB/64 collector/decoder limits. Full-budget input delivery
requires revision 2.

### Exact proposed field relocation

| Field / location | Legacy and revision 1 | Proposed revision-2 execute |
| --- | --- | --- |
| `protocol`, `sessionId`, `sessionToken`, `language`, `entry`, `action`, `stdin`, `timeoutMs`, `callerBundle`, `bridgeAction` | Keep current meanings/types | Retain as small Want parameters; exact duplicate values in the bound request metadata |
| `purpose`, `generation`, `expectedReceiverBundle`, native `stdinPresent` | Keep revision-1 rules | Retain, with `purpose="execute"`; no scalar coercion |
| `extensionRevision` | Omitted for legacy, string `"1"` for revision 1 | String `"2"`, selected only after negotiation |
| `files` | Exact legacy inline string remains required where frozen | **Forbidden in Want**; exact former string bytes reside in ZIP `meta/files.json` |
| `filesDigest` | SHA-256 of exact UTF-8 `files`, unchanged | Remains a required Want string and appears in bound request metadata; still hashes exact `meta/files.json` bytes, never an inventory, ZIP or canonical reserialization |
| `argvJson`, `optionsJson` | Canonical JSON strings in revision-1 Want execute | **Forbidden in Want**; required strings in ZIP `meta/request.json`; use the same canonical/action validators after hydration |
| `payloadEnvelopeJson` (new) | Forbidden | Required canonical JSON string with exactly `schema`, `kind`, `size`, `sha256`, `filesSize`: JSON integer `schema=2`, string `kind="request-zip"`, integer `size` in `1..2097152`, integer `filesSize` in `2..524288`, and string `sha256` matching exactly 64 lowercase hex characters. Sizes count bytes; the digest covers the entire transferred ZIP and `filesSize` counts exact `meta/files.json` bytes. No numeric strings, fractions or exponent notation |
| actual `Want.uri`, `Want.flags`, `Want.type` | Frozen actual URI/read-grant behavior | One actual granted URI for that ZIP, real SDK read flag and `application/zip`. No `payloadUri` parameter alias and no second grant hidden in JSON |
| caller-local `zipPath` | Internal channel detail | Internal only; never a Want field or receiver filesystem input |
| OS identity fields | Existing trusted extraction/normalization | Unchanged. Their projection is p6's separately reviewed work, not a transport selector |

For revision-2 `capabilities` and `cancel`, retain the frozen empty controls:
`entry=""`, `stdin=""`, native `stdinPresent=false`, `files="[]"` with its real
digest, no URI/envelope/argv/options. Only the explicitly selected request
revision differs. The successful revision-2 capabilities reply must echo `2`;
revision-2 execute/cancel replies echo `2` while preserving the existing
revision-1 response fields and types. Cancel targets the revision and full binding
of the active operation; it cannot change deadlines or switch transports.

For the new profile, explicitly freeze Core's existing scalar interpretation:
`timeoutMs` is a canonical decimal **string**; `generation` is a native safe
integer and `stdinPresent` a native boolean. Frozen legacy Next source converts
`timeoutMs` to a number at `StudioInterop.ets:338`, whereas Core requires a
string at `request_codec.ets:199`. Resolve that adapter/type delta in the new
mapping rather than change the old Java path or silently stringify all scalars.

### ZIP layout and byte budgets

Use fixed reserved transport roots so a legitimate project named `meta` cannot
collide with transport metadata:

```text
meta/files.json       exact legacy filesJson bytes, no newline/BOM/re-encoding
meta/request.json     canonical bound metadata object
project/<path>        the same project-file bytes, one member for each files entry
```

`meta/request.json` has exactly `schema:2`, all the execute parameters listed in
the first two table rows, `extensionRevision:"2"`, `filesDigest`, `argvJson` and
`optionsJson`. Its protocol/session/routing/scalar fields must equal those in the
Want, including generation, expected receiver, entry and `stdinPresent`. No
`files`, envelope descriptor, OS identity fields, absolute workspace path or
callback destination is accepted there. Its argv/options remain canonical JSON
**strings**, avoiding a second interpretation or changed query/preview schema.
Use amendment-3 canonical JSON/UTF-8 for both metadata object and envelope, with
no BOM or trailing LF. The exact legacy `meta/files.json` bytes are not
canonicalized again. The envelope SHA-256 binds this metadata and all member bytes. These are proposed
new closed schemas, not accepted production field names.

Proposed additional transport-only ceilings are: ZIP wire bytes <=2 MiB;
`meta/files.json` <=512 KiB (the current receiver's serialized-files ceiling);
`meta/request.json` <=256 KiB; exactly two metadata members and at most 64 project
members. Metadata has its own quota and never counts as a 65th project file or
as project stdin. Decoded project content remains <=262144 bytes total. Logical
paths, after one exact `project/` prefix removal, keep current 240-character
validation. No directory/link/special/duplicate/unexpected members or encryption.
Never recursively unpack a project file; archive bytes inside an otherwise valid
regular project file remain opaque bytes. Bounded reads, inventory and
decompression enforce actual sizes while reading; a ZIP header cannot authorize
an allocation. Freeze these new overhead ceilings explicitly and verify the
chosen writer can represent the complete admitted legacy input domain within them.

Keeping duplicate project content in `files.json` and ZIP is deliberate for this
bounded amendment: it permits reuse of the exact existing serialization/digest
validator and independent archive comparison. A future digest-only inventory
would be another versioned change, not a quiet replacement of `filesDigest`.

### Validation and lifecycle remain mandatory

1. Authenticate the actual cold/warm Want and establish trusted session correlation
   before URI access, callback or receiver-state mutation. Apply the separately
   reviewed exact-key OS projection; never drop unknown protocol keys.
2. Validate the closed revision-2 envelope/control fields, current negotiation,
   real read grant, deadline and busy binding. Register one pending operation
   before asynchronous copying. A busy request never reads its URI or replaces
   admitted work. Retain the same original deadline through readiness/copy/parse.
3. Copy only the granted ZIP into owned staging, counting actual bytes and hashing
   the copy. Enforce descriptor size/hash before trusting any metadata. Every
   await uses the existing preparation stop control and generation/deadline fence.
4. Validate reserved inventory and strict metadata JSON. Require all bound fields
   to match the authenticated Want. Read exact `filesSize` bytes and run the
   existing files-digest/base64/path/count/decoded-byte checks on them. Reject
   duplicate decoded JSON keys, NUL, invalid Unicode and conflicting paths.
5. Independently compare every `project/<path>` against the decoded files: exact
   set/count, regular kind, actual length and SHA-256. Check entry membership,
   advertised extensions, argv/options and stdin policy before runtime start.
   Do not materialize transport metadata into the project or infer success from
   an archive digest alone.
6. Only a fully validated request reaches the adapter. A pending-envelope type
   must remain distinct from the materialized `ReceiverRequest`; never fake
   `files=[]` while waiting and let existing execution validation pass. Cancel,
   timeout, failed read and malformed metadata stop preparation, await actual I/O
   quiescence, release owned input resources and retain honest stop semantics.

This adds one delayed validation boundary; it does not remove any validation.
No requirement that depends on file bytes can be proved before opening the URI.
Pure envelope rejection still occurs before admission where possible, and the
runtime remains unreachable until all deferred checks pass.

## Complete Want budget and bounded response failure

The complete native Want and its WantParams must each fit within an **80 KiB
(81920-byte)** ceiling: **64 KiB (65536-byte) maximum application serialization
plus a fixed 16 KiB (16384-byte) reserve**
for OS-added identity, parcel framing and transfer overhead. Count parameter
names and values, actual URI, MIME type, flags and all scalar encodings using the
pinned OHOS SDK serialization path. The hosted/device acceptance must prove both
measured forms fit this ceiling, which is below the documented 100 KB lower limit
whether KB means 100000 or 102400 bytes. The SDK/route receipt must establish
that its actual added overhead stays within the reserve; the reserve is not
evidence of that fact. If that bound or measurement is unavailable, the
revision-2 transport stays unavailable. UTF-8 JSON length is
not a substitute. Apply preflight to legacy and revision-1 launches too; refuse
an over-budget launch with the existing local `payload_too_large` error before
starting the Ability.

Revision-2 request bodies use the exact field relocation and ZIP ceilings above.
Preserve the 256 KiB decoded project, 64-file, 240-character
path, 4 KiB stdin, 64-argument, 16 KiB aggregate argv and 4096-byte per-argument
limits. Preserve the existing 100000-byte serialized `argvJson` parser ceiling
and 16384-byte serialized `optionsJson` ceiling after hydration; neither is a
native Want budget. Preserve exact serialized `files` bytes and `filesDigest`.

Revision-1/2 responses keep the frozen extension reply fields and types; this
proposal adds no response URI profile or response fields. Legacy Java responses
retain their own existing shape; the tables below do not add extension keys to
them. Preserve complete capability
JSON/digest and both frozen artifact descriptor fields. Measure the full native
Want before sending. Never truncate fields, omit a digest, drop descriptors or
report success when the reply cannot fit. If a capabilities reply exceeds budget,
send this compact correlated terminal and do not cache negotiation:

```text
protocol             string "qfli-interop/1"
sessionId            exact request string
sessionToken         exact request string
seq                  string "1"
event                string "error"
text                 string ""
exitCode             string "1"
code                 string "payload_too_large"
extensionRevision    selected request revision string ("1" or "2")
generation           exact request native safe integer
receiverVersion      validated canonical decimal string
receiverBundle       exact authenticated bundle string
receiverUid          exact authenticated native integer
receiverToken        exact authenticated native integer
resultJson           canonical JSON string below
capabilitiesJson     absent
capabilitiesDigest   absent
languages            absent
artifactGrantJson    absent
artifactDescriptorsJson absent
```

```json
{"confirmedStop":false,"exitCode":1,"outputTruncated":false,"reason":"receiver_error","status":"failed"}
```

For an oversized execute reply, stop under the existing preparation/runtime
control and await actual I/O quiescence. Do not race cleanup against a timer or
delete a stage still used by the runtime. Revoke and delete only newly created,
undelivered output grants for this operation; previously delivered grants retain
their frozen expiry/ownership rules. Do not include partial descriptors or claim
artifact delivery. Apply this exact mapping after cleanup has settled:

| Cleanup outcome | Outer `code` / `exitCode` | Exact `resultJson` values |
| --- | --- | --- |
| Runtime, owned input/stage and failed-reply grant cleanup all confirmed | Strings `"payload_too_large"` / `"1"` | `status:"failed"`, `exitCode:1`, `confirmedStop:true`, `reason:"receiver_error"`, `outputTruncated:T` |
| Any required cleanup returns unconfirmed or throws | Strings `"internal"` / `"1"` | `status:"transport_failed"`, `exitCode:1`, `confirmedStop:false`, `reason:"stop_unconfirmed"`, `outputTruncated:T` |

Here `T` is a native JSON boolean, true exactly when the original terminal
already reported truncation or its nonempty text is omitted from the compact
error. Descriptor omission is represented by failure, never by truncation of a
successful artifact result. All other fields match the bounded terminal table:
`event="error"`, `seq="1"`, `text=""`, the same identity/correlation/revision,
and no capabilities, languages or artifact fields. Serialize `resultJson` using
the same frozen canonical JSON policy. These use existing status/reason enums.

An unsettled preparation, stop, release or grant-cleanup operation emits no
terminal and keeps its resources and busy slot. An unconfirmed settled result
may send the bounded `stop_unconfirmed` terminal once, but keeps the session/lane
and unresolved resources; later cleanup cannot send a second terminal. A
confirmed cleanup may release the slot even when callback delivery fails, but
failed delivery never becomes caller success or a retry with dropped metadata.
The compact error itself must pass the same native budget check. If it cannot
fit, or sending fails, make no oversized send or second callback: the caller
retains the existing transport-loss outcome and no delivery receipt. Normal
terminal replies keep their 4 KiB UTF-8 text bound and truncation indicator.

| Field | Handling under this request-only proposal |
| --- | --- |
| `stdin`, native `stdinPresent` | Keep inline; <=4096 UTF-8 bytes, no NUL, and preserve empty-present versus absent. Count in the complete Want budget. |
| `argvJson`, `optionsJson` | Keep together in revision-1 Want; move both to revision-2 `meta/request.json`. Preserve decoded argv limits and all action schemas. |
| `capabilitiesJson`, `capabilitiesDigest`, `languages` | Keep the complete canonical capability document (<=16 KiB), digest and existing language array inline. On total-envelope overflow, send only the bounded terminal above and do not cache negotiation. |
| `text`, `resultJson`, legacy `exitCode`, identity and correlation fields | Retain the frozen fields and types. Apply the total-envelope check after the existing text bound. |
| `artifactDescriptorsJson`, `artifactGrantJson.files` | Keep both complete frozen descriptor documents. On total-envelope overflow, revoke/delete any newly created grant and send the bounded terminal above; never report successful artifact delivery. |

There is no revision-2 output ZIP/envelope in this proposal. Full output byte and
descriptor semantics remain those frozen in sections 7, 11.3 and 12. This
proposal defines the bounded failure mapping when the complete existing reply exceeds the
fixed envelope ceiling.

## Exact implementation surface after a freeze

| Owner / files | Required change; compatibility boundary |
| --- | --- |
| Core `request_codec.ets`, `types.ets` | Add separate versioned envelope/pending decode and URI hydration contracts. Keep legacy/revision-1 `decodeFiles` and purpose behavior, then reuse the same validation on hydrated exact bytes. Preserve closed unknown-key behavior and p6's projection boundary. |
| Core `receiver_host.ets`, `session_registry.ets` | Admit pending envelopes using existing original deadline/control; hydrate and verify before materialization/runtime. Match negotiated revision in the session key and cancel/reply paths. Preserve one busy slot and quiescent cleanup. |
| Core Dart caller/ZIP addition | Add a dedicated revision-2 encoder/writer; do not mutate legacy `InteropRequest.toLaunchParameters`, collector limits or legacy ZIP behavior as a side effect. Capture one immutable file set; derive legacy serialized bytes, digests and ZIP from it, never reread edited source. Own paths by session/generation and clean only that operation. |
| Core `event_writer.ets`, negotiation state | Echo the recognized request revision in its correlated replies; record revision-2 negotiation only after successful opt-in. Keep legacy/revision-1 responses free of revision-2 advertisement fields. Enforce the fixed full-Want budget and exact bounded overflow/cleanup failure mapping; keep the existing response schema otherwise unchanged. |
| Next `StudioInterop.ets` / Want-channel adapter | Add negotiated revision-2 mapping, actual URI/grants and native scalar preservation; do not use the legacy string-only map for booleans/generation. Retain caller-local paths only in the channel; validate before launch and preserve callback mailbox/deadline. Existing omission of files is not a revision-1 compliant shortcut. |
| Language adapters / sync | Sync exact accepted Core bytes; implement bounded metadata reads and grant ownership under the new ports. Legacy Java decoder/executor and its experimental background transport remain separate. No consumer receives a guessed wire format. |

## Decisions requiring Next amendment

- Adopt the request-only OHOS revision 2 and its explicit empty capabilities
  opt-in/confirmation sequence. Keep legacy probe and revision-1 response keys,
  schema-1 capabilities and Android contracts intact; add no advertisement.
- Approve the per-purpose field table: execute removes inline `files`, argv and
  options only under the new revision, retains the original `filesDigest`, adds
  the envelope descriptor, and keeps empty probe/cancel serialization unchanged.
  Freeze scalar types, including `timeoutMs`, in the new bridge mapping.
- Freeze reserved ZIP layout, metadata closed keys, exact byte/digest scopes,
  separate transport overhead quotas and validation timing. Removing the frozen
  inline requirement needs an explicit amendment even when checks move intact.
- Freeze caller-side native Want budget accounting against the selected SDK,
  including system metadata overhead. Coordinate this with p6 without changing
  its authentication/projection rules or treating projection as IPC repair.
- Approve the chosen request-only scope, unchanged successful reply shape and
  exact oversized-reply/cleanup failure mappings above. A URI output profile is
  outside this proposal and requires a separate amendment; neither duplicated
  descriptor fields nor full capabilities may be omitted from a success reply.
- Update frozen design §§11/11.3/12, implementation S3 wire/transport + S4 OHOS
  routing, and A10/A14/A31/A35 with new hosted vectors. Issue an immutable freeze
  receipt to Core, Next and all language owners before implementation or pins.

## Proposed hosted acceptance and handoff

Execute production codecs/host and both real bridge mappings on GitHub-hosted
runners: legacy/probe bytes and existing response keys unchanged; old Java gets
no opt-in; a validated revision-1 peer gets only the explicit empty opt-in using
existing keys before support is known. Check its exact correlated `bad_request`,
valid revision-2 confirmation, malformed opt-in, identity/digest change and late
reply; none can manufacture negotiated support. Revision-2 execute cannot run
without negotiation. A full 262144-byte binary file and 64-file boundary transfer
without putting base64 in Want; +1 byte/+1 file fail; altered files serialization,
digest, ZIP bytes, metadata binding, member count/path/kind, entry or argv/options
all fail before runtime. Check original deadlines, cancel during copy/parse,
busy-no-read, stale generation, partial-stage cleanup and exactly-once honest
terminal. Include native booleans/numbers, worst-case escaped metadata and
complete-envelope boundaries, source synchronization and consumer pin receipts.
Exercise oversized capabilities and both complete artifact metadata fields;
assert the exact bounded errors, discarded text's truncation flag, failed-grant
cleanup, pending/failed stop retaining the lane, and at most one terminal attempt.
An over-budget compact error or failed callback proves no successful delivery.
Actual OS delivery, grant visibility/revocation and system metadata overhead need
the pinned runtime/SDK evidence; a host fake cannot establish those properties.

This file is source research and a review proposal. No product source, workflow,
peer file or Git state was changed. No local build, test, analyzer, install,
product execution, artifact download or workflow dispatch was run. Root may
commit this file and request the Next amendment; READY does not mean the new
transport is frozen, implemented, validated or device accepted.
