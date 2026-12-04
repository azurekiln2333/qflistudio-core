import 'package:path/path.dart' as p;

import '../editor/open_file.dart';
import '../services/file_encoding.dart';
import 'interop_project_snapshot.dart';

/// Captures live editor buffers for Next's Android project snapshot.
///
/// Call synchronously before awaiting launch preparation. Every writable buffer
/// owned by [projectRoot] is included, even when it is clean. Read-only tabs are
/// historical versions and do not override live source. Other owners are ignored.
/// All selected text and encoding names are frozen before any text is encoded.
/// Conflicting text or encoding at the same normalized path rejects the capture.
///
/// [projectRoot] and selected buffer paths use absolute Android/POSIX paths.
/// [entry] may be absolute or relative to the root and need not be open. Paths are
/// normalized lexically; this function performs no disk lookup or symlink check.
/// Next owns filesystem verification, materialization and the snapshot lease.
InteropProjectSnapshotInput captureInteropProjectSnapshot({
  required String projectRoot,
  required String entry,
  required Iterable<OpenFile> openFiles,
}) {
  final normalizedRoot = p.posix.normalize(projectRoot);
  final input = InteropProjectSnapshotInput(
    projectRoot: projectRoot,
    entry: _relativeFilePath(normalizedRoot, entry, allowRelative: true),
    overlays: const <String, List<int>>{},
  );
  final captured = <String, ({String text, String encoding})>{};
  for (final open in openFiles) {
    if (open.readOnly ||
        !p.posix.isAbsolute(open.projectRootPath) ||
        p.posix.normalize(open.projectRootPath) != input.projectRoot) {
      continue;
    }
    final path = _relativeFilePath(input.projectRoot, open.path);
    final buffer = (text: open.controller.text, encoding: open.encoding);
    final previous = captured[path];
    if (previous != null && previous != buffer) {
      throw FormatException('Conflicting snapshot buffers for $path');
    }
    captured[path] = buffer;
    if (captured.length > InteropProjectSnapshotInput.maxProjectFiles) {
      throw const FormatException('Snapshot overlays exceed the file limit');
    }
  }

  // Validate every normalized path before allocating encoded contents. The
  // final input below validates the byte budget and deeply freezes those bytes.
  InteropProjectSnapshotInput(
    projectRoot: input.projectRoot,
    entry: input.entry,
    overlays: <String, List<int>>{
      for (final path in captured.keys) path: const <int>[],
    },
  );
  final overlays = <String, List<int>>{};
  var totalBytes = 0;
  for (final buffer in captured.entries) {
    final codec = TextCodec.byName(buffer.value.encoding);
    final bytes = codec.encode(buffer.value.text);
    if (bytes.length >
        InteropProjectSnapshotInput.maxProjectBytes - totalBytes) {
      throw const FormatException('Snapshot overlays exceed the byte limit');
    }
    totalBytes += bytes.length;
    overlays[buffer.key] = bytes;
  }
  return InteropProjectSnapshotInput(
    projectRoot: input.projectRoot,
    entry: input.entry,
    overlays: overlays,
  );
}

String _relativeFilePath(
  String root,
  String path, {
  bool allowRelative = false,
}) {
  if (path.isEmpty || path.contains('\u0000')) {
    throw const FormatException('Invalid snapshot file path');
  }
  if (!allowRelative && !p.posix.isAbsolute(path)) {
    throw const FormatException('Snapshot buffer path must be absolute');
  }
  final absolute = p.posix.normalize(
    p.posix.isAbsolute(path) ? path : p.posix.join(root, path),
  );
  if (!p.posix.isWithin(root, absolute)) {
    throw const FormatException(
      'Snapshot file must be inside its project root',
    );
  }
  return p.posix.relative(absolute, from: root);
}
