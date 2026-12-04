# Core S3 contract questions

Status: source research for owner review, December 3, 2026. No implementation
or green API receipt is claimed.

The current frozen Next contract is
`9e74ae678acf87573700161c38bc83e4aa09334f`, design blob
`e791debc8f9518009ba3b412461cce8ca1244cae`. Core read the exact Git objects,
including the amendment-2 review receipt and the diff from amendment 1.
Android parser/snapshot changes apply; OHOS and capability rules remain from
`a22773e89f6a04bfcb3006342c10da84fd1217cb`.

## Questions for the Next contract owner

1. **Canonical capability strings.** Section 3 specifies UTF-8, code-point key
   ordering and no whitespace, but digest equality needs exact escape spelling.
   Proposed shared vector: quote and backslash use their JSON escapes; the
   five short control escapes use `\b`, `\t`, `\n`, `\f`, `\r`; other permitted
   controls use lowercase `\u00xx`; slash and valid non-ASCII scalar values
   remain literal UTF-8. NUL and unpaired surrogates reject. Confirm the policy
   and commit an exact byte/digest vector before producers lock canonical output.
2. **Closed queryModes semantics.** Section 3 calls this optional/action-specific;
   the SQL section names `statement` and `script`. Proposed rule: require a
   nonempty unique subset of those values for action `query`, forbid the field
   on other actions, retain declared array order. Confirm or correct this rule
   in the immutable contract before Core freezes rejection vectors.
3. **Catalog metadata provenance.** Section 2 freezes eleven Android extension
   IDs and OHOS bundle IDs. Ability names, complete aliases/suffixes and labels
   need an owner source. Core proposes an identity-only eleven-product catalog
   first, keeping existing legacy `InteropTargets` routing unchanged. Unknown
   Ability names remain absent and cannot route execution. Supply exact owner
   source revisions before generated `(bundle, ability)` routes are populated;
   distinguish Script/Web aliases from negotiated action support.

## Resolved boundaries and independent implementation

- Next clarified that legacy probing discovers/liveness-checks the receiver;
  explicit authenticated capabilities establish readiness. The legacy probe
  cannot authorize new actions from an unverified capability document.
- The receiver registry alone owns execution, generation, busy state and
  accepted cancellation. Caller correlation, mailbox, deadline and cancel
  intent do not mutate that registry or prove stop.
- Pinned SDK identity/version extraction and real Ability/grant behavior are
  platform integration evidence gates. They do not block injected-port Core
  receiver code and executable hosted lifecycle tests.
- Core can implement bounded JSONL framing, typed correlation, receiver
  authentication-before-mutation, queue/cleanup/grant lifecycle and the optional
  JSON formatting/tool hooks while the first two codec questions are reviewed.
- Next owns the private Android snapshot lease and installed package checks.
  Core will preserve amendment-2 positive int64-string versions and lexical
  integer validation. Capability canonicalization is not request syntax parsing.
- Next-UID execution, language runtime/packaging and release promotion remain
  separate acceptance gates. Contract examples and Core tests do not satisfy them.
