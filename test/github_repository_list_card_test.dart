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
                searchQuery: searchQuery,
              ),
      ),
    );
  }

  testWidgets(
    'renders QfliTokens cards with ProjectAvatar, right-aligned clone button, and compact description',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final auth = _FakeGitHubAuthController(sampleRepositories());
      addTearDown(auth.dispose);

      await tester.pumpWidget(buildApp(auth));
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(const ValueKey('github-repository-1'));
      expect(cardFinder, findsOneWidget);

      final card = tester.widget<Card>(
        find.descendant(of: cardFinder, matching: find.byType(Card)),
      );
      const lightTokens = QfliTokens.light();
      expect(card.elevation, 0);
      expect(card.color, lightTokens.card);
      final shape = card.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, QfliTokens.radiusAll);
      expect(shape.side.color, lightTokens.line);

      expect(
        find.descendant(of: cardFinder, matching: find.byType(ProjectAvatar)),
        findsOneWidget,
      );

      final titleFinder = find.text('azurekiln2333/qflistudio-core');
      final cloneFinder = find.byKey(const ValueKey('github-open-1'));
      final detailsFinder = find.byKey(const ValueKey('github-details-1'));
      expect(titleFinder, findsOneWidget);
      expect(cloneFinder, findsOneWidget);
      expect(detailsFinder, findsOneWidget);

      final cardRect = tester.getRect(cardFinder);
      final titleRect = tester.getRect(titleFinder);
      final cloneRect = tester.getRect(cloneFinder);
      expect(cloneRect.left, greaterThan(titleRect.left));
      expect(cloneRect.center.dx, greaterThan(cardRect.center.dx));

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
    'opens QfliTokens 更多详情 dialog with full description and metadata, and supports clone action',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final auth = _FakeGitHubAuthController(sampleRepositories());
      addTearDown(auth.dispose);
      final opened = <int>[];

      await tester.pumpWidget(
        buildApp(auth, onOpenRepository: (repo) async => opened.add(repo.id)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('github-details-1')));
      await tester.pumpAndSettle();

      final dialogFinder = find.byKey(
        const ValueKey('github-repository-detail-dialog-1'),
      );
      expect(dialogFinder, findsOneWidget);
      final dialog = tester.widget<Dialog>(dialogFinder);
      expect(dialog.shape, QfliTokens.shape);
      expect(dialog.backgroundColor, const QfliTokens.light().card);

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

      // Opening details for a repository without description shows fallback text.
      await tester.tap(find.byKey(const ValueKey('github-details-2')));
      await tester.pumpAndSettle();
      expect(find.text('暂无描述'), findsOneWidget);
      expect(find.text('私有 · 已归档 · Fork'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('github-detail-close-2')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('github-repository-detail-dialog-2')),
        findsNothing,
      );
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
        expect(find.byKey(const ValueKey('github-details-1')), findsOneWidget);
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
