part of 'transcript_log_reader.dart';

/// Payload counters exclude the fixed-size file identity samples.
class LogTranscriptPage {
  const LogTranscriptPage({
    required this.events,
    this.beforeCursor,
    this.hasEarlier = false,
    this.liveCursor,
    this.bytesRead = 0,
    this.recordsRead = 0,
  });
  final List<TranscriptEvent> events;
  final String? beforeCursor;
  final bool hasEarlier;
  final LogReadCursor? liveCursor;
  final int bytesRead;
  final int recordsRead;
}

class LogReadCursor {
  const LogReadCursor._({
    required this.scope,
    required this.offset,
    required this.recordOffset,
    required this.snapshotSize,
    required this.modifiedMicros,
    required this.changedMicros,
    required this.fence,
    this.carry = const [],
    this.recordBytes = 0,
    this.pendingBytes = const [],
    this.pendingOffset = 0,
    this.pendingEvents = const [],
    this.emittedFinal = false,
    this.oversized = false,
    this.discardingPrefix = false,
    this.piLeafId,
    this.piLinked = false,
  });
  final String scope;
  final int offset, recordOffset, snapshotSize, modifiedMicros, changedMicros;
  final _LogFence fence;
  final List<int> carry, pendingBytes;
  final int recordBytes, pendingOffset;
  final List<TranscriptEvent> pendingEvents;
  final bool emittedFinal, oversized, discardingPrefix;
  final String? piLeafId;
  final bool piLinked;
}

class LogTranscriptDelta {
  const LogTranscriptDelta({
    required this.events,
    required this.cursor,
    this.hasMore = false,
    this.reset = false,
    this.bytesRead = 0,
    this.recordsRead = 0,
  });
  final List<TranscriptEvent> events;
  final LogReadCursor cursor;
  final bool hasMore, reset;
  final int bytesRead, recordsRead;
}

class LogRecordLink {
  const LogRecordLink({required this.offset, required this.id, this.parentId});
  final int offset;
  final String id;
  final String? parentId;
}

class _LogFence {
  const _LogFence(
    this.head,
    this.tail,
    this.tailOffset,
    this.modifiedMicros,
    this.changedMicros,
  );
  final List<int> head, tail;
  final int tailOffset, modifiedMicros, changedMicros;
  Map<String, Object?> toJson() => {
    'head': base64Encode(head),
    'tail': base64Encode(tail),
    'at': tailOffset,
    'modified': modifiedMicros,
    'changed': changedMicros,
  };
  factory _LogFence.fromJson(Map value) {
    final head = base64Decode(value['head'] as String);
    final tail = base64Decode(value['tail'] as String);
    final at = value['at'] as int;
    if (head.length > 64 || tail.length > 64 || at < 0) {
      throw const FormatException('Invalid file identity sample.');
    }
    return _LogFence(
      head,
      tail,
      at,
      value['modified'] as int,
      value['changed'] as int,
    );
  }
}

