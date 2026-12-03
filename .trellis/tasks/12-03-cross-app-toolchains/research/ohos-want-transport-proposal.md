# OHOS Want transport proposal

Status: **READY for Core/Next review; proposed, not adopted**. The current Next authority is revision 1, amendment 4, `bd9a9e5fd29ed2fbdaef3309efb719ea43fcbfcd`. Amendment 4 changes decoded opaque-token rules only; it does not adopt this transport proposal. The amendment-3 design pin below remains the source for the unchanged transport contract. This research owns this file only. Root owns Git and any contract handoff.
p6 owns native OS metadata projection; this proposal does not change that work.

## Conclusion

The frozen request cannot carry its full permitted input inline in an OHOS Want.
The pinned official docs disagree across languages: the English Want reference says 100 KB for both Want (line 20) and WantParams (line 44), while the Chinese Want reference says API version 23+ supports 200 KB and API version 22 and earlier supports 100 KB (lines 22–23); its line 47 says WantParams follows the Want limit. Even using the larger Chinese API 23+ limit, one 262144-byte file needs `4 * ceil(262144 / 3) = 349528` base64 characters/bytes, before paths, JSON, other parameters or IPC overhead. That exceeds both documented maxima. The sources do not define KB as 100000 or 102400 bytes, but the example exceeds either interpretation.

Recommend an explicitly negotiated **OHOS extension revision 2** that places
large request metadata and content in one read-granted ZIP. Keep the exact
legacy `files` serialization and its `filesDigest` check inside that ZIP, plus
independent ZIP inventory/byte checks. Preserve the **256 KiB decoded project /
64 project-file** allowance and every legacy decoder. Do not send the new shape
to revision-1 or old Java receivers. Amendment 4 remains the current authority and changes decoded opaque-token rules only; it does not adopt the proposed revision-2 Want transport or change the reviewed amendment-3 request contract cited above. Any transport wire change still needs a separate explicit Next amendment and freeze receipt.

## Source evidence

| Source | Exact evidence |
| --- | --- |
| Official English docs | `openharmony/docs` commit `f41b9345badd47c7ab0c263344cd7f4b5a549afb`, `en/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md`, blob `159d6e4eeb4b8b7a6e071ba922a7dea92053a2bf`, 17572 bytes. Line 20: “The maximum data supported in the **Want** field is 100 KB.” Line 44 separately says WantParams supports a maximum of 100 KB and recommends WriteRawDataBuffer or URI mode above that limit. Lines 42–45 define actual `uri`, MIME `type`, parameters and URI read-grant flags. Retrieved through read-only GitHub contents API at the immutable ref and decoded in memory; no source download file. |
| Official Chinese docs | Same `openharmony/docs` commit, `zh-cn/application-dev/reference/apis-ability-kit/js-apis-app-ability-want.md`, blob `07d87699be3fe11a1ad916dfcbd71f9eb469c339`, 16952 bytes. Lines 22–23: “API version 23开始” supports 200 KB; API version 22 and earlier supports 100 KB. Line 47 says WantParams maximum data follows the Want limit and recommends WriteRawDataBuffer or URI mode above it. Read-only GitHub contents API at the same immutable ref; decoded in memory, no source download file. |
| Frozen Next design | At `2ceb001003b4185b01544242116bb7fb0d07e1e4`, `.trellis/tasks/12-02-cross-app-toolchains/design.md`, blob `8117175f49c174d190b340e29d4851a4bc8dba34`: lines 1270–1301 require legacy `files`/`filesDigest` in every purpose; 1337–1353 require actual Want URI, the unchanged decoded limits and preservation of serialization checks alongside ZIP inventory. Lines 16–17 require a reviewed amendment/new freeze receipt for any wire change. |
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

Keep `protocol="qfli-interop/1"`, the channels, action/purpose vocabularies,
identity/session grammar and legacy field types. Add OHOS `extensionRevision="2"`
as a separate, explicitly selected profile; do not redefine revision 1.

Proposed bootstrap addition: an authenticated probe/capability response may add
`supportedExtensionRevisionsJson`, a canonical JSON string containing a unique,
ascending integer array, initially `[1,2]`. A new caller must bind this to the
installed receiver identity/version, capability digest and OS caller evidence.
Absent/invalid advertisement never authorizes revision 2. The ordinary payload-free
legacy request remains byte-for-byte compatible. An explicit revision-2
capabilities request then confirms revision 2 before execute/cancel uses it.
This new advertisement and handshake sequence require Next amendment approval.
Do not add a key to the closed schema-1 capability document or use its product
`revision` as an OHOS transport version.

An old Java compatibility execution remains on its separate legacy path.
A revision-1 peer receives only revision-1 shapes that pass the complete native
Want budget. An oversized legacy/revision-1 launch fails locally with the existing
size/transport error; it is never truncated, split into invented requests or
retried as another action. This IPC feasibility gate does not lower the decoded
256 KiB/64 collector/decoder limits. Full-budget delivery requires revision 2.

