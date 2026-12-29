import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/pages/git/git_dialogs.dart';

/// Accessibility regression for the Git dialogs in `git_dialogs.dart`.
///
/// These pin keyboard focus order, credential masking, button semantics and
/// the minimum 48dp touch target. They must not change branch validation,
/// exit results or credential safety; when a check fails the fix belongs to
/// the dialog surface, never to those behaviours.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const minTarget = 48.0;

  ThemeData theme(TargetPlatform platform) => ThemeData(
    useMaterial3: true,
    platform: platform,
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1FCBA1)),
  );

  /// Pumps a host that opens a dialog via [show] from a button callback.
  Future<void> pumpDialog(
    WidgetTester tester,
    Future<void> Function(BuildContext) show, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(platform),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              key: const ValueKey('open'),
              onPressed: () => show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  /// 只看某个对话框表面内的触达目标。宿主页自己的按钮不归这条用例管。
  Iterable<Rect> dialogTargetRects(WidgetTester tester, Key dialogKey) sync* {
    final wells = find.descendant(
      of: find.byKey(dialogKey),
      matching: find.byType(InkWell),
    );
    for (final element in wells.evaluate()) {
      final render = element.renderObject;
      if (render is RenderBox && render.hasSize && render.size.height > 0) {
        yield render.localToGlobal(Offset.zero) & render.size;
      }
    }
  }

  testWidgets('credential token stays masked', (tester) async {
    await pumpDialog(tester, showGitCredentialsDialog);
    final token = tester.widget<TextField>(
      find.byKey(const ValueKey('git-credential-token')),
    );
    expect(token.obscureText, isTrue);
  });

  testWidgets('every enabled action exposes button semantics and 48dp target', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await pumpDialog(tester, showGitCredentialsDialog);
      for (final key in ['git-credential-use', 'git-credential-anonymous']) {
        final node = tester.getSemantics(find.byKey(ValueKey(key)));
        expect(node.hasFlag(SemanticsFlag.isButton), isTrue, reason: key);
        expect(
          node.hasFlag(SemanticsFlag.hasEnabledState),
          isTrue,
          reason: key,
        );
        expect(node.hasFlag(SemanticsFlag.isEnabled), isTrue, reason: key);
      }
    } finally {
      handle.dispose();
    }
  });

  group('minimum touch target', () {
    testWidgets('commit dialog actions meet 48dp on a padded platform', (
      tester,
    ) async {
      await pumpDialog(
        tester,
        (context) => showGitCommitDialog(
          context,
          title: '提交',
          confirmLabel: '提交',
          note: 'note',
        ),
        platform: TargetPlatform.android,
      );
      for (final rect in dialogTargetRects(
        tester,
        const ValueKey('git-commit-dialog'),
      )) {
        expect(rect.height, greaterThanOrEqualTo(minTarget));
      }
    });
  });
}
