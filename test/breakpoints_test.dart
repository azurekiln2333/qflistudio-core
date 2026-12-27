import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';

void main() {
  group('Breakpoints', () {
    test('sidebarPersistent stays 720', () {
      expect(Breakpoints.sidebarPersistent, 720);
    });

    test('threePane stays 1100', () {
      expect(Breakpoints.threePane, 1100);
    });

    test('sidebarExpanded is 1280', () {
      expect(Breakpoints.sidebarExpanded, 1280);
    });

    test('sidebarExpandedWidth is 208', () {
      expect(Breakpoints.sidebarExpandedWidth, 208);
    });

    test('sidebarCollapsedWidth is 64', () {
      expect(Breakpoints.sidebarCollapsedWidth, 64);
    });

    test('sideStackWidth is 292', () {
      expect(Breakpoints.sideStackWidth, 292);
    });

    test('layoutOf returns narrow below 720', () {
      expect(layoutOf(500), WorkbenchLayout.narrow);
      expect(layoutOf(719), WorkbenchLayout.narrow);
    });

    test('layoutOf returns medium between 720 and 1100', () {
      expect(layoutOf(720), WorkbenchLayout.medium);
      expect(layoutOf(1099), WorkbenchLayout.medium);
    });

    test('layoutOf returns wide at 1100 and above', () {
      expect(layoutOf(1100), WorkbenchLayout.wide);
      expect(layoutOf(1280), WorkbenchLayout.wide);
      expect(layoutOf(2000), WorkbenchLayout.wide);
    });
  });
}