### Exact proposed field relocation

| Field / location | Legacy and revision 1 | Proposed revision-2 execute |
| --- | --- | --- |
| `protocol`, `sessionId`, `sessionToken`, `language`, `entry`, `action`, `stdin`, `timeoutMs`, `callerBundle`, `bridgeAction` | Keep current meanings/types | Retain as small Want parameters; exact duplicate values in the bound request metadata |
| `purpose`, `generation`, `expectedReceiverBundle`, native `stdinPresent` | Keep revision-1 rules | Retain, with `purpose="execute"`; no scalar coercion |
| `extensionRevision` | Omitted for legacy, string `"1"` for revision 1 | String `"2"`, selected only after negotiation |
| `files` | Exact legacy inline string remains required where frozen | **Forbidden in Want**; exact former string bytes reside in ZIP `meta/files.json` |
| `filesDigest` | SHA-256 of exact UTF-8 `files`, unchanged | Remains a required Want string and appears in bound request metadata; still hashes exact `meta/files.json` bytes, never an inventory, ZIP or canonical reserialization |
| `argvJson`, `optionsJson` | Canonical JSON strings in revision-1 Want execute | **Forbidden in Want**; required strings in ZIP `meta/request.json`; use the same canonical/action validators after hydration |
| `payloadEnvelopeJson` (new) | Forbidden | Required canonical JSON string: `{schema:2,kind:"request-zip",size,sha256,filesSize}`. Closed keys; integer byte sizes; lowercase SHA-256 of the entire transferred ZIP; `filesSize` is exact `meta/files.json` byte length |
| actual `Want.uri`, `Want.flags`, `Want.type` | Frozen actual URI/read-grant behavior | One actual granted URI for that ZIP, real SDK read flag and `application/zip`. No `payloadUri` parameter alias and no second grant hidden in JSON |
| caller-local `zipPath` | Internal channel detail | Internal only; never a Want field or receiver filesystem input |
| OS identity fields | Existing trusted extraction/normalization | Unchanged. Their projection is p6's separately reviewed work, not a transport selector |

For revision-2 `capabilities` and `cancel`, retain the frozen empty controls:
`entry=""`, `stdin=""`, native `stdinPresent=false`, `files="[]"` with its real
digest, no URI/envelope/argv/options. Only the selected extension revision and
negotiation response additions differ. Cancel must target the revision and full
binding of the active operation; it cannot change deadlines or switch transports.
A revised event writer echoes the selected negotiated revision rather than
unconditionally writing `1`.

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
The envelope SHA-256 binds this metadata and all member bytes. These are proposed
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

## Other compound fields and complete Want budget

Moving only `files` fixes the demonstrated input contradiction but does not prove
that every request/response fits. Both endpoints need one complete native Want
budget, including routing fields, scalar representation, string escaping/storage,
URI, descriptors and system-added metadata. UTF-8 JSON length and decoded project
size are not measurements of an OHOS IPC parcel. A receiver-side post-delivery
check cannot prevent the caller's IPC launch failure.

Propose a conservative 64 KiB application-Want preflight ceiling, with a pinned
SDK serialization calculation/measurement and an explicit allowance for runtime
metadata; do not claim the official 100 KB is an application-content allowance.
The selected SDK/runtime must prove the resulting full transferred Want fits the
documented limit. The preflight formula and allowance remain a Next/platform
approval item; no guessed bytes-per-character rule is a completed check.

| Field | Proposed handling / decision |
| --- | --- |
| `stdin`, native `stdinPresent` | Keep inline and finite: <=4096 UTF-8 bytes, no NUL, empty-present distinct from absent. Preserve real types and include them in the full budget. |
| `argvJson`, `optionsJson` | Move together to request metadata for revision 2. This avoids legal escaping/SQL parameter overhead accumulating in the Want. Preserve decoded argv 64/16 KiB/4096-per-string and all existing action checks; do not enlarge SQL options by relocation. |
| `capabilitiesJson`, `capabilitiesDigest`, `languages` | Keep canonical full <=16 KiB capability document inline only with full-envelope preflight. Do not project one platform before digest validation or truncate the document/languages. The new revision advertisement must fit too. If full valid capability delivery cannot fit, a separately specified capability-URI profile is required. |
| `text`, `resultJson`, legacy `exitCode`, seq/session/receiver fields | Keep existing 4 KiB UTF-8 final text behavior and exact closed result/identity types. These bounds do not authorize large JSON metadata. Existing explicit text truncation status is separate from payload rejection. |
| `artifactDescriptorsJson`, `artifactGrantJson.files` | They repeat up to 64 descriptors. Do not silently delete either field in revision 1 or assume URI artifact bytes solve metadata size. At minimum preflight the complete terminal; an oversized reply must produce an explicit bounded delivery-unavailable result using an approved existing error mapping, never success or lost descriptor fields. Supporting the full output allowance without this extra failure needs the explicit URI-backed reply profile below. |

