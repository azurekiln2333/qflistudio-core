import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../harness_host.dart';
import 'harness_provider.dart';

/// A readable file resolved from an exact source tuple, not a new identity.
/// Callers retain the original [HarnessSessionSource] for leases and cursors.
class ResolvedLocalTranscriptSource {
  const ResolvedLocalTranscriptSource({
    required this.format,
    required this.filePath,
  });

  final HarnessLogFormat format;
  final String filePath;
}

const _fileKinds = <String>{'file', 'jsonl', 'session_file'};
const _fileSources = <String>{'local', 'file', 'jsonl', 'session_file'};
const _maxSearchEntries = 50000;
const _maxSearchDepth = 4;
const _maxMetadataBytes = 256 * 1024;
const _metadataReadChunk = 1024;
final _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Resolves only evidenced local source bindings.
///
/// Supported forms:
/// - `pi / path / herdr:pi`: an absolute JSONL path supplied by Herdr.
/// - `codex / id / herdr:codex`: an exact UUID in `.codex/sessions`, with the
///   filename AND the initial `session_meta.payload.id` required to match.
/// - Existing explicit `file|jsonl|session_file` kinds from
///   `local|file|jsonl|session_file`, for Pi, Codex and Claude Code readers.
///
/// Unknown tuples return null without file access. A supported tuple with an
/// invalid value, missing/ambiguous file, unreadable metadata or mismatched ID
/// throws instead of silently changing the selected conversation. No title,
/// cwd, modification time, recent-session limit or provider process is used.
/// [homeDirectory] overrides only the home used for Codex ID lookup, allowing
/// isolated hosted fixtures; it never rebases an explicit source path.
Future<ResolvedLocalTranscriptSource?> resolveExactLocalTranscriptSource({
  required HarnessSessionSource source,
  String? homeDirectory,
}) async {
  final format = switch (source.agent) {
    'pi' => HarnessLogFormat.pi,
    'codex' => HarnessLogFormat.codex,
    'claude' || 'claude-code' => HarnessLogFormat.claude,
    _ => null,
  };
  if (format == null) return null;

  final explicitFile =
      _fileKinds.contains(source.kind) && _fileSources.contains(source.source);
  final herdrPi =
      source.agent == 'pi' &&
      source.kind == 'path' &&
      source.source == 'herdr:pi';
  if (explicitFile || herdrPi) {
    final path = source.value;
    if (path.isEmpty || path.contains('\u0000') || !p.isAbsolute(path)) {
      throw const FormatException(
        'An exact local source requires an absolute file path.',
      );
    }
    if (herdrPi && p.extension(path).toLowerCase() != '.jsonl') {
      throw const FormatException(
        'A Herdr Pi path must identify a JSONL file.',
      );
    }
    await _checkReadableFile(path);
    return ResolvedLocalTranscriptSource(format: format, filePath: path);
  }

  if (source.agent == 'codex' &&
      source.kind == 'id' &&
      source.source == 'herdr:codex') {
    if (source.value.length != 36 || !_uuid.hasMatch(source.value)) {
      throw const FormatException(
        'A Herdr Codex session ID must be an exact UUID.',
      );
    }
    final home = homeDirectory ?? _homeDirectory();
    if (home.isEmpty || home.contains('\u0000') || !p.isAbsolute(home)) {
      throw const FileSystemException(
        'An absolute home directory is required for Codex session lookup.',
      );
    }
    final root = Directory(p.join(home, '.codex', 'sessions'));
    final path = await _findCodexFile(root, source.value);
    await _validateCodexMetadata(path, source.value);
    return ResolvedLocalTranscriptSource(
      format: HarnessLogFormat.codex,
      filePath: path,
    );
  }

  // Claude's explicit file form is evidenced by the existing local opener.
  // No Herdr Claude ID/path form is guessed from its project directory scheme.
  return null;
}

String _homeDirectory() {
  final environment = Platform.environment;
  if (!Platform.isWindows) return environment['HOME'] ?? '';
  final profile = environment['USERPROFILE'];
  if (profile != null && profile.isNotEmpty) return profile;
  final drive = environment['HOMEDRIVE'];
  final path = environment['HOMEPATH'];
  return drive != null && path != null ? '$drive$path' : '';
}