/// Reverse scanning retains at most one bounded partial source record.
/// A pending record stores an exclusive event-part index, never an event count
/// derived from the currently visible page.
class _HistoryState {
  _HistoryState({
    required this.scanEnd,
    this.suffix = const [],
    this.suffixLength = 0,
    this.pending = const [],
    this.pendingOffset = 0,
    this.pendingParts = 0,
    this.leaf,
    this.parent,
    this.rootReached = false,
  });
  int scanEnd, suffixLength, pendingOffset, pendingParts;
  List<int> suffix, pending;
  String? leaf, parent;
  bool rootReached;
  bool get hasEarlier => pendingParts > 0 || scanEnd > 0;
  Map<String, Object?> toJson() => {
    'end': scanEnd,
    'suffix': base64Encode(suffix),
    'length': suffixLength,
    'pending': base64Encode(pending),
    'at': pendingOffset,
    'part': pendingParts,
    'leaf': leaf,
    'parent': parent,
    'root': rootReached,
  };
  factory _HistoryState.fromJson(Map value, int size) {
    final state = _HistoryState(
      scanEnd: value['end'] as int,
      suffix: base64Decode(value['suffix'] as String),
      suffixLength: value['length'] as int,
      pending: base64Decode(value['pending'] as String),
      pendingOffset: value['at'] as int,
      pendingParts: value['part'] as int,
      leaf: value['leaf'] as String?,
      parent: value['parent'] as String?,
      rootReached: value['root'] as bool,
    );
    if (state.scanEnd < 0 ||
        state.scanEnd > size ||
        state.suffixLength < 0 ||
        state.suffixLength > size ||
        state.suffix.length > kLogMaxLineChars ||
        state.pending.length > kLogMaxLineChars ||
        state.pendingParts < 0 ||
        state.pendingOffset < 0 ||
        state.pendingOffset > size) {
      throw const FormatException('Invalid transcript history position.');
    }
    return state;
  }
}

class _HistoryResult {
  const _HistoryResult(this.events, this.state, this.records);
  final List<TranscriptEvent> events;
  final _HistoryState state;
  final int records;
}

abstract class TranscriptLogReader {
  const TranscriptLogReader({
    required this.providerId,
    required this.format,
    required this.rootPath,
    this.source,
  });
  final String providerId, rootPath;
  final HarnessLogFormat format;
  final HarnessSessionSource? source;
  HarnessSessionSource? get sourceBinding => source;
  Future<List<LogSessionRef>> listSessions({int maxSessions = 40});
  Future<List<TranscriptEvent>> read(
    String filePath, {
    int maxEvents = 400,
    int maxBytes = kLogTailBytes,
  });
  List<TranscriptEvent> parseRecord(String text, String base, int offset) => [];
  bool get supportsRecordParsing => false;
  bool get selectsRecordBranch => false;
  LogRecordLink? branchRecord(String text, int offset) => null;

  /// Only stateless built-in parsers opt in. Custom readers may own unsendable
  /// test/process state; their bounded callback stays in the caller's isolate.
  bool get parseRecordsOffIsolate => false;
  List<String> get warnings => const [];

  Future<LogTranscriptPage> readPage(
    String filePath, {
    int limit = 80,
    String? beforeCursor,
    int maxBytes = kLogTailBytes,
  }) async {
    if (limit < 1 || limit > 200)
      throw RangeError.range(limit, 1, 200, 'limit');
    final budget = maxBytes.clamp(1, kLogTailBytes).toInt();
    if (!supportsRecordParsing) {
      if (beforeCursor != null) {
        throw UnsupportedError('This reader does not support earlier pages.');
      }
      final events = await read(filePath, maxEvents: limit, maxBytes: budget);
      return LogTranscriptPage(
        events: List.unmodifiable(
          events.length > limit
              ? events.sublist(events.length - limit)
              : events,
        ),
      );
    }
    final file = File(filePath);
    final stat = await _requireFile(file);
    final _HistoryState state;
    final _LogFence fence;
    final int snapshotSize;
    if (beforeCursor == null) {
      state = _HistoryState(scanEnd: stat.size);
      fence = await _captureFence(file, stat);
      snapshotSize = stat.size;
    } else {
      final decoded = await _decodeHistory(beforeCursor, file);
      state = decoded.$1;
      fence = decoded.$2;
      snapshotSize = decoded.$3;
    }
    final end = state.scanEnd;
    final start = (end - budget).clamp(0, end).toInt();
    final bytes = await _readRange(file, start, end - start);
    if (bytes.length != end - start) {
      throw const FormatException('Transcript changed while reading history.');
    }
    final boundary =
        start == 0 || (await _readRange(file, start - 1, 1)).firstOrNull == 10;
    final base = logSessionId(providerId, filePath, rootPath: rootPath);
    final result = parseRecordsOffIsolate && bytes.length > 32768
        ? await Isolate.run(
            () => _scanHistory(bytes, start, boundary, state, base, limit),
          )
        : _scanHistory(bytes, start, boundary, state, base, limit);
    if (!await _matchesFence(file, fence, snapshotSize)) {
      throw const FormatException('Transcript changed while reading history.');
    }
    LogReadCursor? live;
    if (beforeCursor == null) {
      live = _pageLiveCursor(
        filePath,
        stat,
        fence,
        bytes,
        start,
        boundary,
        result.state.leaf,
      );
    }
    final earlier = result.state.hasEarlier;
    return LogTranscriptPage(
      events: List.unmodifiable(result.events),
      hasEarlier: earlier,
      beforeCursor: earlier
          ? _encodeHistory(filePath, result.state, fence, snapshotSize)
          : null,
      liveCursor: live,
      bytesRead: bytes.length,
      recordsRead: result.records,
    );
  }