For complete revision-2 output support, recommend a separate, explicitly
approved reply profile. Replace the two inline descriptor documents **only in
that profile** with a new `artifactEnvelopeJson` string, closed as
`{schema:2,kind:"artifact-zip",size,sha256,metadataSize}`, and the **actual callback
Want URI/read flag/type**. The one ZIP holds `meta/artifacts.json` and
`artifacts/<path>`. The metadata is a new closed schema-2 record containing the
full authenticated request/receiver binding and one authoritative `files` array
of unchanged typed descriptors. Reuse all existing descriptor, output/action and
per-file byte/hash checks. Do not reuse schema-1 `artifactGrantJson` with altered
digest semantics and do not place the containing archive's digest inside itself:
the envelope alone hashes/sizes the complete ZIP. Its actual granted URI is the
only data authorization, never a metadata path.

Preserve 32 MiB decoded output/64 regular artifact files, the original 900000 ms
grant TTL and import-before-expiry. Proposed separate ceilings are 256 KiB
metadata and 34 MiB ZIP wire bytes; demonstrate full admitted output coverage
before freezing them. Core `ReceiverReply` currently has no URI/flags/type, and
`payload_grants.ets` currently checks `created.size` against the 32 MiB ceiling;
the new profile must distinguish wire bytes from decoded output rather than
raise that output limit accidentally. This needs additive adapter/types changes,
a complete import/grant schema and a Next field-table amendment. Until approved,
this is a proposed output extension, not permission to omit frozen response
fields. An input-only amendment must state that output coverage remains separate.

## Exact implementation surface after a freeze

| Owner / files | Required change; compatibility boundary |
| --- | --- |
| Core `request_codec.ets`, `types.ets` | Add separate versioned envelope/pending decode and URI hydration contracts. Keep legacy/revision-1 `decodeFiles` and purpose behavior, then reuse the same validation on hydrated exact bytes. Preserve closed unknown-key behavior and p6's projection boundary. |
| Core `receiver_host.ets`, `session_registry.ets` | Admit pending envelopes using existing original deadline/control; hydrate and verify before materialization/runtime. Match negotiated revision in the session key and cancel/reply paths. Preserve one busy slot and quiescent cleanup. |
| Core Dart caller/ZIP addition | Add a dedicated revision-2 encoder/writer; do not mutate legacy `InteropRequest.toLaunchParameters`, collector limits or legacy ZIP behavior as a side effect. Capture one immutable file set; derive legacy serialized bytes, digests and ZIP from it, never reread edited source. Own paths by session/generation and clean only that operation. |
| Core `event_writer.ets`, negotiation state | Version advertisement/echo and complete-envelope checks. Optional URI-backed output requires the separate reply changes above, plus `payload_grants.ets` wire-vs-decoded size accounting. |
| Next `StudioInterop.ets` / Want-channel adapter | Add negotiated revision-2 mapping, actual URI/grants and native scalar preservation; do not use the legacy string-only map for booleans/generation. Retain caller-local paths only in the channel; validate before launch and preserve callback mailbox/deadline. Existing omission of files is not a revision-1 compliant shortcut. |
| Language adapters / sync | Sync exact accepted Core bytes; implement bounded metadata reads and grant ownership under the new ports. Legacy Java decoder/executor and its experimental background transport remain separate. No consumer receives a guessed wire format. |

## Decisions requiring Next amendment

- Adopt OHOS revision 2 and the exact authenticated revision-advertisement and
  confirmation sequence; keep schema-1 capabilities and Android contracts intact.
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
- State whether this amendment covers only request transport. Full output support
  needs a separately complete reply/grant metadata profile; neither duplicated
  descriptor fields nor full capabilities may be silently omitted to fit.
- Update frozen design §§11/11.3/12, implementation S3 wire/transport + S4 OHOS
  routing, and A10/A14/A31/A35 with new hosted vectors. Issue an immutable freeze
  receipt to Core, Next and all language owners before implementation or pins.

## Proposed hosted acceptance and handoff

Execute production codecs/host and both real bridge mappings on GitHub-hosted
runners: legacy/probe bytes unchanged; v1 never receives v2 keys; v2 cannot run
without negotiation; a full 262144-byte binary file and 64-file boundary transfer
without putting base64 in Want; +1 byte/+1 file fail; altered files serialization,
digest, ZIP bytes, metadata binding, member count/path/kind, entry or argv/options
all fail before runtime. Check original deadlines, cancel during copy/parse,
busy-no-read, stale generation, partial-stage cleanup and exactly-once honest
terminal. Include native booleans/numbers, worst-case escaped metadata and
complete-envelope boundaries, source synchronization and consumer pin receipts.
Actual OS delivery, grant visibility/revocation and system metadata overhead need
the pinned runtime/SDK evidence; a host fake cannot establish those properties.

This file is source research and a review proposal. No product source, workflow,
peer file or Git state was changed. No local build, test, analyzer, install,
product execution, artifact download or workflow dispatch was run. Root may
commit this file and request the Next amendment; READY does not mean the new
transport is frozen, implemented, validated or device accepted.
