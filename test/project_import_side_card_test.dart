// 右栏「导入项目」卡（纯展示组件）：运行中 / 完成 / 点卡片 / 收起四种。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/project_import_side_card.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

Widget _host(Widget child) => MaterialApp(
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
    body: SizedBox(
      width: 292,
      child: Align(alignment: Alignment.topCenter, child: child),
    ),
  ),
);

Widget _card({
  bool isRunning = true,
  int done = 3,
  int total = 10,
  double progress = 0.3,
  String currentItem = 'examples/travel-list',
  String summaryLine = '',
  VoidCallback? onTap,
  VoidCallback? onDismiss,
}) => ProjectImportSideCard(
  isRunning: isRunning,
  done: done,
  total: total,
  imported: 2,
  skipped: 1,
  failed: 0,
  progress: progress,
  currentItem: currentItem,
  summaryLine: summaryLine,
  onTap: onTap,
  onDismiss: onDismiss,
);

void main() {
  group('ProjectImportSideCard', () {
    testWidgets('running shows count title, thin bar and current item, no X', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_card()));
      await tester.pumpAndSettle();
      expect(find.text('Import projects 3/10'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 0.3);
      expect(bar.minHeight, 4);
      expect(find.text('examples/travel-list'), findsOneWidget);
      // 运行中不显示小叉，也没有汇总行。
      expect(find.byKey(ProjectImportSideCard.dismissKey), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('complete shows the summary line and the dismiss X', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          _card(
            isRunning: false,
            done: 10,
            currentItem: '',
            summaryLine: '2 imported, 1 skipped, 0 failed',
            onDismiss: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Import projects 10/10'), findsOneWidget);
      expect(find.text('2 imported, 1 skipped, 0 failed'), findsOneWidget);
      expect(find.byKey(ProjectImportSideCard.dismissKey), findsOneWidget);
      // 完成后不再显示当前项。
      expect(find.text('examples/travel-list'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping the card calls onTap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(_card(onTap: () => taps++)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ProjectImportSideCard.cardKey));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('dismiss X calls onDismiss without triggering card tap', (
      tester,
    ) async {
      var taps = 0;
      var dismisses = 0;
      await tester.pumpWidget(
        _host(
          _card(
            isRunning: false,
            done: 10,
            currentItem: '',
            summaryLine: '2 imported, 1 skipped, 0 failed',
            onTap: () => taps++,
            onDismiss: () => dismisses++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ProjectImportSideCard.dismissKey));
      await tester.pump();
      expect(dismisses, 1);
      expect(taps, 0);
    });
  });
}
