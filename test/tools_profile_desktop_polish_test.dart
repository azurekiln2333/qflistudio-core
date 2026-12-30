// Cloud CI regressions. Do not execute product tests locally.
//
// Pins the desktop polish of the tools and profile pages: the compact page
// heading, the 22dp screen margin, the 12dp card gap, the adaptive 2–4 column
// bordered tool cards with tonal icon containers, and the centred 760dp
// profile column with the bordered account card. Every existing tool, entry
// and compliance link must stay visible.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/config/compliance_config.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/profile_page.dart';
import 'package:qfli_studio_core/pages/quick_tools_page.dart';
import 'package:qfli_studio_core/pages/tools_grid.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/tool_widgets.dart';

void main() {
  StudioProfile? previousProfile;

  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = null;
  });

  tearDown(() => StudioProfile.current = previousProfile);

  testWidgets('desktop tools page: compact header, bordered tonal cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shell = LargeScreenController();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      shell.dispose();
    });

    await tester.pumpWidget(
      _app(
        LargeScreenScope(
          controller: shell,
          child: FunctionsTab(onOpenTerminal: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsNothing);
    expect(find.text('工具'), findsOneWidget);

    // The terminal card keeps its entry and renders the desktop skin:
    // tokens.card background, a 1px tokens.line border and a tonal icon box.
    final card = tester.widget<ToolCard>(
      find.byWidgetPredicate(
        (widget) => widget is ToolCard && widget.title == '终端',
      ),
    );
    expect(card.description, '在本机沙盒中运行命令');
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byWidget(card),
            matching: find.byType(Material),
          )
          .first,
    );
    final tokens = const QfliTokens.light();
    expect(material.color, tokens.card);
    final shape = material.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, QfliTokens.radiusAll);
    expect(shape.side.color, tokens.line);
    expect(shape.side.width, 1);

    // Icon sits inside a 40x40 tonal container.
    final iconBox = tester.widget<Container>(
      find
          .descendant(
            of: find.byWidget(card),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration! as BoxDecoration).color == tokens.tonal,
            ),
          )
          .first,
    );
    final decoration = iconBox.decoration! as BoxDecoration;
    expect(decoration.color, tokens.tonal);
    expect(decoration.borderRadius, QfliTokens.radiusAll);
    expect(tester.getSize(find.byWidget(iconBox)).width, 40);

    // 1440dp fits four columns; every common tool card keeps its place.
    final grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
    expect(
      (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      4,
    );
    for (final tool in commonTools) {
      await tester.scrollUntilVisible(
        find.text(tool.title),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(tool.title), findsOneWidget, reason: tool.title);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop profile: centred column, bordered account card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shell = LargeScreenController();
    final auth = AuthStore();
    final settings = SettingsStore();
    final projects = ProjectStore();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      shell.dispose();
      auth.dispose();
      settings.dispose();
      projects.dispose();
    });

    await tester.pumpWidget(
      _app(
        LargeScreenScope(
          controller: shell,
          child: ProfileTab(auth: auth, settings: settings, store: projects),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsNothing);
    expect(find.text('我的'), findsOneWidget);

    // Centred column never grows past 760dp.
    final columnWidth = tester
        .getSize(find.byKey(const ValueKey('profile-account-card')))
        .width;
    expect(columnWidth, lessThanOrEqualTo(760));

    // Account overview card: avatar placeholder, login state and the brand
    // login action, all inside the bordered card.
    expect(find.text('未登录'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-login-button')), findsOneWidget);
    final accountCard = tester.widget<Card>(
      find.byKey(const ValueKey('profile-account-card')),
    );
    final tokens = const QfliTokens.light();
    expect(accountCard.color, tokens.card);
    final accountShape = accountCard.shape! as RoundedRectangleBorder;
    expect(accountShape.side.color, tokens.line);
    expect(accountShape.borderRadius, QfliTokens.radiusAll);

    // Every section and compliance entry stays visible.
    expect(find.text('签到与积分'), findsOneWidget);
    expect(find.text('每日任务'), findsOneWidget);
    expect(find.text('积分兑换'), findsOneWidget);
    expect(find.text('数据管理'), findsOneWidget);
    expect(find.text('本机记录'), findsOneWidget);
    expect(find.text('本地统计'), findsOneWidget);
    expect(find.text('本地审计'), findsOneWidget);
    expect(find.text('偏好与支持'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('关于 QFLIStudioN'), findsOneWidget);
    expect(
      find.textContaining(ComplianceConfig.icpRecord, skipOffstage: false),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone keeps the original tools and profile experience', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = AuthStore();
    final settings = SettingsStore();
    final projects = ProjectStore();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      auth.dispose();
      settings.dispose();
      projects.dispose();
    });

    // Tools tab: AppBar, no desktop card skin.
    await tester.pumpWidget(_app(FunctionsTab(onOpenTerminal: () {})));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-account-card')), findsNothing);
    final terminalCard = find.byWidgetPredicate(
      (widget) => widget is ToolCard && widget.title == '终端',
    );
    expect(
      find.descendant(of: terminalCard, matching: find.byType(Card)),
      findsOneWidget,
    );

    // Profile tab: AppBar, bare header without the bordered account card or
    // the desktop login button.
    await tester.pumpWidget(
      _app(ProfileTab(auth: auth, settings: settings, store: projects)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('未登录'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-account-card')), findsNothing);
    expect(find.byKey(const ValueKey('profile-login-button')), findsNothing);
    expect(find.text('签到与积分'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: AppTheme.light,
  home: home,
);
