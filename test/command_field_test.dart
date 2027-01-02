import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/shell/command_field.dart';
import 'package:qfli_studio_core/shell/window_title_bar.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_popup_glass.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';

Widget _host(Widget child, {Size size = const Size(1200, 800)}) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(AppTheme.light, formFactor: AppFormFactor.desktop),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(size: size),
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  group('CommandField', () {
    List<Project> projects() => [
      Project.create(name: 'alpha-app', path: '/work/alpha-app'),
      Project.create(name: 'beta-site', path: '/work/beta-site'),
    ];

    List<CommandBarAction> actions(Map<String, int> runs) => [
      CommandBarAction(
        id: 'create',
        icon: MaterialSymbols.add,
        label: 'New project',
        onRun: () => runs['create'] = (runs['create'] ?? 0) + 1,
      ),
      CommandBarAction(
        id: 'settings',
        icon: MaterialSymbols.settings,
        label: 'Settings',
        onRun: () => runs['settings'] = (runs['settings'] ?? 0) + 1,
      ),
    ];

    testWidgets('is always visible with the placeholder', (tester) async {
      await tester.pumpWidget(_host(const CommandField()));
      await tester.pumpAndSettle();
      expect(find.byKey(CommandField.fieldKey), findsOneWidget);
      expect(
        find.text('Find a project, or say something to do'),
        findsOneWidget,
      );
    });

    testWidgets('no overlay until focused', (tester) async {
      final runs = <String, int>{};
      await tester.pumpWidget(_host(CommandField(actions: actions(runs))));
      await tester.pumpAndSettle();
      expect(find.byKey(CommandField.overlayKey), findsNothing);
    });

    testWidgets('focusing lists the actions', (tester) async {
      final runs = <String, int>{};
      await tester.pumpWidget(_host(CommandField(actions: actions(runs))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CommandField.fieldKey));
      await tester.pump();
      expect(find.byKey(CommandField.overlayKey), findsOneWidget);
      expect(find.text('New project'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('typing matches projects before actions', (tester) async {
      final runs = <String, int>{};
      Project? opened;
      await tester.pumpWidget(
        _host(
          CommandField(
            projects: projects(),
            onOpenProject: (project) => opened = project,
            actions: actions(runs),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandField.fieldKey), 'beta');
      await tester.pump();
      expect(find.text('beta-site'), findsOneWidget);
      expect(find.text('alpha-app'), findsNothing);
      // Enter opens the highlighted project.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(opened?.name, 'beta-site');
      // After running an entry the field clears and the overlay closes.
      expect(find.byKey(CommandField.overlayKey), findsNothing);
    });

    testWidgets('enter on an action runs it and dismisses', (tester) async {
      final runs = <String, int>{};
      await tester.pumpWidget(_host(CommandField(actions: actions(runs))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CommandField.fieldKey));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(runs['settings'], 1);
      expect(find.byKey(CommandField.overlayKey), findsNothing);
    });

    testWidgets('escape clears the text and unfocuses', (tester) async {
      final runs = <String, int>{};
      // 带上项目 fixture：结果列表空时浮层不展示，'alpha' 要命中
      // 'alpha-app' 才能先把浮层打开。
      await tester.pumpWidget(
        _host(CommandField(projects: projects(), actions: actions(runs))),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandField.fieldKey), 'alpha');
      await tester.pump();
      expect(find.byKey(CommandField.overlayKey), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(CommandField.overlayKey), findsNothing);
      final field = tester.widget<TextField>(find.byKey(CommandField.fieldKey));
      expect(field.controller?.text, isEmpty);
      expect(field.focusNode?.hasFocus, isFalse);
    });

    testWidgets('with no match enter falls back to onSubmit', (tester) async {
      String? submitted;
      await tester.pumpWidget(
        _host(
          CommandField(
            projects: projects(),
            onOpenProject: (_) {},
            onSubmit: (value) => submitted = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandField.fieldKey), 'zzz-nomatch');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(submitted, 'zzz-nomatch');
    });

    testWidgets(
      'uses the 8 radius and no gradient',
      (tester) async {
        final runs = <String, int>{};
        await tester.pumpWidget(_host(CommandField(actions: actions(runs))));
        await tester.pumpAndSettle();
        // 点字段聚焦打开浮层（与「focusing lists the actions」同路径；
        // 结果列表为空时浮层不展示，所以必须靠聚焦而不是输入字符）。
        await tester.tap(find.byKey(CommandField.fieldKey));
        await tester.pumpAndSettle();
        expect(find.byKey(CommandField.overlayKey), findsOneWidget);
        // 桌面浮层的底色/描边/圆角由 QfliPopupGlass 统一给。
        expect(find.byType(QfliPopupGlass), findsOneWidget);
        final glass = tester.widget<QfliPopupGlass>(
          find.byType(QfliPopupGlass),
        );
        expect(glass.borderRadius, QfliTokens.radiusAll);
        final box = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: find.byType(QfliPopupGlass),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final decoration = box.decoration as BoxDecoration;
        expect(decoration.gradient, isNull);
        expect(decoration.borderRadius, QfliTokens.radiusAll);
        // 「降低透明度」探针有超时计时器，等它走完再收尾。
        await tester.pump(const Duration(seconds: 5));
      },
      // flutter_tester 上 Platform.is* 不等于目标平台：声明桌面平台让浮层
      // 走 QfliPopupGlass 分支。
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'hovering keeps dropdown open and updates highlight, clicking runs action',
      (tester) async {
        final runs = <String, int>{};
        await tester.pumpWidget(_host(CommandField(actions: actions(runs))));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(CommandField.fieldKey));
        await tester.pumpAndSettle();
        expect(find.byKey(CommandField.overlayKey), findsOneWidget);

        final secondItem = find.byKey(const ValueKey('command-field-result-1'));
        expect(secondItem, findsOneWidget);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);

        // Moving the mouse onto the dropdown item must keep the overlay open
        // and highlight the hovered item.
        await mouse.moveTo(tester.getCenter(secondItem));
        await tester.pumpAndSettle();
        expect(find.byKey(CommandField.overlayKey), findsOneWidget);

        final container = tester.widget<AnimatedContainer>(
          find.descendant(
            of: secondItem,
            matching: find.byType(AnimatedContainer),
          ),
        );
        final decoration = container.decoration as BoxDecoration;
        expect(decoration.color, isNot(Colors.transparent));

        // Clicking the hovered item must execute its action and dismiss.
        await mouse.down(tester.getCenter(secondItem));
        await tester.pump();
        expect(find.byKey(CommandField.overlayKey), findsOneWidget);
        await mouse.up();
        await tester.pumpAndSettle();

        expect(runs['settings'], 1);
        expect(find.byKey(CommandField.overlayKey), findsNothing);
        await tester.pump(const Duration(seconds: 5));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'clicking a matched project in WindowTitleBar opens it reliably',
      (tester) async {
        Project? opened;
        final runs = <String, int>{};
        await tester.pumpWidget(
          _host(
            Column(
              children: [
                WindowTitleBar(
                  center: CommandField(
                    projects: projects(),
                    actions: actions(runs),
                    onOpenProject: (project) => opened = project,
                  ),
                ),
                const Expanded(child: SizedBox.expand()),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(CommandField.fieldKey));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandField.fieldKey), 'beta');
        await tester.pumpAndSettle();

        final result = find.byKey(const ValueKey('command-field-result-0'));
        expect(result, findsOneWidget);

        await tester.tap(result);
        await tester.pumpAndSettle();

        expect(opened?.name, 'beta-site');
        expect(find.byKey(CommandField.overlayKey), findsNothing);
        await tester.pump(const Duration(seconds: 5));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('tapping outside dismisses empty focused dropdown', (
      tester,
    ) async {
      final runs = <String, int>{};
      await tester.pumpWidget(
        _host(
          Align(
            alignment: Alignment.topCenter,
            child: CommandField(actions: actions(runs)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(CommandField.fieldKey));
      await tester.pumpAndSettle();
      expect(find.byKey(CommandField.overlayKey), findsOneWidget);

      await tester.tapAt(const Offset(10, 500));
      await tester.pumpAndSettle();
      expect(find.byKey(CommandField.overlayKey), findsNothing);
    });
  });
}
