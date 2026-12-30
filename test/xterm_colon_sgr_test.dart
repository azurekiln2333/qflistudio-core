// Colon-form SGR truecolor parsing in vendor/xterm.
//
// Modern TUIs (AGY, Bubble Tea, Ratatui) emit ISO-8613-6 sub-parameters such
// as `ESC[38:2::r:g:bm`. Before the fix, the parser only treated `;` as a
// separator and fused the digits into one bogus integer, so `case 38`/`48`
// never matched and the screen lost all colour. These tests pin every colon
// form plus the original semicolon forms and the malformed short sequences.
//
// 本地不跑测试（brief 规定），这些用例交给云端 CI。

import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// Encodes a cursor colour the way `Cursor` stores it in a cell.
int rgbCell(int r, int g, int b) => (r << 16) | (g << 8) | b | CellColor.rgb;

int paletteCell(int index) => index | CellColor.palette;

/// Writes [escape] then one visible character, and returns the foreground and
/// background stored in that character's cell.
({int foreground, int background}) writeAndRead(String escape) {
  final terminal = Terminal(maxLines: 10);
  terminal.write(escape);
  terminal.write('X');
  final line = terminal.buffer.lines[0];
  return (
    foreground: line.getForeground(0),
    background: line.getBackground(0),
  );
}

void main() {
  group('colon SGR truecolor foreground', () {
    test('38:2::r:g:b (empty color space) sets the RGB foreground', () {
      final cell = writeAndRead('\x1b[38:2::255:128:64m');
      expect(cell.foreground, rgbCell(255, 128, 64));
    });

    test('38:2:r:g:b (no color space) sets the RGB foreground', () {
      final cell = writeAndRead('\x1b[38:2:255:128:64m');
      expect(cell.foreground, rgbCell(255, 128, 64));
    });

    test('38:2:0:r:g:b (explicit color space 0) sets the RGB foreground', () {
      final cell = writeAndRead('\x1b[38:2:0:255:128:64m');
      expect(cell.foreground, rgbCell(255, 128, 64));
    });

    test('38:5:n sets the 256-colour foreground', () {
      final cell = writeAndRead('\x1b[38:5:196m');
      expect(cell.foreground, paletteCell(196));
    });
  });

  group('colon SGR truecolor background', () {
    test('48:2::r:g:b sets the RGB background', () {
      final cell = writeAndRead('\x1b[48:2::10:20:30m');
      expect(cell.background, rgbCell(10, 20, 30));
    });

    test('48:2:r:g:b sets the RGB background', () {
      final cell = writeAndRead('\x1b[48:2:10:20:30m');
      expect(cell.background, rgbCell(10, 20, 30));
    });

    test('48:5:n sets the 256-colour background', () {
      final cell = writeAndRead('\x1b[48:5:21m');
      expect(cell.background, paletteCell(21));
    });
  });

  group('original semicolon SGR stays intact', () {
    test('38;2;r;g;b still sets the RGB foreground', () {
      final cell = writeAndRead('\x1b[38;2;1;2;3m');
      expect(cell.foreground, rgbCell(1, 2, 3));
    });

    test('38;5;n still sets the 256-colour foreground', () {
      final cell = writeAndRead('\x1b[38;5;196m');
      expect(cell.foreground, paletteCell(196));
    });

    test('48;2;r;g;b still sets the RGB background', () {
      final cell = writeAndRead('\x1b[48;2;200;201;202m');
      expect(cell.background, rgbCell(200, 201, 202));
    });

    test('a plain 16-colour sequence is unaffected', () {
      final cell = writeAndRead('\x1b[31m');
      expect(cell.foreground, 1 | CellColor.named);
    });
  });

  group('malformed short sequences do not throw', () {
    for (final escape in [
      '\x1b[38m',
      '\x1b[38:2m',
      '\x1b[38:2:m',
      '\x1b[38:5m',
      '\x1b[48m',
      '\x1b[48:2m',
      '\x1b[38;2m',
      '\x1b[38;2;1m',
      '\x1b[38;2;1;2m',
    ]) {
      test('"$escape" leaves the default colour and does not crash', () {
        final cell = writeAndRead(escape);
        // A truncated sequence must not set a colour and must not throw.
        expect(cell.foreground, 0);
        expect(cell.background, 0);
      });
    }

    test('a truncated sequence followed by a valid one still recovers', () {
      final terminal = Terminal(maxLines: 10);
      terminal.write('\x1b[38m'); // malformed: ignored
      terminal.write('\x1b[38:2::9:8:7m'); // valid: applied
      terminal.write('X');
      final line = terminal.buffer.lines[0];
      expect(line.getForeground(0), rgbCell(9, 8, 7));
    });
  });

  group('mixed attributes around colon truecolor', () {
    test('colon foreground followed by bold keeps both', () {
      final terminal = Terminal(maxLines: 10);
      terminal.write('\x1b[38:2::255:0:0m\x1b[1m');
      terminal.write('X');
      final line = terminal.buffer.lines[0];
      expect(line.getForeground(0), rgbCell(255, 0, 0));
      expect(line.getAttributes(0) & CellAttr.bold, isNot(0));
    });

    test('colon foreground and colon background in one sequence', () {
      final cell = writeAndRead('\x1b[38:2::1:2:3;48:2::4:5:6m');
      expect(cell.foreground, rgbCell(1, 2, 3));
      expect(cell.background, rgbCell(4, 5, 6));
    });
  });
}
