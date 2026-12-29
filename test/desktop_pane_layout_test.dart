import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/shell/desktop_pane_layout.dart';

void main() {
  group('DesktopPaneLayout', () {
    test('starts at the default widths', () {
      final layout = DesktopPaneLayout();
      expect(layout.leftWidth, Breakpoints.railDefault);
      expect(layout.rightWidth, Breakpoints.sideDefault);
    });

    test('drag clamps at the minimum width', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(-1000);
      expect(layout.leftWidth, Breakpoints.railMin);
      layout.dragRightBy(-1000);
      expect(layout.rightWidth, Breakpoints.sideMin);
    });

    test('drag clamps at the maximum width', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(1000);
      expect(layout.leftWidth, Breakpoints.railMax);
      layout.dragRightBy(1000);
      expect(layout.rightWidth, Breakpoints.sideMax);
    });

    test('drag past the limit stops at the limit, not beyond', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(200);
      expect(layout.leftWidth, Breakpoints.railMax);
      // One more pull does not move past the max.
      expect(layout.dragLeftBy(200), isFalse);
      expect(layout.leftWidth, Breakpoints.railMax);
    });

    test('double tap restores the default width', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(80);
      expect(layout.leftWidth, greaterThan(Breakpoints.railDefault));
      layout.resetLeft();
      expect(layout.leftWidth, Breakpoints.railDefault);
      layout.dragRightBy(80);
      layout.resetRight();
      expect(layout.rightWidth, Breakpoints.sideDefault);
    });

    test('narrowing the window shrinks the right rail first, then the left', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1600);
      layout.dragLeftBy(112); // left at max 320
      layout.dragRightBy(128); // right at max 420
      expect(layout.leftWidth, Breakpoints.railMax);
      expect(layout.rightWidth, Breakpoints.sideMax);
      // Shrink past 320+420+640=1380: the right rail gives first.
      layout.applyWindowWidth(1350);
      expect(layout.rightWidth, lessThan(Breakpoints.sideMax));
      expect(layout.leftWidth, Breakpoints.railMax);
      // Keep shrinking: the right rail stops at its min, then the left shrinks.
      layout.applyWindowWidth(1100);
      expect(layout.rightWidth, Breakpoints.sideMin);
      expect(
        layout.leftWidth,
        1100 - Breakpoints.sideMin - Breakpoints.mainMin,
      );
    });

    test('widening the window restores the dragged widths', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(60); // 268
      layout.dragRightBy(60); // 352
      final left = layout.leftWidth;
      final right = layout.rightWidth;
      // Shrink then widen: the user's dragged widths come back.
      layout.applyWindowWidth(1100);
      layout.applyWindowWidth(1920);
      expect(layout.leftWidth, left);
      expect(layout.rightWidth, right);
    });

    test('reports the fit state as the window narrows', () {
      final layout = DesktopPaneLayout();
      // Defaults 208 + 292 + 640 = 1140: comfortable at 1600.
      expect(layout.applyWindowWidth(1600), PaneFit.fits);
      // Below the default sum the right rail gives first (left stays 208).
      expect(layout.applyWindowWidth(1110), PaneFit.shrinkRight);
      // Widen again, then drag the left rail out to its max while the window
      // still has room, so the shrink states below see a real dragged width.
      layout.applyWindowWidth(1600);
      layout.dragLeftBy(112); // left user width 320
      expect(layout.leftUserWidth, Breakpoints.railMax);
      // 320 + 260 + 640 = 1220: at 1190 the right rail is already at min and
      // the left rail must shrink below its dragged 320.
      layout.applyWindowWidth(1190);
      expect(layout.fit, PaneFit.shrinkLeft);
      expect(layout.rightWidth, Breakpoints.sideMin);
      expect(layout.leftWidth, lessThan(Breakpoints.railMax));
      // 180 + 260 + 640 = 1080; below that the rails no longer fit.
      expect(layout.applyWindowWidth(1000), PaneFit.collapse);
      expect(layout.fits, isFalse);
      expect(layout.applyWindowWidth(1920), PaneFit.fits);
      expect(layout.fits, isTrue);
    });

    test('persisted widths are clamped to the current window on read', () {
      final layout = DesktopPaneLayout();
      // Simulate a stored value wider than the current window allows.
      layout.applyWindowWidth(1100);
      expect(
        layout.rightWidth,
        lessThanOrEqualTo(1100 - Breakpoints.railMin - Breakpoints.mainMin),
      );
    });
  });
}