  _HistoryResult _scanHistory(
    List<int> bytes,
    int start,
    bool boundary,
    _HistoryState state,
    String base,
    int limit,
  ) {
    final groups = <List<TranscriptEvent>>[];
    var count = 0;
    var records = 0;
    if (state.pendingParts > 0) {
      final parsed = _parseBytes(state.pending, base, state.pendingOffset);
      if (state.pendingParts > parsed.length) {
        throw const FormatException('Transcript record parts changed.');
      }
      final take = state.pendingParts.clamp(0, limit).toInt();
      groups.add(parsed.sublist(state.pendingParts - take, state.pendingParts));
      state.pendingParts -= take;
      count += take;
      records++;
      if (state.pendingParts == 0) state.pending = const [];
      if (count == limit) return _historyResult(groups, state, records);
    }
    final suffixLength = state.suffixLength;
    final joined = <int>[...bytes, ...state.suffix];
    var right = joined.length;
    var extraLength = suffixLength - state.suffix.length;
    if (suffixLength == 0 && right > 0 && joined[right - 1] == 10) right--;
    state.suffix = const [];
    state.suffixLength = 0;
    while (right > 0 && count < limit && records < 200) {
      final newline = joined.lastIndexOf(10, right - 1);
      if (newline < 0 && start > 0 && !boundary) {
        final total = right + extraLength;
        state.scanEnd = start;
        state.suffixLength = total;
        state.suffix = total <= kLogMaxLineChars
            ? List.unmodifiable(joined.sublist(0, right))
            : const [];
        return _historyResult(groups, state, records);
      }
      final offset = start + newline + 1;
      final raw = joined.sublist(newline + 1, right);
      final length = raw.length + extraLength;
      extraLength = 0;
      state.scanEnd = offset;
      right = newline < 0 ? 0 : newline;
      records++;
      final text = length <= kLogMaxLineChars ? _completeJson(raw) : null;
      var include = true;
      if (selectsRecordBranch && text != null) {
        final link = branchRecord(text, offset);
        if (link != null) {
          if (state.leaf == null) {
            state.leaf = link.id;
          } else if (state.rootReached || link.id != state.parent) {
            include = false;
          }
          if (include) {
            state.parent = link.parentId;
            state.rootReached = link.parentId == null;
          }
        }
      }
      if (!include) continue;
      final events = length > kLogMaxLineChars
          ? <TranscriptEvent>[_unavailable(base, offset, length)]
          : text == null
          ? <TranscriptEvent>[]
          : parseRecord(text, base, offset);
      final take = events.length.clamp(0, limit - count).toInt();
      if (take > 0) groups.add(events.sublist(events.length - take));
      count += take;
      if (take < events.length) {
        state.pending = List.unmodifiable(raw);
        state.pendingOffset = offset;
        state.pendingParts = events.length - take;
      }
    }
    if (right == 0 && start == 0) state.scanEnd = 0;
    return _historyResult(groups, state, records);
  }

