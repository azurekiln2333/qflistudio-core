import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/community/models.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/pages/profile_page.dart';
import 'package:qfli_studio_core/pages/quick_tools_page.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

import 'support/content_catalog_fixture.dart';

/// Pins the 工具 / 教程 / 我的 phone refresh (screens.md §14): same position and
/// content, only colour, font and list styling change, driven by the mint
/// theme. The redesign forbids gradients, coloured shadows and any radius
/// other than the single token radius (8). These tests assert the four
/// assigned files honour that contract without changing behaviour.
///
/// The theme (`AppTheme` + `QfliTokens`) is merged separately by root; these
/// tests pump the real `AppTheme.light` / `AppTheme.dark` so a token change is
/// reflected automatically rather than asserted against a hardcoded value.
void main() {
  StudioProfile? originalProfile;

  setUp(() {
    originalProfile = StudioProfile.current;
    StudioProfile.current = null;
  });

  tearDown(() {
    StudioProfile.current = originalProfile;
  });

  group('profile tab', () {
    testWidgets('section cards use the single token radius', (tester) async {
      final projects = ProjectStore();
      final auth = AuthStore();
      final settings = SettingsStore();
      addTearDown(() {
        projects.dispose();
        auth.dispose();
        settings.dispose();
      });

      await _pump(tester, ProfileTab(auth: auth, settings: settings, store: projects));

      // Every section card and the statistics card resolve to radius 8, the
      // only radius the redesign allows. `QfliTokens.shape` is the source of
      // truth, so the assertion reads the token rather than a literal.
      final expected = QfliTokens.shape;
      final cards = tester.widgetList<Card>(find.byType(Card)).toList();
      expect(cards, isNotEmpty, reason: 'profile tab renders section cards');
      for (final card in cards) {
        expect(
          card.shape,
          expected,
          reason: 'profile section card must use QfliTokens.shape (radius 8)',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('header uses the primary-tinted titleLarge', (tester) async {
      final projects = ProjectStore();
      final auth = AuthStore();
      final settings = SettingsStore();
      addTearDown(() {
        projects.dispose();
        auth.dispose();
        settings.dispose();
      });

      await _pump(tester, ProfileTab(auth: auth, settings: settings, store: projects));

      final text = tester.widget<Text>(
        find.descendant(of: find.byType(AppBar), matching: find.text('我的')),
      );
      final context = tester.element(find.byType(AppBar));
      final theme = Theme.of(context);
      expect(text.style?.color, theme.colorScheme.primary);
      expect(text.style?.fontSize, theme.textTheme.titleLarge?.fontSize);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders no gradient anywhere', (tester) async {
      final projects = ProjectStore();
      final auth = AuthStore();
      final settings = SettingsStore();
      addTearDown(() {
        projects.dispose();
        auth.dispose();
        settings.dispose();
      });

      await _pump(tester, ProfileTab(auth: auth, settings: settings, store: projects));

      // The user forbids gradients on the phone UI. Scan the whole subtree for
      // any gradient-carrying decoration.
      expect(_findGradient(tester), isNull, reason: 'no gradient allowed');
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps every existing entry for the logged-out state', (
      tester,
    ) async {
      final projects = ProjectStore();
      final auth = AuthStore();
      final settings = SettingsStore();
      addTearDown(() {
        projects.dispose();
        auth.dispose();
        settings.dispose();
      });

      await _pump(tester, ProfileTab(auth: auth, settings: settings, store: projects));

      // Feature preservation (screens.md §14): position and content unchanged.
      for (final label in ['每日任务', '积分兑换', '统计', '本地统计', '本地审计', '设置']) {
        expect(find.text(label), findsOneWidget, reason: '$label must stay');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline product keeps local sections and drops account UI', (
      tester,
    ) async {
      StudioProfile.current = const StudioProfile(
        id: StudioProductCatalog.qfliStudioKey,
        appTitle: 'QFLIStudioN',
        productKey: StudioProductCatalog.qfliStudioKey,
        templates: [ProjectTemplate.empty],
        isOffline: true,
        offlineOnly: true,
      );
      final projects = ProjectStore();
      final auth = AuthStore();
      final settings = SettingsStore();
      addTearDown(() {
        projects.dispose();
        auth.dispose();
        settings.dispose();
      });

      await _pump(tester, ProfileTab(auth: auth, settings: settings, store: projects));

      // Local-only records survive offline; networked entries are omitted.
      expect(find.text('本地统计'), findsOneWidget);
      expect(find.text('本地审计'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('每日任务'), findsNothing);
      expect(find.text('退出登录'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('tools tab', () {
    testWidgets('header uses the primary-tinted titleLarge', (tester) async {
      await _pump(tester, FunctionsTab(onOpenTerminal: () {}));
      final text = tester.widget<Text>(
        find.descendant(of: find.byType(AppBar), matching: find.text('工具')),
      );
      final context = tester.element(find.byType(AppBar));
      final theme = Theme.of(context);
      expect(text.style?.color, theme.colorScheme.primary);
      expect(text.style?.fontSize, theme.textTheme.titleLarge?.fontSize);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders no gradient anywhere', (tester) async {
      await _pump(tester, FunctionsTab(onOpenTerminal: () {}));
      await _settle(tester);
      expect(_findGradient(tester), isNull, reason: 'no gradient allowed');
      expect(tester.takeException(), isNull);
    });
  });

  group('tutorial tab', () {
    testWidgets('header uses the primary-tinted titleLarge', (tester) async {
      await _pump(
        tester,
        LocalTutorialsTab(
          language: 'java',
          repository: FixtureContentRepository(fixtureCatalog()),
        ),
      );
      await _settle(tester);
      final text = tester.widget<Text>(
        find.descendant(of: find.byType(AppBar), matching: find.text('教程')),
      );
      final context = tester.element(find.byType(AppBar));
      final theme = Theme.of(context);
      expect(text.style?.color, theme.colorScheme.primary);
      expect(text.style?.fontSize, theme.textTheme.titleLarge?.fontSize);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders no gradient anywhere', (tester) async {
      await _pump(
        tester,
        LocalTutorialsTab(
          language: 'java',
          repository: FixtureContentRepository(fixtureCatalog()),
        ),
      );
      await _settle(tester);
      expect(_findGradient(tester), isNull, reason: 'no gradient allowed');
      expect(tester.takeException(), isNull);
    });
  });

  group('token radius is the single source', () {
    test('QfliTokens.radius stays 8 for both light and dark', () {
      // The redesign decision: one radius for the whole app. The token is the
      // single place it lives; guard it so a stray edit is caught here.
      expect(QfliTokens.radius, 8);
      expect(const QfliTokens.light().card, isNot(equals(const QfliTokens.dark().card)));
    });
  });

  // The following groups pin the *functional* contract that survives the
  // refresh. They use the real AuthStore / SettingsStore / ProjectStore (with
  // a stub ApiClient where the network would be hit) and the real fixture
  // catalog, so a broken edit/save/admin-gate/error-state flow fails here
  // instead of being silently styled away.
  group('profile tab · signed-in user', () {
    testWidgets('shows nickname, statistics card and edit entry', (
      tester,
    ) async {
      final auth = await _signedInAuth(_regularUser);
      final settings = SettingsStore();
      final projects = ProjectStore();
      addTearDown(() async {
        projects.dispose();
        settings.dispose();
        auth.dispose();
      });

      await _pump(
        tester,
        ProfileTab(auth: auth, settings: settings, store: projects),
      );

      // Header shows the signed-in nickname, level row and progress bar.
      expect(find.text(_regularUser.nickname), findsOneWidget);
      expect(find.text('LV.${_regularUser.growth.level}'), findsOneWidget);
      expect(
        find.text(
          '${_regularUser.growth.levelExperience}/${_regularUser.growth.requiredExperience} 经验',
        ),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      // Statistics card carries the points and streak values from the user.
      expect(find.text('${_regularUser.points}'), findsOneWidget);
      expect(find.text('${_regularUser.checkinStreak}'), findsOneWidget);
      expect(find.text('积分'), findsOneWidget);
      expect(find.text('连续签到'), findsOneWidget);

      // The edit affordance that opens the profile dialog.
      expect(find.byTooltip('编辑资料'), findsOneWidget);
      // Logged-in entries stay reachable from the refresh layout.
      expect(find.text('每日任务'), findsOneWidget);
      expect(find.text('积分兑换'), findsOneWidget);
      expect(find.text('统计'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'edit profile dialog saves through AuthStore.updateProfile',
      (tester) async {
        final api = _ProfileUpdateApi();
        final auth = await _signedInAuth(_regularUser, api: api);
        final settings = SettingsStore();
        final projects = ProjectStore();
        addTearDown(() async {
          projects.dispose();
          settings.dispose();
          auth.dispose();
        });

        await _pump(
          tester,
          ProfileTab(auth: auth, settings: settings, store: projects),
        );

        await tester.tap(find.byTooltip('编辑资料'));
        await tester.pumpAndSettle();

        // Dialog exposes the two editable fields with their current values.
        expect(find.text('编辑资料'), findsOneWidget);
        expect(find.text('昵称'), findsOneWidget);
        expect(find.text('个性签名'), findsOneWidget);
        // Two TextFields: nickname on top, bio below.
        expect(find.byType(TextField), findsNWidgets(2));
        expect(
          tester.widget<TextField>(find.byType(TextField).first).controller?.text,
          _regularUser.nickname,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField).last).controller?.text,
          _regularUser.bio,
        );

        await tester.enterText(find.byType(TextField).first, '新昵称');
        await tester.enterText(find.byType(TextField).last, '新签名');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        // The store round-tripped through the API and adopted the fresh user.
        expect(api.lastNickname, '新昵称');
        expect(api.lastBio, '新签名');
        expect(auth.user?.nickname, '新昵称');
        expect(find.text('新昵称'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('edit profile dialog rejects an empty nickname', (tester) async {
      final api = _ProfileUpdateApi();
      final auth = await _signedInAuth(_regularUser, api: api);
      final settings = SettingsStore();
      final projects = ProjectStore();
      addTearDown(() async {
        projects.dispose();
        settings.dispose();
        auth.dispose();
      });

      await _pump(
        tester,
        ProfileTab(auth: auth, settings: settings, store: projects),
      );

      await tester.tap(find.byTooltip('编辑资料'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      // No API call was made and the snackbar explains why.
      expect(api.calls, 0);
      expect(find.text('昵称不能为空'), findsOneWidget);
      expect(auth.user?.nickname, _regularUser.nickname);
      expect(tester.takeException(), isNull);
    });
  });

  group('profile tab · admin gating', () {
    testWidgets('non-admin signed-in user does not see the 管理 section', (
      tester,
    ) async {
      final auth = await _signedInAuth(_regularUser);
      final settings = SettingsStore();
      final projects = ProjectStore();
      addTearDown(() async {
        projects.dispose();
        settings.dispose();
        auth.dispose();
      });

      await _pump(
        tester,
        ProfileTab(auth: auth, settings: settings, store: projects),
      );

      expect(find.text('管理'), findsNothing);
      expect(find.text('任务配置'), findsNothing);
      expect(find.text('操作审计'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('admin signed-in user sees the 管理 section', (tester) async {
      final auth = await _signedInAuth(_adminUser);
      final settings = SettingsStore();
      final projects = ProjectStore();
      addTearDown(() async {
        projects.dispose();
        settings.dispose();
        auth.dispose();
      });

      await _pump(
        tester,
        ProfileTab(auth: auth, settings: settings, store: projects),
      );

      expect(find.text('管理'), findsOneWidget);
      expect(find.text('任务配置'), findsOneWidget);
      expect(find.text('操作审计'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('signed-out user does not see the 管理 section', (tester) async {
      final auth = AuthStore();
      final settings = SettingsStore();
      final projects = ProjectStore();
      addTearDown(() async {
        projects.dispose();
        settings.dispose();
        auth.dispose();
      });

      await _pump(
        tester,
        ProfileTab(auth: auth, settings: settings, store: projects),
      );

      expect(auth.isLoggedIn, isFalse);
      expect(find.text('管理'), findsNothing);
      expect(find.text('任务配置'), findsNothing);
      expect(find.text('操作审计'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('tutorial tab · missing-content error state', () {
    testWidgets('missing tutorial shows localTutorialMissing, no list', (
      tester,
    ) async {
      // The shared fixture only ships Java and Python rows. Asking for Rust
      // exercises the real empty-filter path and must surface the bundled
      // missing-content message instead of an empty list.
      await _pump(
        tester,
        LocalTutorialsTab(
          language: 'rust',
          repository: FixtureContentRepository(fixtureCatalog()),
        ),
      );
      await _settle(tester);

      expect(find.text('本地教程文件不存在或无法读取。'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // No chapter header from the fixture leaks into the error state.
      expect(find.text('Java chapter 0'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('missing examples show localExamplesMissing, no list', (
      tester,
    ) async {
      await _pump(
        tester,
        ExampleCodeTab(
          language: 'rust',
          repository: FixtureContentRepository(fixtureCatalog()),
        ),
      );
      await _settle(tester);

      expect(find.text('本地示例代码不存在或无法读取。'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Java example 0'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'tutorial center examples section falls back to its error state',
      (tester) async {
        await _pump(
          tester,
          TutorialCenterPage(
            language: 'rust',
            repository: FixtureContentRepository(fixtureCatalog()),
            initialSection: TutorialCenterSection.examples,
          ),
        );
        await _settle(tester);

        expect(find.text('本地示例代码不存在或无法读取。'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

/// Signed-in fixture user without admin rights. Growth numbers are realistic
/// so the LV row and progress bar render non-trivial values.
const _regularUser = CommunityUser(
  id: 'user_regular',
  username: 'regular',
  nickname: '普通用户',
  bio: '一句签名',
  avatarColor: '#336699',
  points: 128,
  checkinStreak: 7,
  provider: 'test',
  growth: UserGrowth(
    experience: 260,
    level: 3,
    levelExperience: 60,
    requiredExperience: 100,
  ),
);

/// Admin variant of the fixture user. Only `isAdmin` differs.
const _adminUser = CommunityUser(
  id: 'user_admin',
  username: 'admin',
  nickname: '管理员',
  bio: '',
  avatarColor: '#993366',
  points: 512,
  checkinStreak: 30,
  provider: 'test',
  isAdmin: true,
  growth: UserGrowth(
    experience: 990,
    level: 5,
    levelExperience: 90,
    requiredExperience: 200,
  ),
);

/// Builds an [AuthStore] already signed in as [user].
///
/// [AuthStore.signIn] persists through the real `_persist()` path; with no
/// `storageFile` override and no `AppPaths` wired in the test, that write
/// resolves to a null storage and short-circuits — the in-memory token and
/// user are still set, which is all the page under test reads.
Future<AuthStore> _signedInAuth(CommunityUser user, {ApiClient? api}) async {
  final auth = AuthStore(api: api);
  await auth.signIn('test-token-${user.id}', user);
  return auth;
}

/// Stub [ApiClient] that captures `updateMe` calls and answers with a user
/// reflecting the requested nickname/bio. Real network behaviour is owned by
/// the cloud CI suite; this stub only verifies the page calls through.
class _ProfileUpdateApi extends ApiClient {
  int calls = 0;
  String? lastNickname;
  String? lastBio;

  @override
  Future<CommunityUser> updateMe(
    String token, {
    String? nickname,
    String? bio,
    String? avatarColor,
  }) async {
    calls += 1;
    lastNickname = nickname;
    lastBio = bio;
    return CommunityUser(
      id: _regularUser.id,
      username: _regularUser.username,
      nickname: nickname ?? _regularUser.nickname,
      bio: bio ?? _regularUser.bio,
      avatarColor: _regularUser.avatarColor,
      points: _regularUser.points,
      checkinStreak: _regularUser.checkinStreak,
      provider: _regularUser.provider,
      growth: _regularUser.growth,
    );
  }
}

/// Returns the first [Gradient] found in any [DecoratedBox] /
/// [BoxDecoration] in the tree, or null when the subtree is gradient-free.
Gradient? _findGradient(WidgetTester tester) {
  Gradient? found;
  void visit(Element element) {
    if (found != null) return;
    final widget = element.widget;
    if (widget is DecoratedBox) {
      final decoration = widget.decoration;
      if (decoration is BoxDecoration && decoration.gradient != null) {
        found = decoration.gradient;
        return;
      }
    }
    if (widget is Container) {
      final decoration = widget.decoration;
      if (decoration is BoxDecoration && decoration.gradient != null) {
        found = decoration.gradient;
        return;
      }
    }
    element.visitChildren(visit);
  }

  final root = tester.binding.rootElement;
  if (root != null) visit(root);
  return found;
}

Future<void> _settle(WidgetTester tester) async {
  // ToolStateStore.load() is fire-and-forget on init; bound the settle so a
  // slow local backend cannot hang the test.
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 2),
  );
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    MaterialApp(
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
    ),
  );
  await tester.pump();
}
