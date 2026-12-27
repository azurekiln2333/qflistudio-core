import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/git/git_backend.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/git/git_local_view.dart';

/// Workbench-style regression for the real local Git page.
///
/// The page inherits the Mint workbench theme from its host and every rounded
/// surface uses the single corner radius (8, `QfliTokens.radius`). Behaviour
/// coverage (staging, branches, guards, credentials, offline gating) lives in
/// `git_local_view_widget_test.dart`; these cases only pin the visual contract
/// and must not loosen it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const radius = 8.0;

  Project project() => Project.create(
    name: 'Demo',
    path: '/ci/isolated/projects/Demo',
    language: 'dart',
    type: 'dart',
  );

  ThemeData mintTheme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF1FCBA1),
      brightness: brightness,
    ),
  );

  Future<void> pumpView(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: mintTheme(brightness),
        home: Scaffold(
          body: GitLocalRepositoryView(
            project: project(),
            backend: _FakeBackend(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Collects every [BorderRadius] used by Cards and decorated containers in
  /// the page subtree.
  List<BorderRadius> radiiOf(WidgetTester tester) {
    final radii = <BorderRadius>[];
    for (final element in find.byType(Card).evaluate()) {
      final card = element.widget as Card;
      final shape = card.shape;
      if (shape is RoundedRectangleBorder) {
        radii.add(shape.borderRadius.resolve(TextDirection.ltr));
      }
    }
    for (final element in find.byType(Container).evaluate()) {
      final container = element.widget as Container;
      final decoration = container.decoration;
      if (decoration is BoxDecoration && decoration.borderRadius != null) {
        radii.add(decoration.borderRadius!.resolve(TextDirection.ltr));
      }
    }
    return radii;
  }

  for (final brightness in Brightness.values) {
    testWidgets('$brightness: every rounded surface uses the single radius', (
      tester,
    ) async {
      await pumpView(tester, brightness: brightness);
      final radii = radiiOf(tester);
      expect(radii, isNotEmpty);
      for (final resolved in radii) {
        expect(
          resolved.topLeft.x,
          radius,
          reason: 'radius $resolved is not the workbench radius',
        );
        expect(resolved.topRight.x, radius);
        expect(resolved.bottomLeft.x, radius);
        expect(resolved.bottomRight.x, radius);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('$brightness: no gradient and no coloured shadow anywhere', (
      tester,
    ) async {
      await pumpView(tester, brightness: brightness);
      for (final element in find.byType(Container).evaluate()) {
        final container = element.widget as Container;
        final decoration = container.decoration;
        if (decoration is! BoxDecoration) continue;
        expect(decoration.gradient, isNull);
        final shadows = decoration.boxShadow ?? const <BoxShadow>[];
        for (final shadow in shadows) {
          expect(
            shadow.color.value & 0x00FFFFFF,
            0,
            reason: 'coloured shadow ${shadow.color} is not allowed',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('status chips use the radius, not a pill', (tester) async {
    await pumpView(tester);
    final chip = find.byKey(const ValueKey('git-repo-header'));
    expect(chip, findsOneWidget);
    // The branch chip renders a decorated container inside the header card.
    final containers = find.descendant(
      of: chip,
      matching: find.byType(Container),
    );
    var foundChip = false;
    for (final element in containers.evaluate()) {
      final container = element.widget as Container;
      final decoration = container.decoration;
      if (decoration is! BoxDecoration || decoration.borderRadius == null) {
        continue;
      }
      foundChip = true;
      final resolved = decoration.borderRadius!.resolve(TextDirection.ltr);
      expect(resolved.topLeft.x, radius);
    }
    expect(foundChip, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('error banner keeps the radius and the error container colour', (
    tester,
  ) async {
    final backend = _FakeBackend()..snapshotError = 'boom';
    await tester.pumpWidget(
      MaterialApp(
        theme: mintTheme(Brightness.light),
        home: Scaffold(
          body: GitLocalRepositoryView(project: project(), backend: backend),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final banner = find.byKey(const ValueKey('git-repo-error'));
    expect(banner, findsOneWidget);
    final container = tester.widget<Container>(banner);
    final decoration = container.decoration! as BoxDecoration;
    final theme = Theme.of(tester.element(banner));
    expect(decoration.color, theme.colorScheme.errorContainer);
    expect(
      decoration.borderRadius!.resolve(TextDirection.ltr).topLeft.x,
      radius,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('all git interactions survive the restyle', (tester) async {
    await pumpView(tester);
    for (final key in const [
      'git-refresh',
      'git-stage-all',
      'git-commit',
      'git-history',
      'git-branches',
      'git-remotes',
      'git-repo-header',
      'git-log',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(tester.takeException(), isNull);
  });
}

class _FakeBackend implements GitBackend {
  static const GitSnapshot _snapshot = GitSnapshot(
    isRepository: true,
    branch: 'main',
    oid: '0123456',
    branches: [GitBranchInfo(name: 'main', current: true)],
  );

  String? snapshotError;

  @override
  String get root => '/ci/isolated/projects/Demo';

  @override
  GitBackendKind get kind => GitBackendKind.native;

  @override
  Future<GitSnapshot> snapshot() async {
    final error = snapshotError;
    if (error != null) throw GitOperationException(error);
    return _snapshot;
  }

  @override
  Future<void> checkout(String name) async {}

  @override
  Future<void> stageAll() async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> stage(List<String> paths) async {}

  @override
  Future<void> unstage(List<String> paths) async {}

  @override
  Future<GitDiffData> diff(String path, {required GitChangeArea area}) async =>
      const GitDiffData();

  @override
  Future<List<GitCommitInfo>> history({int limit = 20}) async => [];

  @override
  Future<String> commit(String message, GitIdentity identity) async => 'oid';

  @override
  Future<void> createBranch(String name) async {}

  @override
  Future<GitMergeResult> merge(String ref, GitIdentity identity) async =>
      GitMergeResult.upToDate;

  @override
  Future<String> completeMerge(String message, GitIdentity identity) async =>
      'oid';

  @override
  Future<void> setRemote(String name, String url) async {}

  @override
  Future<void> fetch({String remote = 'origin', GitCredentials? credentials})
      async {}

  @override
  Future<void> push({String remote = 'origin', GitCredentials? credentials})
      async {}

  @override
  Future<void> pullRebase() async {}

  @override
  void cancelNetwork() {}

  @override
  Future<void> dispose() async {}
}