  _HistoryResult _historyResult(
    List<List<TranscriptEvent>> groups,
    _HistoryState state,
    int records,
  ) => _HistoryResult(
    groups.reversed.expand((group) => group).toList(),
    state,
    records,
  );

  LogReadCursor _pageLiveCursor(
    String path,
    FileStat stat,
    _LogFence fence,
    List<int> bytes,
    int start,
    bool boundary,
    String? leaf,
  ) {
    var recordOffset = stat.size;
    List<int> carry = const [];
    var emitted = false;
    var missingPrefix = false;
    var length = 0;
    if (bytes.isNotEmpty && bytes.last != 10) {
      final newline = bytes.lastIndexOf(10);
      recordOffset = start + newline + 1;
      final tail = bytes.sublist(newline + 1);
      length = tail.length;
      missingPrefix = newline < 0 && !boundary;
      if (!missingPrefix && length <= kLogMaxLineChars) {
        carry = List.unmodifiable(tail);
        emitted = _completeJson(tail) != null;
      } else if (!missingPrefix) {
        emitted = true;
      }
    }
    return LogReadCursor._(
      scope: _scope(path),
      offset: stat.size,
      recordOffset: recordOffset,
      snapshotSize: stat.size,
      modifiedMicros: stat.modified.microsecondsSinceEpoch,
      changedMicros: stat.changed.microsecondsSinceEpoch,
      fence: fence,
      carry: emitted ? const [] : carry,
      recordBytes: length,
      emittedFinal: emitted,
      oversized: length > kLogMaxLineChars,
      discardingPrefix: missingPrefix,
      piLeafId: leaf,
      piLinked: leaf != null,
    );
  }

  Future<LogReadCursor> startDelta(String filePath, {int? fromOffset}) async {
    final file = File(filePath);
    final stat = await _requireFile(file);
    final offset = fromOffset ?? stat.size;
    if (offset < 0 || offset > stat.size) {
      throw RangeError.range(offset, 0, stat.size, 'fromOffset');
    }
    final preceding = offset == 0
        ? const <int>[]
        : await _readRange(file, offset - 1, 1);
    return LogReadCursor._(
      scope: _scope(filePath),
      offset: offset,
      recordOffset: offset,
      snapshotSize: stat.size,
      modifiedMicros: stat.modified.microsecondsSinceEpoch,
      changedMicros: stat.changed.microsecondsSinceEpoch,
      fence: await _captureFence(file, stat),
      discardingPrefix: offset > 0 && preceding.firstOrNull != 10,
    );
  }

