import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';

void main() {
  group('railWidthOf boundaries', () {
    for (final width in [599.0, 600.0, 719.0]) {
      test('rail is 0 at $width (drawer mode)', () {
        expect(railWidthOf(width), 0);
      });
    }

    for (final width in [720.0, 839.0, 840.0, 1099.0]) {
      test('rail is 64 at $width (collapsed)', () {
        expect(railWidthOf(width), 64);
      });
    }

    for (final width in [1100.0, 1199.0, 1200.0, 1279.0, 1280.0, 1400.0]) {
      test('rail is 208 at $width (expanded)', () {
        expect(railWidthOf(width), 208);
      });
    }
  });

  group('sideStackAlwaysVisible boundaries', () {
    for (final width in [599.0, 600.0, 719.0, 720.0, 839.0, 840.0, 1099.0, 1100.0, 1199.0, 1200.0, 1279.0]) {
      test('SideStack is not always visible at $width', () {
        expect(sideStackAlwaysVisible(width), isFalse);
      });
    }

    for (final width in [1280.0, 1400.0, 2000.0]) {
      test('SideStack is always visible at $width', () {
        expect(sideStackAlwaysVisible(width), isTrue);
      });
    }
  });

  group('layoutOf boundaries', () {
    test('narrow below 720', () {
      expect(layoutOf(599), WorkbenchLayout.narrow);
      expect(layoutOf(600), WorkbenchLayout.narrow);
      expect(layoutOf(719), WorkbenchLayout.narrow);
    });

    test('medium between 720 and 1100', () {
      expect(layoutOf(720), WorkbenchLayout.medium);
      expect(layoutOf(839), WorkbenchLayout.medium);
      expect(layoutOf(840), WorkbenchLayout.medium);
      expect(layoutOf(1099), WorkbenchLayout.medium);
    });

    test('wide at 1100 and above', () {
      expect(layoutOf(1100), WorkbenchLayout.wide);
      expect(layoutOf(1199), WorkbenchLayout.wide);
      expect(layoutOf(1200), WorkbenchLayout.wide);
      expect(layoutOf(1279), WorkbenchLayout.wide);
      expect(layoutOf(1280), WorkbenchLayout.wide);
    });
  });
}
