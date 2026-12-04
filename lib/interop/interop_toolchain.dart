/// Public additive cross-app toolchain API.
///
/// The legacy qfli-interop/1 API remains available from its existing import
/// path. Internal JSON parser and canonicalizer implementation types are not
/// re-exported here.
library;

export 'interop_capabilities.dart';
export 'interop_jsonl.dart';
export 'interop_project_snapshot.dart';
export 'interop_snapshot_capture.dart';
export 'interop_snapshot_handler.dart';
export 'toolchain_catalog.dart';
export 'toolchain_commands.dart';
export 'toolchain_protocol.dart';