Future<void> _checkReadableFile(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: true);
  if (type != FileSystemEntityType.file) {
    throw FileSystemException(
      'The exact transcript file is missing or is not a regular file.',
      path,
    );
  }
  final handle = await File(path).open(mode: FileMode.read);
  try {
    // Empty logs remain valid explicit file bindings. One byte verifies reads
    // without decoding or scanning history; failures must propagate.
    await handle.read(1);
  } finally {
    await handle.close();
  }
}

Future<String> _findCodexFile(Directory root, String id) async {
  // Streaming directory metadata avoids loading or sorting a history index.
  // Scan the complete bounded tree before accepting a match: the first match
  // is not proof of uniqueness. Exhausted budgets fail, never return a partial
  // search result. Existing Codex layout is sessions/YYYY/MM/DD/rollout-*.jsonl.
  String? match;
  var visited = 0;
  final pending = <({Directory directory, int depth})>[
    (directory: root, depth: 0),
  ];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    await for (final entity in current.directory.list(followLinks: false)) {
      visited++;
      if (visited > _maxSearchEntries) {
        throw FileSystemException(
          'Exact Codex lookup exceeded its directory-entry budget.',
          root.path,
        );
      }
      if (entity is Directory) {
        if (current.depth >= _maxSearchDepth) {
          throw FileSystemException(
            'Exact Codex lookup exceeded its directory-depth budget.',
            entity.path,
          );
        }
        pending.add((directory: entity, depth: current.depth + 1));
        continue;
      }
      if (!_isCodexFilename(p.basename(entity.path), id)) continue;
      if (entity is! File) {
        throw FileSystemException(
          'An exact Codex filename is not a regular file.',
          entity.path,
        );
      }
      if (match != null) {
        throw FileSystemException(
          'The exact Codex session ID has multiple transcript files.',
          root.path,
        );
      }
      match = entity.path;
    }
  }
  if (match == null) {
    throw FileSystemException(
      'No transcript filename matches the exact Codex session ID.',
      root.path,
    );
  }
  return match;
}

bool _isCodexFilename(String filename, String id) {
  // UUIDs are opaque and case-sensitive here, as in the original source tuple.
  // Requiring the complete suffix excludes ID prefixes and same-cwd decoys.
  if (filename == '$id.jsonl') return true;
  return filename.startsWith('rollout-') && filename.endsWith('-$id.jsonl');
}

Future<void> _validateCodexMetadata(String path, String id) async {
  final record = await _readFirstRecord(path);
  final decoded = jsonDecode(record);
  if (decoded is! Map<String, dynamic> || decoded['type'] != 'session_meta') {
    throw const FormatException(
      'The Codex transcript must begin with session_meta.',
    );
  }
  final payload = decoded['payload'];
  if (payload is! Map<String, dynamic> || payload['id'] != id) {
    throw const FormatException(
      'Codex session_meta.id does not match the exact source ID.',
    );
  }
}

Future<String> _readFirstRecord(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type != FileSystemEntityType.file) {
    throw FileSystemException(
      'The selected Codex transcript is no longer a regular file.',
      path,
    );
  }
  final handle = await File(path).open(mode: FileMode.read);
  try {
    final snapshotLength = await handle.length();
    final bytes = <int>[];
    var bytesRead = 0;
    while (bytesRead < _maxMetadataBytes) {
      final remaining = _maxMetadataBytes - bytesRead;
      final chunk = await handle.read(
        remaining < _metadataReadChunk ? remaining : _metadataReadChunk,
      );
      if (chunk.isEmpty) {
        final record = _metadataText(bytes);
        if (record.isNotEmpty) return record;
        throw const FormatException(
          'The Codex transcript has no session metadata.',
        );
      }
      bytesRead += chunk.length;
      for (final byte in chunk) {
        if (byte == 0x0a) {
          final record = _metadataText(bytes);
          if (record.isNotEmpty) return record;
          bytes.clear();
        } else {
          bytes.add(byte);
        }
      }
    }
    // An unterminated record ending exactly at the budget is complete only
    // when the captured file length proves EOF, not merely a read-window end.
    if (bytesRead >= snapshotLength) {
      final record = _metadataText(bytes);
      if (record.isNotEmpty) return record;
    }
    // No newline/EOF means the record is incomplete at the byte budget. Never
    // decode a truncated JSON prefix as though it were a complete header.
    throw const FormatException(
      'Codex session metadata exceeds the bounded header window.',
    );
  } finally {
    await handle.close();
  }
}

String _metadataText(List<int> bytes) {
  var text = utf8.decode(bytes);
  if (text.startsWith('\ufeff')) text = text.substring(1);
  return text.trim();
}
