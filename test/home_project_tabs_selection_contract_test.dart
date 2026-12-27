// Contract tests for the Home scope-switch and project-selection logic in
// home_project_tabs.dart. These cover the pure, widget-free API pS wires into
// Home so the scope switch, language filter, search filter and long-press /
// keyboard selection share one model. Do not run locally.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_tabs_contract_');
  });

  tearDownAll(() async {
    await root.delete(recursive: true);
  });

  Project project(
    String name, {
    String? language,
    bool cloud = false,
    bool favorite = false,
  }) {
    final directory = root.createTempSync('p_');
    return Project.create(
      name: name,
      path: directory.path,
      language: language ?? '',
      favorite: favorite,
      // A cloud project is one with a server-side cloudId (isCloud).
      cloudId: cloud ? 'cloud-$name' : null,
    );
  }

  group('projectScopeHasOwnList', () {
    test('workspace and github render their own tab, not a project list', () {
      expect(projectScopeHasOwnList(ProjectScope.workspace), isTrue);
      expect(projectScopeHasOwnList(ProjectScope.github), isTrue);
    });

    test('the listing scopes render a project list', () {
      expect(projectScopeHasOwnList(ProjectScope.all), isFalse);
      expect(projectScopeHasOwnList(ProjectScope.history), isFalse);
      expect(projectScopeHasOwnList(ProjectScope.favorite), isFalse);
      expect(projectScopeHasOwnList(ProjectScope.cloud), isFalse);
      expect(projectScopeHasOwnList(ProjectScope.agents), isFalse);
    });
  });

  group('filterProjectsByQuery', () {
    test('matches name and path, case-insensitively', () {
      final alpha = project('Alpha');
      final beta = project('BetaNotes');
      final projects = [alpha, beta];
      expect(filterProjectsByQuery(projects, 'alpha'), [alpha]);
      expect(filterProjectsByQuery(projects, 'BETA'), [beta]);
      expect(filterProjectsByQuery(projects, 'notes'), [beta]);
    });

    test('matches the path too', () {
      final alpha = project('Alpha');
      final projects = [alpha, project('Beta')];
      final segment = alpha.path
          .split(Platform.pathSeparator)
          .firstWhere((part) => part.startsWith('p_'));
      expect(filterProjectsByQuery(projects, segment), [alpha]);
    });

    test('an empty or blank query keeps every project in order', () {
      final projects = [project('A'), project('B')];
      expect(filterProjectsByQuery(projects, ''), projects);
      expect(filterProjectsByQuery(projects, '   '), projects);
    });

    test('a query with no match returns empty', () {
      expect(filterProjectsByQuery([project('A')], 'zzz'), isEmpty);
    });
  });

  group('filterProjectsByLanguage', () {
    test('keeps only the requested language', () {
      final dart = project('DartApp', language: 'Dart');
      final java = project('JavaApp', language: 'Java');
      expect(filterProjectsByLanguage([dart, java], 'Dart'), [dart]);
      expect(filterProjectsByLanguage([dart, java], 'Java'), [java]);
    });

    test('an empty language keeps every project', () {
      final projects = [project('A', language: 'Dart'), project('B')];
      expect(filterProjectsByLanguage(projects, ''), projects);
    });
  });

  group('collectProjectLanguages', () {
    test('collects distinct non-empty languages in first-seen order', () {
      final projects = [
        project('A', language: 'Dart'),
        project('B', language: 'Java'),
        project('C', language: 'Dart'),
        project('D'),
        project('E', language: 'Python'),
      ];
      expect(collectProjectLanguages(projects), ['Dart', 'Java', 'Python']);
    });

    test('an empty list yields no languages', () {
      expect(collectProjectLanguages(const []), isEmpty);
    });
  });

  group('ProjectSelection', () {
    test('starts inactive and empty', () {
      const selection = ProjectSelection.idle();
      expect(selection.active, isFalse);
      expect(selection.selectedPaths, isEmpty);
      expect(selection.isEmpty, isTrue);
    });

    test('enter activates and selects the long-pressed project', () {
      final a = project('A');
      final selection = const ProjectSelection.idle().enter(a);
      expect(selection.active, isTrue);
      expect(selection.selectedPaths, [a.path]);
    });

    test('toggle adds and removes while preserving tap order', () {
      final a = project('A');
      final b = project('B');
      var selection = const ProjectSelection.idle().enter(a);
      selection = selection.toggle(b);
      expect(selection.selectedPaths, [a.path, b.path]);
      selection = selection.toggle(a);
      expect(selection.selectedPaths, [b.path]);
    });

    test('cancel deactivates and clears', () {
      final a = project('A');
      final selection = const ProjectSelection.idle()
          .enter(a)
          .toggle(project('B'));
      final cleared = selection.cancel();
      expect(cleared.active, isFalse);
      expect(cleared.selectedPaths, isEmpty);
    });

    test('mergeable projects keep tap order and drop cloud projects', () {
      final a = project('A');
      final cloud = project('Sky', cloud: true);
      final b = project('B');
      final selection = const ProjectSelection.idle()
          .enter(a)
          .toggle(cloud)
          .toggle(b);
      final mergeable = selection.mergeableProjects([a, cloud, b]);
      expect(mergeable.map((p) => p.name), ['A', 'B']);
    });

    test('cloud projects are never selectable', () {
      final cloud = project('Sky', cloud: true);
      final selection = const ProjectSelection.idle().enter(cloud);
      expect(selection.selectedPaths, isEmpty);
    });

    test('enter on an already active selection keeps prior selections', () {
      final a = project('A');
      final b = project('B');
      final selection = const ProjectSelection.idle().enter(a).enter(b);
      expect(selection.active, isTrue);
      expect(selection.selectedPaths, [a.path, b.path]);
    });
  });

  group('projectScopeLabel', () {
    Future<StudioLocalizations> loadL10n(
      WidgetTester tester,
      Locale locale,
    ) async {
      late StudioLocalizations l10n;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) {
              l10n = StudioLocalizations.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      return l10n;
    }

    testWidgets('labels every scope in Chinese', (tester) async {
      final l10n = await loadL10n(tester, const Locale('zh', 'CN'));
      expect(projectScopeLabel(l10n, ProjectScope.all), '全部项目');
      expect(projectScopeLabel(l10n, ProjectScope.history), '历史项目');
      expect(projectScopeLabel(l10n, ProjectScope.favorite), '收藏项目');
      expect(projectScopeLabel(l10n, ProjectScope.workspace), '工作区');
      expect(projectScopeLabel(l10n, ProjectScope.cloud), '云端项目');
      expect(projectScopeLabel(l10n, ProjectScope.agents), 'Agents');
      expect(projectScopeLabel(l10n, ProjectScope.github), 'GitHub');
    });

    testWidgets('labels the workspace scope in English', (tester) async {
      final l10n = await loadL10n(tester, const Locale('en'));
      expect(projectScopeLabel(l10n, ProjectScope.workspace), 'Workspaces');
      expect(projectScopeLabel(l10n, ProjectScope.all), isNot('全部项目'));
    });
  });
}