  Future<LogTranscriptDelta> readDelta(
    String filePath,
    LogReadCursor cursor, {
    int maxBytes = 128 * 1024,
    int maxRecords = 200,
  }) async {
    if (cursor.scope != _scope(filePath)) {
      throw const FormatException(
        'Transcript cursor does not match this source.',
      );
    }
    if (!supportsRecordParsing) {
      throw UnsupportedError(
        'This reader does not support incremental records.',
      );
    }
    final budget = maxBytes.clamp(1, 128 * 1024).toInt();
    final recordBudget = maxRecords.clamp(1, 200).toInt();
    final file = File(filePath);
    final stat = await _requireFile(file);
    final sameStamp =
        stat.size == cursor.snapshotSize &&
        stat.modified.microsecondsSinceEpoch == cursor.modifiedMicros &&
        stat.changed.microsecondsSinceEpoch == cursor.changedMicros;
    if (stat.size < cursor.snapshotSize ||
        !await _matchesFence(file, cursor.fence, cursor.snapshotSize)) {
      return LogTranscriptDelta(events: const [], cursor: cursor, reset: true);
    }
    if (sameStamp &&
        cursor.offset == stat.size &&
        cursor.pendingBytes.isEmpty &&
        cursor.pendingEvents.isEmpty) {
      return LogTranscriptDelta(events: const [], cursor: cursor);
    }
    var bytes = cursor.pendingBytes;
    var start = cursor.pendingOffset;
    var offset = cursor.offset;
    var bytesRead = 0;
    if (bytes.isEmpty && offset < stat.size) {
      start = offset;
      bytes = await _readRange(
        file,
        offset,
        (stat.size - offset).clamp(0, budget).toInt(),
      );
      bytesRead = bytes.length;
      offset += bytes.length;
      if (bytes.isEmpty) {
        throw const FormatException(
          'Transcript changed during an append read.',
        );
      }
    }
    final base = logSessionId(providerId, filePath, rootPath: rootPath);
    final scanned =
        parseRecordsOffIsolate && bytes.length + cursor.carry.length > 32768
        ? await Isolate.run(
            () => _scanForward(
              cursor,
              bytes,
              start,
              offset,
              stat.size,
              base,
              recordBudget,
            ),
          )
        : _scanForward(
            cursor,
            bytes,
            start,
            offset,
            stat.size,
            base,
            recordBudget,
          );
    if (scanned.reset) {
      return LogTranscriptDelta(
        events: const [],
        cursor: cursor,
        reset: true,
        bytesRead: bytesRead,
        recordsRead: scanned.recordsRead,
      );
    }
    if (!await _matchesFence(file, cursor.fence, cursor.snapshotSize)) {
      return LogTranscriptDelta(
        events: const [],
        cursor: cursor,
        reset: true,
        bytesRead: bytesRead,
        recordsRead: scanned.recordsRead,
      );
    }
    final next = scanned.cursor;
    final accepted = LogReadCursor._(
      scope: next.scope,
      offset: next.offset,
      recordOffset: next.recordOffset,
      snapshotSize: stat.size,
      modifiedMicros: stat.modified.microsecondsSinceEpoch,
      changedMicros: stat.changed.microsecondsSinceEpoch,
      fence: await _captureFence(file, stat),
      carry: next.carry,
      recordBytes: next.recordBytes,
      pendingBytes: next.pendingBytes,
      pendingOffset: next.pendingOffset,
      pendingEvents: next.pendingEvents,
      emittedFinal: next.emittedFinal,
      oversized: next.oversized,
      discardingPrefix: next.discardingPrefix,
      piLeafId: next.piLeafId,
      piLinked: next.piLinked,
    );
    return LogTranscriptDelta(
      events: scanned.events,
      cursor: accepted,
      hasMore: scanned.hasMore,
      bytesRead: bytesRead,
      recordsRead: scanned.recordsRead,
    );
  }

