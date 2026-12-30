import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/content/content_repository.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

import 'support/content_catalog_fixture.dart';

/// Pins the desktop virtualization of the merged tutorial page.
///
/// The production catalog holds thousands of chapters; the desktop section
/// must build only the visible rows instead of one sliver group per chapter.
void main() {
  StudioProfile? originalProfile;

  setUp(() {
    originalProfile = StudioProfile.current;
    // No profile: the shared catalog with no product post-filter.
    StudioProfile.current = null;
  });

  tearDown(() => StudioProfile.current = originalProfile);

  testWidgets('a 2180-chapter catalog mounts only the visible rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shell = LargeScreenController();
    addTearDown(shell.dispose);
    final repository = _CountingRepository(_hugeCatalog());

    await tester.pumpWidget(
      _app(shell, TutorialCenterPage(language: 'java', repository: repository)),
    );
    // The 2180-chapter fixture crosses the isolate threshold in
    // LocalContentAdapter, so pump real time outside FakeAsync until the
    // background build lands.
    for (var i = 0; i < 80 && find.text('Chapter 0').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    // One CustomScrollView for the visible section; inside it only the
    // filter sliver plus one virtualized list sliver — never thousands.
    final scrollView = find.byType(CustomScrollView);
    expect(scrollView, findsOneWidget);
    expect(_sliversInside(scrollView).evaluate().length, lessThanOrEqualTo(5));

    // Only the visible cards are mounted, not all 2415 lessons.
    final cards = find.byType(Card).evaluate().length;
    expect(cards, greaterThan(0));
    expect(cards, lessThanOrEqualTo(30));
    expect(find.text('Chapter 0'), findsOneWidget);
    expect(find.text('Lesson 0'), findsOneWidget);
    // Far-away chapters are not built yet.
    expect(find.text('Chapter 2179'), findsNothing);
    expect(repository.tutorialRequests, 1);

    // Switching to the examples section keeps the same shape: one view, a
    // handful of slivers, no reload, no stray frame.
    await tester.tap(find.byKey(TutorialCenterPage.examplesSectionKey));
    await tester.pumpAndSettle();
    expect(find.text('Example 0'), findsOneWidget);
    final exampleScrollView = find.byType(CustomScrollView);
    expect(exampleScrollView, findsOneWidget);
    expect(
      _sliversInside(exampleScrollView).evaluate().length,
      lessThanOrEqualTo(5),
    );
    expect(repository.tutorialRequests, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // And back: the retained tutorial section still shows only visible rows.
    await tester.tap(find.byKey(TutorialCenterPage.tutorialSectionKey));
    await tester.pumpAndSettle();
    expect(find.text('Lesson 0'), findsOneWidget);
    expect(find.byType(Card).evaluate().length, lessThanOrEqualTo(30));
    expect(repository.tutorialRequests, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });
}

/// Geometry slivers inside one scroll view: boxes, lists, grids, paddings and
/// the remaining-space filler. Wrapper widgets (SliverLayoutBuilder) do not
/// count; their leaf sliver does.
Finder _sliversInside(Finder scrollView) => find.descendant(
  of: scrollView,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is SliverToBoxAdapter ||
        widget is SliverList ||
        widget is SliverGrid ||
        widget is SliverPadding ||
        widget is SliverFillRemaining,
  ),
);

MaterialApp _app(LargeScreenController shell, Widget page) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: AppTheme.light,
  home: LargeScreenScope(
    controller: shell,
    formFactor: AppFormFactor.desktop,
    child: page,
  ),
);

/// Counts how often each section asks the repository for content.
class _CountingRepository extends FixtureContentRepository {
  _CountingRepository(super.catalog);

  int tutorialRequests = 0;

  @override
  Future<List<TutorialContent>> tutorials({
    ContentFilter filter = const ContentFilter(),
  }) async {
    tutorialRequests++;
    return super.tutorials(filter: filter);
  }
}

/// 2180 chapters / 2415 lessons plus eight examples, mirroring the size of
/// the production tutorials.json that used to eager-mount every chapter.
ContentCatalog _hugeCatalog() {
  var lessonIndex = 0;
  final chapters = [
    for (var chapter = 0; chapter < 2180; chapter++)
      {
        ..._meta('java-chapter-$chapter'),
        'title': 'Chapter $chapter',
        'lessons': [
          for (var extra = 0; extra < (chapter < 235 ? 2 : 1); extra++)
            {
              'id': 'java-lesson-$lessonIndex',
              'title': 'Lesson ${lessonIndex++}',
              'summary': 'Summary',
              'concepts': ['output'],
              'explain': 'Explanation',
              'code': 'print(1);',
              'output': '1',
              'objective': 'Print a value',
            },
        ],
      },
  ];
  final examples = [
    for (var index = 0; index < 8; index++)
      {
        ..._meta('java-example-$index'),
        'title': 'Example $index',
        'code': 'print(1);',
        'expectedOutput': '1',
        'templateType': 'java',
      },
  ];
  return ContentCatalog.fromJson(
    tutorialsSource: jsonEncode({'schemaVersion': 1, 'entries': chapters}),
    examplesSource: jsonEncode({'schemaVersion': 1, 'entries': examples}),
  );
}

Map<String, Object> _meta(String id) => {
  'id': id,
  'language': 'java',
  'type': 'java',
  'locale': 'en',
  'level': 'beginner',
  'title': id,
  'summary': 'Learn output',
  'concepts': ['output'],
  'source': 'test-fixture',
  'license': 'CC BY 4.0',
  'updatedAt': '2026-10-15',
};
