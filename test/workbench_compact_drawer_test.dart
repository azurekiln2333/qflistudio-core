import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

Widget _host(
  Widget child, {
  Size size = const Size(1200, 800),
}) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  group('four-tier layout', () {
    for (final (width, label) in [
      (1400.0, 'wide (>=1280)'),
      (1200.0, 'medium (1100-1280)'),
      (900.0, 'narrow (720-1100)'),
      (500.0, 'compact (<720)'),
    ]) {
      testWidgets('layoutOf classifies $label', (tester) async {
        final layout = layoutOf(width);
        if (width >= Breakpoints.threePane) {
          expect(layout, WorkbenchLayout.wide);
        } else if (width >= Breakpoints.sidebarPersistent) {
          expect(layout, WorkbenchLayout.medium);
        } else {
          expect(layout, WorkbenchLayout.narrow);
        }
      });

      testWidgets('railWidthOf gives correct rail width for $label', (
        tester,
      ) async {
        final railWidth = railWidthOf(width);
        if (width < Breakpoints.sidebarPersistent) {
          expect(railWidth, 0);
        } else if (width < Breakpoints.threePane) {
          expect(railWidth, Breakpoints.sidebarCollapsedWidth);
        } else {
          expect(railWidth, Breakpoints.sidebarExpandedWidth);
        }
      });
    }

    testWidgets('sideStackAlwaysVisible only at wide', (tester) async {
      expect(sideStackAlwaysVisible(1400), isTrue);
      expect(sideStackAlwaysVisible(1280), isTrue);
      expect(sideStackAlwaysVisible(1279), isFalse);
      expect(sideStackAlwaysVisible(1100), isFalse);
      expect(sideStackAlwaysVisible(720), isFalse);
      expect(sideStackAlwaysVisible(500), isFalse);
    });

    testWidgets('SideStack visible at wide renders 292 panel', (tester) async {
      await tester.pumpWidget(
        _host(
          SideStack(visible: sideStackAlwaysVisible(1400), onToggle: () {}),
          size: const Size(1400, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.stackKey), findsOneWidget);
      expect(tester.getSize(find.byKey(SideStack.stackKey)).width, 292);
      expect(find.byKey(SideStack.toggleKey), findsNothing);
    });

    testWidgets('SideStack hidden at medium shows toggle button', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          SideStack(visible: sideStackAlwaysVisible(1200), onToggle: () {}),
          size: const Size(1200, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(SideStack.stackKey), findsNothing);
      expect(find.byKey(SideStack.toggleKey), findsOneWidget);
    });
  });

  group('compact drawer (below 720)', () {
    /// 真实 WorkbenchActivityRail + LargeScreenScope 的 compact 抽屉宿主。
    ///
    /// 模拟 large_screen_workbench.dart 的 compact 布局：rail 隐藏（宽度 0），
    /// 侧栏是浮层（Positioned 的 Offstage），点 scrim 关闭。
    Widget drawerHost(LargeScreenController controller) => _host(
      LargeScreenScope(
        controller: controller,
        formFactor: AppFormFactor.desktop,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < Breakpoints.sidebarPersistent;
            controller.setCompact(compact);
            final sideShown = controller.sidebarVisible;
            return Stack(
              children: [
                // Center content.
                const Positioned.fill(
                  child: ColoredBox(color: Colors.white),
                ),
                // Scrim when sidebar is visible in compact mode.
                if (compact && sideShown)
                  Positioned.fill(
                    key: const ValueKey('workbench-scrim'),
                    child: GestureDetector(
                      onTap: controller.closeCompactSidebar,
                      child: ColoredBox(
                        color: Theme.of(
                          context,
                        ).colorScheme.scrim.withValues(alpha: 0.25),
                      ),
                    ),
                  ),
                // Sidebar overlay.
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: sideShown ? controller.sidebarWidth : 0,
                  child: Offstage(
                    offstage: !sideShown,
                    child: Material(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerLow,
                      child: const Center(child: Text('Sidebar')),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      size: const Size(500, 800),
    );

    testWidgets('opens with sidebar visible by default', (tester) async {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(drawerHost(controller));
      await tester.pump();
      expect(controller.sidebarVisible, isTrue);
      expect(controller.compact, isTrue);
      expect(find.byKey(const ValueKey('workbench-scrim')), findsOneWidget);
      expect(find.text('Sidebar'), findsOneWidget);
    });

    testWidgets('selecting the same segment collapses the drawer', (
      tester,
    ) async {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(drawerHost(controller));
      await tester.pump();
      expect(controller.sidebarVisible, isTrue);
      expect(controller.activity, WorkbenchActivity.explorer);
      // Select the same activity (explorer) with toggle: collapses the drawer.
      controller.select(WorkbenchActivity.explorer);
      await tester.pump();
      expect(controller.sidebarVisible, isFalse);
      expect(find.byKey(const ValueKey('workbench-scrim')), findsNothing);
      expect(find.text('Sidebar'), findsNothing);
      // Selected state is preserved.
      expect(controller.activity, WorkbenchActivity.explorer);
    });

    testWidgets('selecting a different segment keeps the drawer open', (
      tester,
    ) async {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(drawerHost(controller));
      await tester.pump();
      expect(controller.sidebarVisible, isTrue);
      // Select a different activity (agents): drawer stays open.
      controller.select(WorkbenchActivity.agents);
      await tester.pump();
      expect(controller.sidebarVisible, isTrue);
      expect(controller.activity, WorkbenchActivity.agents);
      expect(find.byKey(const ValueKey('workbench-scrim')), findsOneWidget);
    });

    testWidgets('tapping the scrim closes the drawer', (tester) async {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(drawerHost(controller));
      await tester.pump();
      expect(controller.sidebarVisible, isTrue);
      await tester.tap(find.byKey(const ValueKey('workbench-scrim')));
      await tester.pump();
      expect(controller.sidebarVisible, isFalse);
      expect(find.byKey(const ValueKey('workbench-scrim')), findsNothing);
      expect(find.text('Sidebar'), findsNothing);
    });

    testWidgets('scrim only appears in compact mode', (tester) async {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          LargeScreenScope(
            controller: controller,
            formFactor: AppFormFactor.desktop,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact =
                    constraints.maxWidth < Breakpoints.sidebarPersistent;
                controller.setCompact(compact);
                return Stack(
                  children: [
                    const Positioned.fill(child: ColoredBox(color: Colors.white)),
                    if (compact && controller.sidebarVisible)
                      Positioned.fill(
                        key: const ValueKey('workbench-scrim'),
                        child: ColoredBox(
                          color: Theme.of(
                            context,
                          ).colorScheme.scrim.withValues(alpha: 0.25),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          size: const Size(1200, 800),
        ),
      );
      await tester.pump();
      expect(controller.compact, isFalse);
      expect(find.byKey(const ValueKey('workbench-scrim')), findsNothing);
    });

    testWidgets('rail is hidden below 720', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            width: railWidthOf(500),
          ),
          size: const Size(500, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(WorkbenchActivityRail)).width,
        0,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('rail shows expanded width at 1280+', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            width: railWidthOf(1400),
          ),
          size: const Size(1400, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(WorkbenchActivityRail)).width,
        Breakpoints.sidebarExpandedWidth,
      );
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.labelType, NavigationRailLabelType.all);
    });

    testWidgets('rail shows collapsed width at 720-1100', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            width: railWidthOf(900),
          ),
          size: const Size(900, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(WorkbenchActivityRail)).width,
        Breakpoints.sidebarCollapsedWidth,
      );
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.labelType, NavigationRailLabelType.none);
    });
  });

  group('keyboard accessibility', () {
    testWidgets('Ctrl K toggles the command bar', (tester) async {
      await tester.pumpWidget(_host(const _CommandBarShortcutHost()));
      await tester.pump();
      expect(find.byKey(CommandBar.barKey), findsNothing);
      // Ctrl K opens the bar.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.byKey(CommandBar.barKey), findsOneWidget);
      // Escape closes it (the field has focus while open).
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(CommandBar.barKey), findsNothing);
      // Ctrl K opens it again.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.byKey(CommandBar.barKey), findsOneWidget);
    });
  });

  group('touch accessibility', () {
    testWidgets('rail destinations meet 48dp touch target', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkbenchActivityRail(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            width: WorkbenchActivityRail.collapsedWidth,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final activity in WorkbenchActivityRail.primary) {
        final key = WorkbenchActivityRail.activityKey(activity);
        expect(find.byKey(key), findsWidgets);
      }
      expect(
        tester.getSize(
          find.byKey(WorkbenchActivityRail.avatarKey),
        ).height,
        WorkbenchActivityRail.touchTarget,
      );
    });

    testWidgets('SideStack toggle button is tappable', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(
        _host(SideStack(visible: false, onToggle: () => toggled++)),
      );
      await tester.pumpAndSettle();
      final toggle = find.byKey(SideStack.toggleKey);
      expect(toggle, findsOneWidget);
      await tester.tap(toggle);
      expect(toggled, 1);
    });
  });
}

class _ToggleCommandBarIntent extends Intent {
  const _ToggleCommandBarIntent();
}

/// 测试宿主：Ctrl K 快捷键开关 CommandBar。
class _CommandBarShortcutHost extends StatefulWidget {
  const _CommandBarShortcutHost();

  @override
  State<_CommandBarShortcutHost> createState() =>
      _CommandBarShortcutHostState();
}

class _CommandBarShortcutHostState extends State<_CommandBarShortcutHost> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: {
      const SingleActivator(LogicalKeyboardKey.keyK, control: true):
          const _ToggleCommandBarIntent(),
    },
    child: Actions(
      actions: {
        _ToggleCommandBarIntent: CallbackAction<_ToggleCommandBarIntent>(
          onInvoke: (_) {
            setState(() => _visible = !_visible);
            return null;
          },
        ),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            if (_visible)
              CommandBar(
                visible: true,
                onClose: () => setState(() => _visible = false),
              ),
          ],
        ),
      ),
    ),
  );
}
