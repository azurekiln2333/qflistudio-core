import 'dart:collection';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'toolchain_protocol.dart' show isToolchainRelativePath;

/// Frozen editor-buffer input for Next's Android project-snapshot capture.
///
/// [projectRoot] is an absolute, lexically normalized POSIX path. Normalization
/// does not access the filesystem or prove canonical identity, readability,
/// containment through symlinks, or ownership. Next must verify those facts and
/// materialize the complete project under its own snapshot lease.
/// The driver's 4096-byte root limit applies to that staged directory, not to
/// this internal source-workspace path.
///
/// [entry] and [overlays] keys are canonical relative file paths. Each overlay
/// replaces the corresponding disk file, or adds a new unsaved file. The entry
/// need not occur in [overlays]: Next may capture it from disk. Empty overlays
/// are valid and do not imply an empty project.
///
/// Supplied bytes are already encoded by the editor. This value preserves them
/// without decoding, newline conversion, truncation, or writing to disk. Both
/// the map and its copied byte lists are immutable. These overlay bounds do not
/// replace Next's aggregate budget checks over overlays plus captured files.
final class InteropProjectSnapshotInput {
  factory InteropProjectSnapshotInput({
    required String projectRoot,
    required String entry,
    required Map<String, List<int>> overlays,
  }) {
    if (!p.posix.isAbsolute(projectRoot) ||
        projectRoot.contains('\u0000') ||
        !_hasValidScalars(projectRoot)) {
      throw const FormatException(
        'Snapshot project root must be an absolute path',
      );
    }
    final normalizedRoot = p.posix.normalize(projectRoot);
    _requireRelativePath(entry);
    if (overlays.length > maxProjectFiles) {
      throw const FormatException('Snapshot overlays exceed the file limit');
    }

    // Inspect every path/count/length before allocating any overlay byte copy.
    final pending = <({String path, List<int> bytes, int length})>[];
    var totalBytes = 0;
    for (final overlay in overlays.entries) {
      _requireRelativePath(overlay.key);
      if (pending.length >= maxProjectFiles) {
        throw const FormatException('Snapshot overlays exceed the file limit');
      }
      final length = overlay.value.length;
      if (length < 0 || length > maxProjectBytes - totalBytes) {
        throw const FormatException('Snapshot overlays exceed the byte limit');
      }
      totalBytes += length;
      pending.add((path: overlay.key, bytes: overlay.value, length: length));
    }
    for (final overlay in pending) {
      if (overlay.bytes.length != overlay.length) {
        throw const FormatException('Snapshot overlay changed during capture');
      }
      for (final byte in overlay.bytes) {
        if (byte < 0 || byte > 255) {
          throw const FormatException(
            'Snapshot overlays must contain bytes 0..255',
          );
        }
      }
      if (overlay.bytes.length != overlay.length) {
        throw const FormatException('Snapshot overlay changed during capture');
      }
    }

    final frozen = <String, List<int>>{};
    for (final overlay in pending) {
      if (overlay.bytes.length != overlay.length) {
        throw const FormatException('Snapshot overlay changed during capture');
      }
      final copy = Uint8List(overlay.length);
      for (var index = 0; index < overlay.length; index++) {
        final byte = overlay.bytes[index];
        if (byte < 0 || byte > 255) {
          throw const FormatException(
            'Snapshot overlays must contain bytes 0..255',
          );
        }
        copy[index] = byte;
      }
      if (overlay.bytes.length != overlay.length) {
        throw const FormatException('Snapshot overlay changed during capture');
      }
      frozen[overlay.path] = UnmodifiableListView<int>(copy);
    }
    return InteropProjectSnapshotInput._(
      projectRoot: normalizedRoot,
      entry: entry,
      overlays: Map<String, List<int>>.unmodifiable(frozen),
      overlayBytes: totalBytes,
    );
  }

  const InteropProjectSnapshotInput._({
    required this.projectRoot,
    required this.entry,
    required this.overlays,
    required this.overlayBytes,
  });

  static const int maxProjectBytes = 33554432;
  static const int maxProjectFiles = 4096;
  static const int maxPathComponents = 64;

  final String projectRoot;
  final String entry;
  final Map<String, List<int>> overlays;

  /// Decoded overlay bytes only; Next also counts all other captured inputs.
  final int overlayBytes;

  static void _requireRelativePath(String path) {
    // Every valid scalar uses at least as many UTF-8 bytes as UTF-16 units.
    // Reject this cheap lower bound before the shared validator encodes bytes.
    if (path.length > 240 ||
        !_hasValidScalars(path) ||
        !isToolchainRelativePath(path) ||
        path.split('/').length > maxPathComponents) {
      throw const FormatException('Invalid snapshot relative file path');
    }
  }

  static bool _hasValidScalars(String value) {
    for (var index = 0; index < value.length; index++) {
      final unit = value.codeUnitAt(index);
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (++index >= value.length) return false;
        final low = value.codeUnitAt(index);
        if (low < 0xdc00 || low > 0xdfff) return false;
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        return false;
      }
    }
    return true;
  }
}