  LogTranscriptDelta _scanForward(
    LogReadCursor cursor,
    List<int> bytes,
    int start,
    int offset,
    int fileSize,
    String base,
    int recordBudget,
  ) {
    final events = <TranscriptEvent>[];
    var pendingEvents = cursor.pendingEvents;
    final pendingTake = pendingEvents.length.clamp(0, 200).toInt();
    events.addAll(pendingEvents.take(pendingTake));
    pendingEvents = pendingEvents.sublist(pendingTake);
    var carry = <int>[...cursor.carry];
    var recordOffset = cursor.recordOffset;
    var recordBytes = cursor.recordBytes;
    var oversized = cursor.oversized;
    var emitted = cursor.emittedFinal;
    var missingPrefix = cursor.discardingPrefix;
    var leaf = cursor.piLeafId;
    var linked = cursor.piLinked;
    var index = 0;
    var records = 0;
    while (index < bytes.length &&
        records < recordBudget &&
        events.length < 200) {
      final newline = bytes.indexOf(10, index);
      final end = newline < 0 ? bytes.length : newline;
      if (emitted) {
        index = newline < 0 ? end : end + 1;
        if (newline >= 0) {
          emitted = false;
          oversized = false;
          missingPrefix = false;
          carry = [];
          recordBytes = 0;
          recordOffset = start + index;
        }
        continue;
      }
      recordBytes += end - index;
      if (!missingPrefix && !oversized && recordBytes <= kLogMaxLineChars) {
        carry.addAll(bytes.getRange(index, end));
      } else {
        oversized = oversized || recordBytes > kLogMaxLineChars;
        carry = [];
      }
      index = newline < 0 ? end : end + 1;
      final atEof = newline < 0 && offset == fileSize;
      String? text;
      if (!oversized && !missingPrefix) text = _completeJson(carry);
      final complete = newline >= 0 || (atEof && (text != null || oversized));
      if (!complete) continue;
      records++;
      if (selectsRecordBranch && text != null) {
        final link = branchRecord(text, recordOffset);
        if (link != null) {
          if (linked && link.parentId != leaf) {
            return LogTranscriptDelta(
              events: const [],
              cursor: cursor,
              reset: true,
              recordsRead: records,
            );
          }
          leaf = link.id;
          linked = true;
        }
      }
      final parsed = oversized || missingPrefix
          ? <TranscriptEvent>[
              _unavailable(
                base,
                recordOffset,
                recordBytes,
                incomplete: missingPrefix,
                atLeast: atEof,
              ),
            ]
          : text == null
          ? <TranscriptEvent>[]
          : parseRecord(text, base, recordOffset);
      final take = parsed.length.clamp(0, 200 - events.length).toInt();
      events.addAll(parsed.take(take));
      if (take < parsed.length) pendingEvents = parsed.sublist(take);
      carry = [];
      if (newline >= 0) {
        recordOffset = start + index;
        recordBytes = 0;
        oversized = false;
        missingPrefix = false;
      } else {
        emitted = true;
      }
    }
    final pending = bytes.sublist(index);
    final next = LogReadCursor._(
      scope: cursor.scope,
      offset: offset,
      recordOffset: recordOffset,
      snapshotSize: cursor.snapshotSize,
      modifiedMicros: cursor.modifiedMicros,
      changedMicros: cursor.changedMicros,
      fence: cursor.fence,
      carry: List.unmodifiable(carry),
      recordBytes: recordBytes,
      pendingBytes: List.unmodifiable(pending),
      pendingOffset: start + index,
      pendingEvents: List.unmodifiable(pendingEvents),
      emittedFinal: emitted,
      oversized: oversized,
      discardingPrefix: missingPrefix,
      piLeafId: leaf,
      piLinked: linked,
    );
    return LogTranscriptDelta(
      events: List.unmodifiable(events),
      cursor: next,
      recordsRead: records,
      hasMore:
          pending.isNotEmpty || pendingEvents.isNotEmpty || offset < fileSize,
    );
  }

  String _scope(String path) => jsonEncode([
    providerId,
    p.normalize(p.absolute(path)),
    if (source case final HarnessSessionSource binding)
      [binding.agent, binding.kind, binding.source, binding.value],
  ]);

