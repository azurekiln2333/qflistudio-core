// herdr_snapshot colon-SGR background handling.
//
// `_sgr` decides whether trailing spaces are plain grid fill (safe to cut) by
// tracking the active background colour. A colon truecolor sequence such as
// `ESC[48:2::r:g:bm` must still mark the background; otherwise the styled
// trailing fill is misread as plain padding and clipped, breaking a TUI's
// right-edge background.
//
// 本地不跑测试（brief 规定），这些用例交给云端 CI。

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_snapshot.dart';

void main() {
  group('herdrSnapshotReplay grid-padding strip', () {
    test('cuts plain trailing fill agreed on by every row', () {
      // Two rows share a grid edge of 4; both pad with plain spaces.
      final result = herdrSnapshotReplay('ab  \ncd  \n');
      expect(result, 'ab\r\ncd');
    });

    test('keeps trailing fill painted by a colon truecolor background', () {
      // The second row paints its two trailing cells with a colon truecolor
      // background; those cells are content, not grid fill.
      const painted = '\x1b[48:2::10:20:30m  \x1b[49m';
      final result = herdrSnapshotReplay('ab  \nab$painted\n');
      // The unpainted first row still defines the plain edge, but the painted
      // row's background cells must survive verbatim.
      expect(result, contains('\x1b[48:2::10:20:30m  \x1b[49m'));
    });

    test('keeps trailing fill painted by a colon 256-colour background', () {
      const painted = '\x1b[48:5:21m  \x1b[49m';
      final result = herdrSnapshotReplay('ab  \nab$painted\n');
      expect(result, contains('\x1b[48:5:21m  \x1b[49m'));
    });

    test('keeps trailing fill painted by a semicolon truecolor background', () {
      const painted = '\x1b[48;2;10;20;30m  \x1b[49m';
      final result = herdrSnapshotReplay('ab  \nab$painted\n');
      expect(result, contains('\x1b[48;2;10;20;30m  \x1b[49m'));
    });
  });
}
