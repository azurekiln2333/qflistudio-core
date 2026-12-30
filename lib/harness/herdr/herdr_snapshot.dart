import 'package:xterm/utils.dart';

/// Local snapshot normalization, kept independent from remote-control models.
/// Removes only confirmed plain grid fill. ANSI styling and meaningful leading,
/// interior, styled-trailing and blank-row whitespace remain source-faithful.
String herdrSnapshotReplay(String text) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final unpadded = _stripGridPadding(normalized);
  final body = unpadded.endsWith('\n')
      ? unpadded.substring(0, unpadded.length - 1)
      : unpadded;
  return body.replaceAll('\n', '\r\n');
}

final UnicodeV11 _widths = UnicodeV11();

String _stripGridPadding(String text) {
  if (text.isEmpty) return text;
  final terminated = text.endsWith('\n');
  final lines = text.split('\n');
  final count = terminated ? lines.length - 1 : lines.length;
  if (count < 2) return text;
  final scans = [for (var i = 0; i < count; i++) _scan(lines[i])];
  var edge = 0;
  for (final scan in scans) {
    if (scan.width > edge) edge = scan.width;
  }
  if (edge <= 0 || scans.where((scan) => scan.width == edge).length < 2)
    return text;
  final result = StringBuffer();
  for (var i = 0; i < count; i++) {
    final scan = scans[i];
    final cut = scan.width == edge ? scan.plainTrailingStart : null;
    result.write(cut == null ? lines[i] : _cut(lines[i], cut));
    if (i < count - 1) result.write('\n');
  }
  if (terminated) result.write('\n');
  return result.toString();
}

class _RowPadding {
  const _RowPadding(this.width, this.plainTrailingStart);
  final int width;
  final int? plainTrailingStart;
}

_RowPadding _scan(String row) {
  var i = 0;
  var width = 0;
  var background = false;
  var reverse = false;
  int? trailing;
  while (i < row.length) {
    final code = row.codeUnitAt(i);
    if (code == 0x1b) {
      final next = _skipEscape(row, i);
      final style = _sgr(row.substring(i, next), background, reverse);
      background = style.$1;
      reverse = style.$2;
      i = next;
      continue;
    }
    final pair =
        code >= 0xd800 &&
        code <= 0xdbff &&
        i + 1 < row.length &&
        row.codeUnitAt(i + 1) >= 0xdc00 &&
        row.codeUnitAt(i + 1) <= 0xdfff;
    final rune = pair
        ? 0x10000 + ((code - 0xd800) << 10) + row.codeUnitAt(i + 1) - 0xdc00
        : code;
    width += _widths.wcwidth(rune);
    if (code == 0x20 && !background && !reverse) {
      trailing ??= i;
    } else {
      trailing = null;
    }
    i += pair ? 2 : 1;
  }
  return _RowPadding(width, trailing);
}

String _cut(String row, int cut) {
  final result = StringBuffer(row.substring(0, cut));
  var i = cut;
  while (i < row.length) {
    if (row.codeUnitAt(i) == 0x1b) {
      final next = _skipEscape(row, i);
      result.write(row.substring(i, next));
      i = next;
    } else if (row.codeUnitAt(i) == 0x20) {
      i++;
    } else {
      result.write(row.substring(i));
      break;
    }
  }
  return result.toString();
}

int _skipEscape(String text, int start) {
  var i = start + 1;
  if (i >= text.length) return i;
  final next = text.codeUnitAt(i);
  if (next == 0x5b) {
    i++;
    while (i < text.length) {
      final code = text.codeUnitAt(i++);
      if (code >= 0x40 && code <= 0x7e) break;
    }
    return i;
  }
  if (const [0x5d, 0x50, 0x58, 0x5e, 0x5f].contains(next)) {
    i++;
    while (i < text.length) {
      final code = text.codeUnitAt(i);
      if (code == 0x07) return i + 1;
      if (code == 0x1b && i + 1 < text.length && text.codeUnitAt(i + 1) == 0x5c)
        return i + 2;
      i++;
    }
    return i;
  }
  return i + 1;
}

(bool, bool) _sgr(String escape, bool background, bool reverse) {
  if (!escape.startsWith('\u001b[') || !escape.endsWith('m'))
    return (background, reverse);
  // Split on both `;` and `:` so ISO-8613-6 colon sub-parameters (modern
  // truecolor, e.g. `ESC[48:2::r:g:bm`) still mark the background; otherwise
  // styled trailing spaces would be misread as plain grid fill and cut.
  final values = escape.substring(2, escape.length - 1).split(RegExp(r'[;:]'));
  var i = 0;
  while (i < values.length) {
    final value = values[i].isEmpty ? 0 : int.tryParse(values[i]);
    if (value == 38 || value == 48 || value == 58) {
      final form = i + 1 < values.length ? int.tryParse(values[i + 1]) : null;
      // form 2 (truecolor) consumes a mode plus an optional color space plus
      // R,G,B — up to five entries; form 5 consumes a mode plus one index.
      // Skipping the maximum keeps a colon sequence from being re-read as
      // opcodes; an empty color-space field parses as 0 and is skipped too.
      i += form == 5
          ? 3
          : form == 2
          ? 5
          : 1;
      if (value == 48) background = true;
      continue;
    }
    if (value == 0) {
      background = false;
      reverse = false;
    } else if (value == 7) {
      reverse = true;
    } else if (value == 27) {
      reverse = false;
    } else if (value == 49) {
      background = false;
    } else if (value != null &&
        ((value >= 40 && value <= 47) || (value >= 100 && value <= 107))) {
      background = true;
    }
    i++;
  }
  return (background, reverse);
}
