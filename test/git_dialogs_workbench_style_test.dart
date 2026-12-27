import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/git/git_backend.dart';
import 'package:qfli_studio_core/git/git_models.dart';
import 'package:qfli_studio_core/pages/git/git_dialogs.dart';

/// Workbench-style regression for the Git dialogs.
///
/// Every dialog surface uses the single corner radius (8, `QfliTokens.radius`)
/// and theme role colors, and each existing action keeps returning its exact
/// result. No Git action, offline gate or credential flow is re-tested here;
/// those live in `git_local_view_widget_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const radius = 8.0;

  ThemeData mintTheme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF1FCBA1),
      brightness: brightness,
    ),
  );

  Widget host(WidgetBuilder open) => MaterialApp(
    theme: mintTheme(Brightness.light),
    home: Scaffold(body: Builder(builder: open)),
  );

  Future<void> pump(WidgetTester tester, WidgetBuilder open) async {
    await tester.pumpWidget(host(open));
    await tester.pumpAndSettle();
  }

  /// The [AlertDialog] shape resolved for the dialog matching [key].
  RoundedRectangleBorder dialogShape(WidgetTester tester, String key) {
    final dialog = tester.widget<AlertDialog>(find.byKey(ValueKey(key)));
    final shape = dialog.shape;
    expect(shape, isA<RoundedRectangleBorder>(), reason: key);
    return shape! as RoundedRectangleBorder;
  }

  void expectRadius(RoundedRectangleBorder shape, String key) {
    final resolved = shape.borderRadius.resolve(TextDirection.ltr);
    expect(resolved.topLeft.x, radius, reason: key);
    expect(resolved.topRight.x, radius, reason: key);
    expect(resolved.bottomLeft.x, radius, reason: key);
    expect(resolved.bottomRight.x, radius, reason: key);
  }

  testWidgets('commit dialog uses the single radius and returns input', (
    tester,
  ) async {
    GitCommitInput? result;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          result = await showGitCommitDialog(
            context,
            title: '提交',
            confirmLabel: '提交',
            note: 'note',
          );
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(dialogShape(tester, 'git-commit-dialog'), 'git-commit-dialog');

    await tester.enterText(
      find.byKey(const ValueKey('git-commit-message')),
      'msg',
    );
    await tester.enterText(
      find.byKey(const ValueKey('git-identity-name')),
      'Ada',
    );
    await tester.enterText(
      find.byKey(const ValueKey('git-identity-email')),
      'a@b.c',
    );
    await tester.tap(find.byKey(const ValueKey('git-commit-confirm')));
    await tester.pumpAndSettle();

    expect(result?.message, 'msg');
    expect(result?.identity.name, 'Ada');
    expect(result?.identity.email, 'a@b.c');
  });

  testWidgets('commit dialog still blocks an empty message', (tester) async {
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () => showGitCommitDialog(
          context,
          title: '提交',
          confirmLabel: '提交',
          note: 'note',
        ),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('git-commit-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('git-commit-error')), findsOneWidget);
    expect(find.text('请填写提交信息'), findsOneWidget);
  });

  testWidgets('identity dialog uses the radius and returns the identity', (
    tester,
  ) async {
    GitIdentity? result;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          result = await showGitIdentityDialog(context);
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(
      dialogShape(tester, 'git-identity-dialog'),
      'git-identity-dialog',
    );

    await tester.enterText(
      find.byKey(const ValueKey('git-identity-name')),
      'Ada',
    );
    await tester.enterText(
      find.byKey(const ValueKey('git-identity-email')),
      'a@b.c',
    );
    await tester.tap(find.byKey(const ValueKey('git-identity-confirm')));
    await tester.pumpAndSettle();

    expect(result?.name, 'Ada');
    expect(result?.email, 'a@b.c');
  });

  testWidgets('diff and history dialogs use the radius', (tester) async {
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () => showGitDialog<void>(
          context: context,
          builder: (_) => const GitDiffDialog(
            path: 'a.txt',
            data: GitDiffData(patch: 'diff --git a/a.txt b/a.txt'),
          ),
        ),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expectRadius(dialogShape(tester, 'git-diff-dialog'), 'git-diff-dialog');
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () => showGitDialog<void>(
          context: context,
          builder: (_) => GitHistoryDialog(
            commits: [
              GitCommitInfo(
                oid: '0123456789',
                message: 'subject',
                authorName: 'Ada',
                authorEmail: 'a@b.c',
                time: DateTime(2026, 1, 2, 3, 4),
              ),
            ],
          ),
        ),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expectRadius(
      dialogShape(tester, 'git-history-dialog'),
      'git-history-dialog',
    );
  });

  testWidgets('branches dialog keeps checkout and create actions', (
    tester,
  ) async {
    const branches = [
      GitBranchInfo(name: 'main', current: true),
      GitBranchInfo(name: 'dev'),
      GitBranchInfo(name: 'origin/main', remote: true),
    ];

    GitBranchChoice? checkout;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          checkout = await showGitBranchesDialog(
            context,
            branches: branches,
            current: 'main',
          );
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(
      dialogShape(tester, 'git-branches-dialog'),
      'git-branches-dialog',
    );

    await tester.tap(find.byKey(const ValueKey('git-branch-dev')));
    await tester.pumpAndSettle();
    expect(checkout?.name, 'dev');
    expect(checkout?.create, isFalse);

    GitBranchChoice? created;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          created = await showGitBranchesDialog(
            context,
            branches: branches,
            current: 'main',
          );
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('git-branch-create')));
    await tester.pumpAndSettle();
    expect(created?.create, isTrue);
  });

  testWidgets('branch name dialog uses the radius and validates', (
    tester,
  ) async {
    String? result;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          result = await showGitBranchNameDialog(context);
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(
      dialogShape(tester, 'git-branch-name-dialog'),
      'git-branch-name-dialog',
    );

    // An invalid name stays open with an error.
    await tester.enterText(find.byType(TextField), 'bad name');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('git-branch-name-dialog')), findsOneWidget);
    expect(find.text('分支名不能包含空格或特殊字符'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'feature/x');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(result, 'feature/x');
  });

  testWidgets('merge dialog uses the radius and returns the ref', (
    tester,
  ) async {
    String? result;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          result = await showGitMergeDialog(
            context,
            branches: const [
              GitBranchInfo(name: 'origin/main', remote: true),
            ],
            currentBranch: 'main',
          );
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(dialogShape(tester, 'git-merge-dialog'), 'git-merge-dialog');

    await tester.tap(find.byKey(const ValueKey('git-merge-confirm')));
    await tester.pumpAndSettle();
    expect(result, 'origin/main');
  });

  testWidgets('remote dialog uses the radius and returns name and url', (
    tester,
  ) async {
    GitRemoteInput? result;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          result = await showGitRemoteDialog(context);
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(dialogShape(tester, 'git-remote-dialog'), 'git-remote-dialog');

    await tester.enterText(
      find.byKey(const ValueKey('git-remote-url')),
      'https://github.com/user/repo.git',
    );
    await tester.tap(find.byKey(const ValueKey('git-remote-save')));
    await tester.pumpAndSettle();
    expect(result?.name, 'origin');
    expect(result?.url, 'https://github.com/user/repo.git');
  });

  testWidgets('credentials dialog uses the radius and keeps all three exits', (
    tester,
  ) async {
    // Credentials.
    GitCredentialPrompt? result;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          result = await showGitCredentialsDialog(context);
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expectRadius(
      dialogShape(tester, 'git-credentials-dialog'),
      'git-credentials-dialog',
    );

    // The token field stays masked.
    final token = tester.widget<TextField>(
      find.byKey(const ValueKey('git-credential-token')),
    );
    expect(token.obscureText, isTrue);

    await tester.enterText(
      find.byKey(const ValueKey('git-credential-username')),
      'ada',
    );
    await tester.enterText(
      find.byKey(const ValueKey('git-credential-token')),
      'secret',
    );
    await tester.tap(find.byKey(const ValueKey('git-credential-use')));
    await tester.pumpAndSettle();
    expect(result?.proceed, isTrue);
    expect(result?.credentials?.username, 'ada');
    expect(result?.credentials?.token, 'secret');

    // Anonymous.
    GitCredentialPrompt? anonymous;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          anonymous = await showGitCredentialsDialog(context);
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('git-credential-anonymous')));
    await tester.pumpAndSettle();
    expect(anonymous?.proceed, isTrue);
    expect(anonymous?.credentials, isNull);

    // Cancelled.
    GitCredentialPrompt? cancelled;
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () async {
          cancelled = await showGitCredentialsDialog(context);
        },
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(cancelled?.proceed, isFalse);
  });

  testWidgets('text fields use the radius-8 outline border', (tester) async {
    await pump(
      tester,
      (context) => FilledButton(
        onPressed: () => showGitCredentialsDialog(context),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('git-credential-username')),
    );
    final border = field.decoration?.border;
    expect(border, isA<OutlineInputBorder>());
    final outline = border! as OutlineInputBorder;
    expect(outline.borderRadius.resolve(TextDirection.ltr).topLeft.x, radius);
  });
}
