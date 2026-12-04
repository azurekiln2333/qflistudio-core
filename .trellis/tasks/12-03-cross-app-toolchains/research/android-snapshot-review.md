# Android project snapshot review — amendment 2

**Status:** incorporated by reference; concise implementation consequences only. The earlier amendment-1-based proposal review in this file is superseded.

## Frozen contract

Use Next commit `9e74ae678acf87573700161c38bc83e4aa09334f`, design blob `e791debc8f9518009ba3b412461cce8ca1244cae`, section 6.1.1, as the current Android snapshot contract. Its amendment-2 review receipt is `.trellis/tasks/12-02-cross-app-toolchains/research/amendment2-review-receipt.md` in that frozen tree. Core’s remaining cross-contract questions are recorded at `.trellis/tasks/12-03-cross-app-toolchains/research/contract-questions.md`, commit `dd5b62c60427d42f3314f73f8fc22ef5e17cec1c`; do not duplicate that research here.

The contract assigns Next a private per-run snapshot of unsaved input and required relative dependencies, assets, and package-configuration entries. It caps decoded snapshot bytes at **33,554,432**, regular files at **4096**, path components at **64 including the filename**, and each relative path at **240 UTF-8 bytes**. `projectRoot` has its separate **4096 UTF-8-byte** limit. SDK/assets retain separate inventories and leases. OHOS remains at **262,144 decoded bytes / 64 files**; the snapshot adds no wire or capability keys.

## Core consequences and review boundary

- Keep Android snapshot accounting and UTF-8 path-byte validation separate from Core’s shared OHOS `InteropLimits` and existing character-count `InteropPath`; do not widen or reinterpret the OHOS contract.
- Next owns snapshot creation, confinement, lease sealing, and retention through confirmed process and output-stream cleanup. A regular-file check alone does not classify project bytes as source, assets, or ELF. Use the frozen snapshot requirements and the separate Android asset/native rules; do not infer ELF kind from a path or file type.
- Enforce no-follow, confined traversal and actual streamed-byte/count bounds. Detect changed or incomplete captures and fail rather than truncate or dispatch partial input. The contract protects against cooperating application-component races; it does not claim hostile same-UID isolation.
- Source implementation starts only after Core `design.md` / `implement.md` review and reconciliation against the frozen contract. Device evidence is not a prerequisite to design or implement pure injected-port logic and its hosted tests; device/runtime acceptance remains a separate gate.

This is contract review, not an implementation/export receipt or CI/device acceptance claim. No product source was changed and no local build, test, analysis, formatter, install, download, or Git mutation was run.