  Future<FileStat> _requireFile(File file) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('Transcript source is unavailable.', file.path);
    }
    return stat;
  }

  Future<List<int>> _readRange(File file, int start, int count) async {
    if (count == 0) return const [];
    final handle = await file.open();
    try {
      await handle.setPosition(start);
      return await handle.read(count);
    } finally {
      await handle.close();
    }
  }

  Future<_LogFence> _captureFence(File file, FileStat stat) async {
    final size = stat.size;
    final length = size.clamp(0, 64).toInt();
    final fence = _LogFence(
      await _readRange(file, 0, length),
      await _readRange(file, size - length, length),
      size - length,
      stat.modified.microsecondsSinceEpoch,
      stat.changed.microsecondsSinceEpoch,
    );
    if (!await _matchesFence(file, fence, size)) {
      throw const FormatException(
        'Transcript changed while binding its cursor.',
      );
    }
    return fence;
  }

  Future<bool> _matchesFence(
    File file,
    _LogFence fence,
    int snapshotSize,
  ) async {
    final stat = await _requireFile(file);
    if (stat.size < snapshotSize) return false;
    // These sources are append-only. A same-size metadata change invalidates
    // the generation even when the changed bytes lie outside the samples.
    // Sampling cannot establish arbitrary whole-file immutability when a
    // producer rewrites content while preserving every observable stat field.
    if (stat.size == snapshotSize &&
        (stat.modified.microsecondsSinceEpoch != fence.modifiedMicros ||
            stat.changed.microsecondsSinceEpoch != fence.changedMicros))
      return false;
    final head = await _readRange(file, 0, fence.head.length);
    final tail = await _readRange(file, fence.tailOffset, fence.tail.length);
    return _sameBytes(head, fence.head) && _sameBytes(tail, fence.tail);
  }

  bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String _encodeHistory(
    String path,
    _HistoryState state,
    _LogFence fence,
    int size,
  ) => base64UrlEncode(
    utf8.encode(
      jsonEncode({
        'v': 2,
        'scope': _scope(path),
        'size': size,
        'fence': fence.toJson(),
        'state': state.toJson(),
      }),
    ),
  );

  Future<(_HistoryState, _LogFence, int)> _decodeHistory(
    String cursor,
    File file,
  ) async {
    try {
      if (cursor.length > 2 * 1024 * 1024) {
        throw const FormatException(
          'Transcript cursor exceeds its size limit.',
        );
      }
      final value = jsonDecode(utf8.decode(base64Url.decode(cursor))) as Map;
      if (value['v'] != 2 || value['scope'] != _scope(file.path)) {
        throw const FormatException(
          'Transcript cursor does not match this source.',
        );
      }
      final size = value['size'] as int;
      final fence = _LogFence.fromJson(value['fence'] as Map);
      if (size < 0 ||
          fence.tailOffset + fence.tail.length > size ||
          !await _matchesFence(file, fence, size)) {
        throw const FormatException('Transcript cursor source has changed.');
      }
      return (_HistoryState.fromJson(value['state'] as Map, size), fence, size);
    } on FileSystemException {
      rethrow;
    } on Object {
      throw const FormatException('Invalid or stale transcript cursor.');
    }
  }

  String? _completeJson(List<int> bytes) {
    try {
      final text = utf8.decode(bytes);
      if (text.trim().isEmpty) return null;
      jsonDecode(text);
      return text;
    } on FormatException {
      return null;
    }
  }

  List<TranscriptEvent> _parseBytes(List<int> bytes, String base, int offset) {
    final text = _completeJson(bytes);
    return text == null ? [] : parseRecord(text, base, offset);
  }

  TranscriptEvent _unavailable(
    String base,
    int offset,
    int bytes, {
    bool incomplete = false,
    bool atLeast = false,
  }) {
    final id = logEventId(base, offset);
    final summary = incomplete
        ? 'Record begins before this page. Load earlier history for its content.'
        : 'Record payload unavailable (${atLeast ? 'at least ' : ''}$bytes bytes).';
    return TranscriptEvent(
      id: id,
      role: TranscriptRole.system,
      text: summary,
      conversationEvent: AgentConversationEvent(
        id: id,
        kind: AgentEventKind.unknown,
        summary: summary,
        detailsAvailable: false,
        rawKind: incomplete ? 'unavailableRecord' : 'oversizedRecord',
        extra: {'recordBytes': bytes, 'atLeast': atLeast},
      ),
    );
  }

  Future<List<List<TranscriptEvent>>> decodeRecords(
    String filePath,
    List<JsonlLine> lines,
  ) async {
    final base = logSessionId(providerId, filePath, rootPath: rootPath);
    List<List<TranscriptEvent>> decode() => [
      for (final line in lines) parseRecord(line.text, base, line.offset),
    ];
    if (parseRecordsOffIsolate) return Isolate.run(decode);
    return decode();
  }
}
