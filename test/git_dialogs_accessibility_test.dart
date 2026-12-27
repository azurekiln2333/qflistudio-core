import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/git/git_models.dart';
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

  /// Rect of every currently enabled, hit-testable button and ListTile.
  Iterable<Rect> targetRects(WidgetTester tester) sync* {
    for (final type in [TextButton, FilledButton, ListTile]) {
      for (final element in find.byType(type).evaluate()) {
        final widget = element.widget;
        final enabled = switch (widget) {
          TextButton b => b.onPressed != null,
          FilledButton b => b.onPressed != null,
          ListTile t => t.enabled && t.onTap != null,
          _ => false,
        };
        if (enabled) yield tester.getRect(find.byWidget(widget));
      }
    }
  }

  group('keyboard focus order', () {
    Future<void> tab(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }

    /// The [ValueKey] of the [TextField] or button that currently owns focus.
    ///
    /// [TextField.autofocus] focuses the internal [EditableText], which does
    /// not carry the field's key, so the lookup walks up the element tree.
    String? focusedKey(WidgetTester tester) {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context is! Element) return null;
      String? found;
      context.visitAncestorElements((ancestor) {
        final key = ancestor.widget.key;
        if (found == null && key is ValueKey<String>) found = key.value;
        return found == null;
      });
      // The focus node itself may carry the key (e.g. a button).
      final selfKey = context.widget.key;
      if (selfKey is ValueKey<String>) return selfKey.value;
      return found;
    }

    testWidgets('commit dialog tabs through fields then actions', (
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
      );

      // autofocus lands on the message field.
      expect(focusedKey(tester), 'git-commit-message');

      final seen = <String>[];
      for (var i = 0; i < 8; i++) {
        await tab(tester);
        final key = focusedKey(tester);
        if (key != null) seen.add(key);
      }
      // Name and email fields are reachable by keyboard, before the actions.
      expect(seen, containsAll(<String>['git-identity-name', 'git-identity-email']));
      expect(
        seen.indexOf('git-identity-name'),
        lessThan(seen.indexOf('git-identity-email')),
      );
      expect(seen, contains('git-commit-confirm'));
      // Confirm comes after the fields.
      expect(
        seen.indexOf('git-commit-confirm'),
        greaterThan(seen.indexOf('git-identity-email')),
      );
    });

    testWidgets('credentials dialog tabs username then token then actions', (
      tester,
    ) async {
      await pumpDialog(tester, showGitCredentialsDialog);
      expect(focusedKey(tester), 'git-credential-username');

      final seen = <String>[];
      for (var i = 0; i < 8; i++) {
        await tab(tester);
        final key = focusedKey(tester);
        if (key != null) seen.add(key);
      }
      expect(
        seen,
        containsAll(<String>[
          'git-credential-token',
          'git-credential-anonymous',
          'git-credential-use',
        ]),
      );
      expect(
        seen.indexOf('git-credential-token'),
        lessThan(seen.indexOf('git-credential-use')),
      );
    });
  });

  group('credential masking', () {
    testWidgets('token field masks text and disables assistive input', (
      tester,
    ) async {
      await pumpDialog(tester, showGitCredentialsDialog);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('git-credential-token')),
      );
      expect(field.obscureText, isTrue);
      expect(field.enableSuggestions, isFalse);
      expect(field.autocorrect, isFalse);
      // The username stays visible and assistive input is untouched.
      final username = tester.widget<TextField>(
        find.byKey(const ValueKey('git-credential-username')),
      );
      expect(username.obscureText, isFalse);
    });

    testWidgets('the masked token never reaches the semantics tree', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpDialog(tester, showGitCredentialsDialog);
        await tester.enterText(
          find.byKey(const ValueKey('git-credential-token')),
          'super-secret-token',
        );
        await tester.pump();
        expect(
          find.bySemanticsLabel(RegExp('super-secret-token')),
          findsNothing,
        );
      } finally {
        handle.dispose();
      }
    });
  });

  group('button semantics', () {
    testWidgets('dialog is announced as a modal route for screen readers', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpDialog(tester, showGitCredentialsDialog);
        // The modal route owns scopesRoute/namesRoute. Walk up the
        // semantics tree from the dialog and collect ancestor flags.
        SemanticsNode? current = tester.getSemantics(
          find.byKey(const ValueKey('git-credentials-dialog')),
        );
        var scoped = false;
        var named = false;
        while (current != null) {
          scoped = scoped || current.hasFlag(SemanticsFlag.scopesRoute);
          named = named || current.hasFlag(SemanticsFlag.namesRoute);
          current = current.parent;
        }
        expect(scoped, isTrue);
        expect(named, isTrue);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('action buttons expose button semantics and a tap action', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpDialog(tester, showGitCredentialsDialog);
        for (final key in const [
          'git-credential-anonymous',
          'git-credential-use',
        ]) {
          final node = tester.getSemantics(find.byKey(ValueKey(key)));
          expect(node.hasFlag(SemanticsFlag.isButton), isTrue, reason: key);
          expect(node.hasAction(SemanticsAction.tap), isTrue, reason: key);
          expect(node.hasFlag(SemanticsFlag.hasEnabledState), isTrue, reason: key);
          expect(node.hasFlag(SemanticsFlag.isEnabled), isTrue, reason: key);
        }
      } finally {
        handle.dispose();
      }
    });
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
      for (final rect in targetRects(tester)) {
        expect(rect.height, greaterThanOrEqualTo(minTarget));
        expect(rect.width, greaterThanOrEqualTo(minTarget));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('branch list tiles meet 48dp on a padded platform', (
      tester,
    ) async {
      await pumpDialog(
        tester,
        (context) => showGitBranchesDialog(
          context,
          branches: const [
            GitBranchInfo(name: 'main', current: true),
            GitBranchInfo(name: 'dev'),
            GitBranchInfo(name: 'origin/main', remote: true),
          ],
          current: 'main',
        ),
        platform: TargetPlatform.android,
      );
      for (final rect in targetRects(tester)) {
        expect(rect.height, greaterThanOrEqualTo(minTarget));
      }
      expect(tester.takeException(), isNull);
    });
  });
}
