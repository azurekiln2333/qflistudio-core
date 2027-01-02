import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/github/github_api.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_models.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/git/github_repository_list.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/collapsed_search_field.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';

void main() {
  const longDescription =
      'A comprehensive cross-platform studio workspace for editing, building, '
      'testing, and collaborating on multi-language projects.\n'
      'Includes integrated GitHub synchronization, local cache management, '
      'and automated workflow diagnostics.';

  List<GitHubRepository> sampleRepositories() => <GitHubRepository>[
    GitHubRepository(
      id: 1,
      name: 'qflistudio-core',
      fullName: 'azurekiln2333/qflistudio-core',
      ownerLogin: 'azurekiln2333',
      isPrivate: false,
      htmlUrl: 'https://github.com/azurekiln2333/qflistudio-core',
      cloneUrl: 'https://github.com/azurekiln2333/qflistudio-core.git',
      description: longDescription,
      defaultBranch: 'main',
      language: 'Dart',
      stargazersCount: 128,
      sizeKb: 2048,
      pushedAt: DateTime.utc(2027, 1, 1, 12, 30),
    ),
    GitHubRepository(
      id: 2,
      name: 'private-notes',
      fullName: 'octocat/private-notes',
      ownerLogin: 'octocat',
      isPrivate: true,
      archived: true,
      isFork: true,
      htmlUrl: 'https://github.com/octocat/private-notes',
      cloneUrl: 'https://github.com/octocat/private-notes.git',
      defaultBranch: 'develop',
      language: 'Python',
      stargazersCount: 5,
      sizeKb: 512,
      updatedAt: DateTime.utc(2026, 12, 20, 8, 15),
    ),
  ];

  Widget buildApp(
    _FakeGitHubAuthController controller, {
    Future<void> Function(GitHubRepository)? onOpenRepository,
    String? Function(GitHubRepository)? actionLabel,
    bool Function(GitHubRepository)? isCloned,
    Locale locale = const Locale('zh', 'CN'),
    ThemeData? theme,
    double textScale = 1.0,
    bool selectionMode = false,
    String searchQuery = '',
  }) {
    return MaterialApp(
      theme: theme ?? AppTheme.light,
      locale: locale,
      supportedLocales: StudioLocalizations.supportedLocales,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: selectionMode
            ? GitHubRepositoryList.selection(
                controller: controller,
                searchQuery: searchQuery,
              )
            : GitHubRepositoryList(
                controller: controller,
                onOpenRepository: onOpenRepository ?? (_) async {},
                onConnect: () {},
                actionLabel: actionLabel,
                isCloned: isCloned,
                searchQuery: searchQuery,
              ),
      ),
    );
  }

  testWidgets(
    'renders grouped Home-style rows with ProjectAvatar, clone status, right-aligned clone button, and no 更多详情 label',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final auth = _FakeGitHubAuthController(sampleRepositories());
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        buildApp(
          auth,
          isCloned: (repo) => repo.id == 2,
          actionLabel: (repo) => repo.id == 2 ? '打开' : '克隆',
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder1 = find.byKey(const ValueKey('github-repository-1'));
      final cardFinder2 = find.byKey(const ValueKey('github-repository-2'));
      expect(cardFinder1, findsOneWidget);
      expect(cardFinder2, findsOneWidget);

      // Grouped block matches Home's ProjectListView: outer QfliTokens.radius
      // and tight 2px hairline gap between adjacent rows, no standalone Cards.
      expect(find.byType(Card), findsNothing);
      final blockClip = tester.widget<ClipRRect>(
        find.byKey(const ValueKey('github-list-block')),
      );
      expect(
        blockClip.borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(QfliTokens.radius),
          bottom: Radius.zero,
        ),
      );
      final gapBox = tester.widget<SizedBox>(
        find.byKey(const ValueKey('github-list-gap')),
      );
      expect(gapBox.height, 2);
      final rect1 = tester.getRect(cardFinder1);
      final rect2 = tester.getRect(cardFinder2);
      expect(rect2.top - rect1.bottom, closeTo(2.0, 0.5));

      expect(
        find.descendant(of: cardFinder1, matching: find.byType(ProjectAvatar)),
        findsOneWidget,
      );

      final titleFinder = find.text('azurekiln2333/qflistudio-core');
      final cloneFinder = find.byKey(const ValueKey('github-open-1'));
      expect(titleFinder, findsOneWidget);
      expect(cloneFinder, findsOneWidget);
      // Explicit "更多详情" text/button is removed from repository cards.
      expect(find.text('更多详情'), findsNothing);
      expect(find.byKey(const ValueKey('github-details-1')), findsNothing);
      expect(find.byKey(const ValueKey('github-details-2')), findsNothing);

      // Clone status badges show "未克隆" vs "已克隆" with flat QfliTokens colors.
      const lightTokens = QfliTokens.light();
      final statusBadge1Finder = find.byKey(
        const ValueKey('github-clone-status-1'),
      );
      final statusBadge2Finder = find.byKey(
        const ValueKey('github-clone-status-2'),
      );
      expect(statusBadge1Finder, findsOneWidget);
      expect(statusBadge2Finder, findsOneWidget);
      expect(
        find.descendant(of: statusBadge1Finder, matching: find.text('未克隆')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: statusBadge2Finder, matching: find.text('已克隆')),
        findsOneWidget,
      );
      final badge1Decor =
          tester.widget<DecoratedBox>(statusBadge1Finder).decoration
              as BoxDecoration;
      final badge2Decor =
          tester.widget<DecoratedBox>(statusBadge2Finder).decoration
              as BoxDecoration;
      expect(badge1Decor.color, lightTokens.sunk);
      expect(badge1Decor.borderRadius, QfliTokens.radiusAll);
      expect(badge2Decor.color, lightTokens.tonal);
      expect(badge2Decor.borderRadius, QfliTokens.radiusAll);

      final titleRect = tester.getRect(titleFinder);
      final cloneRect = tester.getRect(cloneFinder);
      expect(cloneRect.left, greaterThan(titleRect.left));
      expect(cloneRect.center.dx, greaterThan(rect1.center.dx));

      final previewFinder = find.byKey(
        const ValueKey('github-description-preview-1'),
      );
      expect(previewFinder, findsOneWidget);
      final previewText = tester.widget<Text>(previewFinder);
      expect(previewText.maxLines, 1);
      expect(previewText.overflow, TextOverflow.ellipsis);
      expect(previewText.data, isNot(contains('\n')));

      // Repository 2 has no description, so no inline preview widget is rendered.
      expect(
        find.byKey(const ValueKey('github-description-preview-2')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tapping the repository card opens detail dialog with clone status, description, and metadata',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final auth = _FakeGitHubAuthController(sampleRepositories());
      addTearDown(auth.dispose);
      final opened = <int>[];

      await tester.pumpWidget(
        buildApp(
          auth,
          isCloned: (repo) => repo.id == 2,
          onOpenRepository: (repo) async => opened.add(repo.id),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the repository title area on the card itself (no 更多详情 button).
      await tester.tap(find.text('azurekiln2333/qflistudio-core'));
      await tester.pumpAndSettle();

      final dialogFinder = find.byKey(
        const ValueKey('github-repository-detail-dialog-1'),
      );
      expect(dialogFinder, findsOneWidget);
      final dialog = tester.widget<Dialog>(dialogFinder);
      expect(dialog.shape, QfliTokens.shape);
      expect(dialog.backgroundColor, const QfliTokens.light().card);

      expect(
        find.descendant(of: dialogFinder, matching: find.text('未克隆')),
        findsOneWidget,
      );

      final descriptionFinder = find.byKey(
        const ValueKey('github-detail-description-1'),
      );
      expect(descriptionFinder, findsOneWidget);
      final descriptionWidget = tester.widget<Text>(descriptionFinder);
      expect(descriptionWidget.data, longDescription);
      expect(descriptionWidget.maxLines, isNull);

      expect(
        find.descendant(of: dialogFinder, matching: find.text('main')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialogFinder, matching: find.text('Dart')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialogFinder, matching: find.text('128')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialogFinder, matching: find.text('2.0 MB')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialogFinder,
          matching: find.text(
            'https://github.com/azurekiln2333/qflistudio-core',
          ),
        ),
        findsOneWidget,
      );

      // Clone from inside the dialog closes it and invokes onOpenRepository.
      await tester.tap(find.byKey(const ValueKey('github-detail-open-1')));
      await tester.pumpAndSettle();
      expect(dialogFinder, findsNothing);
      expect(opened, [1]);

      // Opening details for a cloned repository without description shows 已克隆 & fallback text.
      await tester.tap(find.text('octocat/private-notes'));
      await tester.pumpAndSettle();
      final dialog2Finder = find.byKey(
        const ValueKey('github-repository-detail-dialog-2'),
      );
      expect(dialog2Finder, findsOneWidget);
      expect(
        find.descendant(of: dialog2Finder, matching: find.text('已克隆')),
        findsOneWidget,
      );
      expect(find.text('暂无描述'), findsOneWidget);
      expect(find.text('私有 · 已归档 · Fork'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('github-detail-close-2')));
      await tester.pumpAndSettle();
      expect(dialog2Finder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('preserves clone loading state and custom actionLabel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final auth = _FakeGitHubAuthController(sampleRepositories());
    addTearDown(auth.dispose);
    final cloneCompleter = Completer<void>();

    await tester.pumpWidget(
      buildApp(
        auth,
        actionLabel: (repo) => repo.id == 2 ? '打开' : '克隆',
        onOpenRepository: (_) => cloneCompleter.future,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('打开'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('github-open-1')));
    await tester.pump();

    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('github-open-1')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('github-open-2')))
          .onPressed,
      isNull,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('github-repository-1')),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsOneWidget,
    );

    cloneCompleter.complete();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('github-open-1')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'adapts cleanly across desktop, tablet, mobile, and narrow large-text viewports',
    (tester) async {
      final auth = _FakeGitHubAuthController(sampleRepositories());
      addTearDown(auth.dispose);

      const cases = <({Size size, double scale, bool expectGrid})>[
        (size: Size(1280, 800), scale: 1.0, expectGrid: true),
        (size: Size(768, 1024), scale: 1.0, expectGrid: true),
        (size: Size(390, 844), scale: 1.0, expectGrid: false),
        (size: Size(300, 640), scale: 1.6, expectGrid: false),
        (size: Size(300, 640), scale: 2.0, expectGrid: false),
      ];

      for (final c in cases) {
        tester.view.physicalSize = c.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          buildApp(auth, textScale: c.scale, theme: AppTheme.dark),
        );
        await tester.pumpAndSettle();

        expect(
          find.byType(SliverGrid),
          c.expectGrid ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('github-repository-1')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('github-open-1')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('github-clone-status-1')),
          findsOneWidget,
        );
        expect(find.text('更多详情'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('selection mode continues rendering CheckboxListTile', (
    tester,
  ) async {
    final auth = _FakeGitHubAuthController(sampleRepositories());
    addTearDown(auth.dispose);

    await tester.pumpWidget(buildApp(auth, selectionMode: true));
    await tester.pumpAndSettle();

    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(find.byKey(const ValueKey('github-details-1')), findsNothing);
    expect(find.byKey(const ValueKey('github-search')), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'does not render a duplicate search box and filters cleanly via shared top search bar',
    (tester) async {
      final auth = _FakeGitHubAuthController(sampleRepositories());
      addTearDown(auth.dispose);

      var searchOpen = false;
      var query = '';
      final searchController = TextEditingController();
      addTearDown(searchController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: StudioLocalizations.supportedLocales,
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: StatefulBuilder(
            builder: (context, setState) {
              final l10n = StudioLocalizations.of(context);
              return Scaffold(
                appBar: AppBar(
                  title: searchOpen
                      ? CollapsedSearchField(
                          fieldKey: const ValueKey('home-project-search-field'),
                          controller: searchController,
                          label: l10n.githubSearch,
                          clearTooltip: l10n.clear,
                          clearIcon: Icons.clear,
                          onChanged: (value) => setState(() => query = value),
                          onEscape: () => setState(() {
                            searchOpen = false;
                            query = '';
                            searchController.clear();
                          }),
                        )
                      : const Text('Home'),
                  actions: searchOpen
                      ? [
                          IconButton(
                            key: const ValueKey('home-search-close'),
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              searchOpen = false;
                              query = '';
                              searchController.clear();
                            }),
                          ),
                        ]
                      : [
                          CollapsedSearchButton(
                            tooltip: l10n.searchProjects,
                            onPressed: () => setState(() {
                              searchOpen = true;
                              query = '';
                              searchController.clear();
                            }),
                          ),
                        ],
                ),
                body: GitHubRepositoryList(
                  controller: auth,
                  searchQuery: query,
                  onOpenRepository: (_) async {},
                  onConnect: () {},
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No duplicate search box is rendered inside GitHubRepositoryList.
      expect(find.byKey(const ValueKey('github-search')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(GitHubRepositoryList),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('github-repository-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('github-repository-2')), findsOneWidget);

      // Open the shared top header search bar.
      await tester.tap(find.byType(CollapsedSearchButton));
      await tester.pumpAndSettle();
      final topSearch = find.byKey(const ValueKey('home-project-search-field'));
      expect(topSearch, findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Filter by repository name (case-insensitive, trimmed).
      await tester.enterText(topSearch, '  PRIVATE-NOTES  ');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('github-repository-1')), findsNothing);
      expect(find.byKey(const ValueKey('github-repository-2')), findsOneWidget);

      // Filter by description text.
      await tester.enterText(topSearch, 'synchronization');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('github-repository-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('github-repository-2')), findsNothing);

      // Clear via in-field clear icon restores full list.
      await tester.tap(
        find.descendant(of: topSearch, matching: find.byIcon(Icons.clear)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('github-repository-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('github-repository-2')), findsOneWidget);

      // Filter again and close top search bar: restores full list and hides field.
      await tester.enterText(topSearch, 'private');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('github-repository-1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home-search-close')));
      await tester.pumpAndSettle();
      expect(topSearch, findsNothing);
      expect(find.byKey(const ValueKey('github-repository-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('github-repository-2')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'GitHubApi.parseRepository reads language, stargazers_count, and updated_at',
    () {
      final api = GitHubApi();
      addTearDown(api.close);

      final repo = api.parseRepository(<String, dynamic>{
        'id': 42,
        'name': 'demo',
        'full_name': 'octocat/demo',
        'owner': <String, dynamic>{'login': 'octocat'},
        'private': false,
        'html_url': 'https://github.com/octocat/demo',
        'clone_url': 'https://github.com/octocat/demo.git',
        'description': 'Demo repository',
        'default_branch': 'main',
        'language': 'Dart',
        'stargazers_count': 99,
        'updated_at': '2027-01-01T10:00:00Z',
      });

      expect(repo.language, 'Dart');
      expect(repo.stargazersCount, 99);
      expect(repo.updatedAt, DateTime.utc(2027, 1, 1, 10, 0));
    },
  );
}

class _FakeGitHubAuthController extends GitHubAuthController {
  _FakeGitHubAuthController(this._repositories);

  final List<GitHubRepository> _repositories;
  final Set<int> _selected = <int>{};

  @override
  GitHubAuthStatus get status => GitHubAuthStatus.authenticated;

  @override
  bool get hasConnection => true;

  @override
  GitHubAccount? get account => const GitHubAccount(id: 1, login: 'octocat');

  @override
  List<GitHubRepository> get repositories => List.unmodifiable(_repositories);

  @override
  Set<int> get selectedRepositoryIds => Set.unmodifiable(_selected);

  @override
  void setRepositorySelected(int repositoryId, bool selected) {
    if (selected) {
      _selected.add(repositoryId);
    } else {
      _selected.remove(repositoryId);
    }
    notifyListeners();
  }
}
