import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/shell/desktop_pane_layout.dart';

void main() {
  group('DesktopPaneLayout', () {
    test('starts at the default widths', () {
      final layout = DesktopPaneLayout();
      expect(layout.leftWidth, Breakpoints.sidebarDefaultWidth);
      expect(layout.rightWidth, Breakpoints.sideStackDefaultWidth);
    });

    test('drag clamps at the minimum width', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(-1000);
      expect(layout.leftWidth, Breakpoints.sidebarMinWidth);
      layout.dragRightBy(-1000);
      expect(layout.rightWidth, Breakpoints.sideStackMinWidth);
    });

    test('drag clamps at the maximum width', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(1000);
      expect(layout.leftWidth, Breakpoints.sidebarMaxWidth);
      layout.dragRightBy(1000);
      expect(layout.rightWidth, Breakpoints.sideStackMaxWidth);
    });

    test('drag past the limit stops at the limit, not beyond', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(200);
      expect(layout.leftWidth, Breakpoints.sidebarMaxWidth);
      // One more pull does not move past the max.
      expect(layout.dragLeftBy(200), isFalse);
      expect(layout.leftWidth, Breakpoints.sidebarMaxWidth);
    });

    test('double tap restores the default width', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1920);
      layout.dragLeftBy(80);
      expect(layout.leftWidth, greaterThan(Breakpoints.sidebarDefaultWidth));
      layout.resetLeft();
      expect(layout.leftWidth, Breakpoints.sidebarDefaultWidth);
      layout.dragRightBy(80);
      layout.resetRight();
      expect(layout.rightWidth, Breakpoints.sideStackDefaultWidth);
    });

    test('narrowing the window shrinks the right rail first, then the left', () {
      final layout = DesktopPaneLayout()..applyWindowWidth(1600);
      layout.dragLeftBy(112); // left at max 320
      layout.dragRightBy(128); // right at max 420
      expect(layout.leftWidth, Breakpoints.sidebarMaxWidth);
      expect(layout.rightWidth, Breakpoints.sideStackMaxWidth);
      // Shrink past 320+420+640=1380: the right rail gives first.
      layout.applyWindowWidth(1350);
      expect(layout.rightWidth, lessThan(Breakpoints.sideStackMaxWidth));
      expect(layout.leftWidth, Breakpoints.sidebarMaxWidth);
      // Keep shrinking: the right rail stops at its min, then the left shrinks.
      layout.applyWindowWidth(1100);
      expect(layout.rightWidth, Breakpoints.sideStackMinWidth);
      expect(
        layout.leftWidth,
        1100 - Breakpoints.sideStackMinWidth - Breakpoints.centerMinWidth,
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
      // Right at min 260, the left shrinks below its dragged width.
      layout.dragLeftBy(112); // left user width 320
      layout.applyWindowWidth(1090);
      expect(layout.fit, PaneFit.shrinkLeft);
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
        lessThanOrEqual(
          1100 - Breakpoints.sidebarMinWidth - Breakpoints.centerMinWidth,
        ),
      );
    });
  });
}
