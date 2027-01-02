import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/git/git_backend.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/git/git_local_view.dart';
import 'package:qfli_studio_core/pages/git/git_push_permission.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/trellis/trellis_project.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workbench/remote_sync_status.dart';

import 'support/fake_harness_host.dart';

void main() {
  Project makeProject({required String path, String name = 'MintApp'}) =>
      Project(
        id: 'p-mint',
        name: name,
        path: path,
        createdAt: DateTime.utc(2026, 1, 1),
        lastOpenedAt: DateTime.utc(2026, 1, 2),
        language: 'dart',
        type: 'dart',
      );

  group('diagnoseGitPushPermissionIssue', () {
    test('detects missing workflow scope', () {
      final issue = diagnoseGitPushPermissionIssue(
        'refusing to allow an OAuth App to create or update workflow '
        '`.github/workflows/ci.yml` without `workflow` scope',
      );
      expect(issue, isNotNull);
      expect(issue!.kind, GitPushBlockKind.missingWorkflowPermission);
      expect(issue.missingPermission, contains('workflow'));
    });

    test('detects protected branch / GH006 rejection', () {
      final issue = diagnoseGitPushPermissionIssue(
        'remote: error: GH006: Protected branch update failed for refs/heads/main.',
      );
      expect(issue, isNotNull);
      expect(issue!.kind, GitPushBlockKind.branchProtected);
      expect(issue.title, contains('分支受保护'));
    });

    test('detects missing repository write permission (403)', () {
      final issue = diagnoseGitPushPermissionIssue(
        'remote: Permission to azurekiln2333/demo.git denied to octocat. (403)',
      );
      expect(issue, isNotNull);
      expect(issue!.kind, GitPushBlockKind.missingRepoWritePermission);
      expect(issue.missingPermission, contains('repo'));
    });

    test('detects authentication failure via authKind', () {
      final issue = diagnoseGitPushPermissionIssue(
        'remote rejected credentials',
        errorKind: GitOperationException.authKind,
      );
      expect(issue, isNotNull);
      expect(issue!.kind, GitPushBlockKind.authenticationRequired);
    });

    test('returns null for ordinary network timeout', () {
      expect(
        diagnoseGitPushPermissionIssue('Connection timed out after 30s'),
        isNull,
      );
    });
  });

  group('Project Open Page tab structure and responsive layout', () {
    testWidgets(
      'desktop shows its tabs in a row under the title, hides 构建/上线, defaults to 事情 with split toggle',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/mint-desktop'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
          initialSessions: [
            fakeSession(
              hostId: 'local',
              id: 's-wait',
              title: '确认登录文案',
              status: HarnessSessionStatus.blocked,
              cwd: root,
              updatedAt: DateTime.utc(2026, 1, 5),
            ),
            fakeSession(
              hostId: 'local',
              id: 's-run',
              title: '修复暗色主题',
              status: HarnessSessionStatus.working,
              cwd: root,
              updatedAt: DateTime.utc(2026, 1, 4),
            ),
            fakeSession(
              hostId: 'local',
              id: 's-done',
              title: '初始化目录结构',
              status: HarnessSessionStatus.done,
              cwd: root,
              updatedAt: DateTime.utc(2026, 1, 3),
            ),
          ],
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());
        final modes = <ProjectWorkbenchMode>[];

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: root),
              hub: hub,
              branch: 'main',
              onBackProjects: () {},
              onOpenFile: (_) {},
              onModeChanged: modes.add,
              onStartConversation: (_) {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // The desktop tab row is there; the mobile strip is absent.
        expect(
          find.byKey(ProjectWorkbenchView.desktopTabListKey),
          findsOneWidget,
        );
        expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsNothing);

        // Only 4 visible tabs; 构建 and 上线 must NOT be displayed.
        expect(find.byKey(ProjectWorkbenchView.thingsTabKey), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.codeTabKey), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.backupTabKey), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.runtimeTabKey), findsOneWidget);
        expect(find.text('构建'), findsNothing);
        expect(find.text('上线'), findsNothing);

        // Default view is 「事情」 with grouped task list + right conversation panel.
        expect(modes, [ProjectWorkbenchMode.conversation]);
        expect(find.byType(HubSessionView), findsOneWidget);
        expect(
          find.byKey(ProjectWorkbenchView.waitingSectionKey),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.runningSectionKey),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.completedSectionKey),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.sessionItemKey('s-wait')),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.sessionItemKey('s-run')),
          findsOneWidget,
        );
        // Completed section is collapsed by default.
        expect(find.text('做完的（收起）'), findsOneWidget);
        expect(
          find.byKey(ProjectWorkbenchView.sessionItemKey('s-done')),
          findsNothing,
        );

        // Expanding 「做完的（收起）」 reveals completed items.
        await tester.tap(find.byKey(ProjectWorkbenchView.completedToggleKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ProjectWorkbenchView.sessionItemKey('s-done')),
          findsOneWidget,
        );

        // Top-right split-screen toggle switches between split and conversation.
        expect(find.byKey(ProjectWorkbenchView.splitToggleKey), findsOneWidget);
        await tester.tap(find.byKey(ProjectWorkbenchView.splitToggleKey));
        await tester.pumpAndSettle();
        expect(modes.last, ProjectWorkbenchMode.split);
        expect(find.text('退出分屏'), findsOneWidget);

        await tester.tap(find.byKey(ProjectWorkbenchView.splitToggleKey));
        await tester.pumpAndSettle();
        expect(modes.last, ProjectWorkbenchMode.conversation);
        expect(tester.takeException(), isNull);
      },
    );

    // The main card of a 1360, a 900 (minimum) and a 768 (upright tablet)
    // wide window.
    for (final width in [860.0, 836.0, 690.0]) {
      testWidgets(
        'the tabs run from left to right above full-width content at $width',
        (tester) async {
          tester.view.physicalSize = Size(width, 500);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final root = p.normalize(p.absolute('work/mint-tabs'));
          const longTitle = '把清单导出成能发给朋友的一张长图，顺便把每一天的行李都分好组再排个先后';
          final host = FakeHarnessHost(
            id: 'local',
            label: '本机',
            kind: HarnessHostKind.local,
            initialSessions: [
              for (final id in ['s1', 's2'])
                fakeSession(
                  hostId: 'local',
                  id: id,
                  title: '$longTitle $id',
                  status: HarnessSessionStatus.working,
                  cwd: root,
                ),
            ],
          );
          final hub = HarnessHub(hosts: [host], desktop: true);
          addTearDown(() async => hub.dispose());
          final editorKey = GlobalKey<_KeepAliveEditorProbeState>();

          await tester.pumpWidget(
            _wrap(
              ProjectWorkbenchView(
                project: makeProject(
                  path: root,
                  name: 'a-project-with-a-rather-long-name-for-one-row',
                ),
                hub: hub,
                branch: 'feature/a-branch-with-a-rather-long-name-for-one-row',
                gitBackend: _FakeGitBackend(
                  root: root,
                  snapshotValue: const GitSnapshot(
                    isRepository: true,
                    branch: 'main',
                    oid: 'abc1234',
                  ),
                ),
                embeddedEditorHost: _KeepAliveEditorProbe(key: editorKey),
                onBackProjects: () {},
                onOpenFile: (_) {},
                onModeChanged: (_) {},
                onStartConversation: (_) {},
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));

          const tabs = [
            ProjectWorkbenchView.thingsTabKey,
            ProjectWorkbenchView.codeTabKey,
            ProjectWorkbenchView.backupTabKey,
            ProjectWorkbenchView.runtimeTabKey,
          ];
          expect(
            find.byKey(ProjectWorkbenchView.mobileTabBarKey),
            findsNothing,
          );
          expect(
            find.byKey(ProjectWorkbenchView.sessionSwitcherKey),
            findsOneWidget,
          );
          final places = [
            for (final tab in tabs) tester.getRect(find.byKey(tab)),
          ];
          for (var i = 1; i < places.length; i++) {
            expect(places[i].top, places.first.top);
            expect(places[i].left, greaterThan(places[i - 1].right));
          }
          expect(
            tester.getRect(find.byKey(ProjectWorkbenchView.backKey)).bottom,
            lessThan(places.first.top),
          );
          // The tab says it already, so no title repeats it.
          expect(find.text('事情'), findsOneWidget);

          final editor = editorKey.currentState;
          expect(editor, isNotNull);
          for (final tab in [
            ...tabs.reversed,
            ProjectWorkbenchView.codeTabKey,
          ]) {
            await tester.tap(find.byKey(tab));
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
            // Switching never moves the row and never reopens the editor.
            expect([
              for (final tab in tabs) tester.getRect(find.byKey(tab)),
            ], places);
            expect(editorKey.currentState, same(editor));
          }
          expect(find.text('代码'), findsOneWidget);
          expect(
            find.byKey(ProjectWorkbenchView.codeViewGitButtonKey),
            findsOneWidget,
          );
          final content = tester.getRect(find.byType(_KeepAliveEditorProbe));
          expect(content.left, 0);
          expect(content.right, width);
        },
      );
    }

    testWidgets('keeps the corner free for a button of the shell', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(972, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final hub = HarnessHub(hosts: const [], desktop: true);
      addTearDown(() async => hub.dispose());

      await tester.pumpWidget(
        _wrap(
          ProjectWorkbenchView(
            project: makeProject(path: p.absolute('work/mint-corner')),
            hub: hub,
            topBarInset: 68,
            onBackProjects: () {},
            onOpenFile: (_) {},
            onModeChanged: (_) {},
            onStartConversation: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.getRect(find.byKey(ProjectWorkbenchView.splitToggleKey)).right,
        972 - 68,
      );
    });

    testWidgets('reads the branch itself when the shell passes none', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = (await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('qfli_open_branch_');
        await Directory(p.join(dir.path, '.git')).create();
        await File(
          p.join(dir.path, '.git', 'HEAD'),
        ).writeAsString('ref: refs/heads/trip-export\n');
        return dir;
      }))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => dir.delete(recursive: true));
      });
      final hub = HarnessHub(hosts: const [], desktop: true);
      addTearDown(() async => hub.dispose());

      await tester.pumpWidget(
        _wrap(
          ProjectWorkbenchView(
            project: makeProject(path: dir.path),
            hub: hub,
            onBackProjects: () {},
            onOpenFile: (_) {},
            onModeChanged: (_) {},
            onStartConversation: (_) {},
          ),
        ),
      );
      final branch = find.text('trip-export');
      for (var i = 0; i < 50 && branch.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(branch, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'mobile shows horizontal scrollable tabs and tapping 代码 enters editor',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/mint-mobile'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: false);
        addTearDown(() async => hub.dispose());
        var editorEnteredCount = 0;

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: root),
              hub: hub,
              onBackProjects: () {},
              onOpenFile: (_) {},
              onModeChanged: (_) {},
              onStartConversation: (_) {},
              onOpenEditor: () => editorEnteredCount++,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(ProjectWorkbenchView.mobileTabBarKey),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.desktopTabListKey),
          findsNothing,
        );
        expect(find.text('构建'), findsNothing);
        expect(find.text('上线'), findsNothing);

        // Tapping 「代码」 on mobile enters the single retained editor.
        await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
        await tester.pump(const Duration(milliseconds: 200));
        expect(editorEnteredCount, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Trellis task cards in 「事情」', () {
    testWidgets(
      'renders .trellis tasks directly as cards grouped by status and opens docs',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('qfli_trellis_open_page_'),
        ))!;
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => tempDir.delete(recursive: true));
        });

        await tester.runAsync(() async {
          final trellis = Directory(p.join(tempDir.path, '.trellis'));
          await trellis.create(recursive: true);
          await File(
            p.join(trellis.path, 'workflow.md'),
          ).writeAsString('# Workflow\n');

          final planningDir = Directory(
            p.join(trellis.path, 'tasks', '01-plan-ui'),
          );
          await planningDir.create(recursive: true);
          await File(p.join(planningDir.path, 'task.json')).writeAsString(
            jsonEncode({
              'id': '01-plan-ui',
              'title': '评审项目打开页方案',
              'description': '确认页签与分组展示',
              'status': 'planning',
            }),
          );
          await File(p.join(planningDir.path, 'prd.md')).writeAsString('# PRD');

          final progressDir = Directory(
            p.join(trellis.path, 'tasks', '02-build-cards'),
          );
          await progressDir.create(recursive: true);
          await File(p.join(progressDir.path, 'task.json')).writeAsString(
            jsonEncode({
              'id': '02-build-cards',
              'title': '实现 Trellis 任务卡片',
              'status': 'in_progress',
            }),
          );

          final doneDir = Directory(p.join(trellis.path, 'tasks', '03-done'));
          await doneDir.create(recursive: true);
          await File(p.join(doneDir.path, 'task.json')).writeAsString(
            jsonEncode({
              'id': '03-done',
              'title': '清理旧图标',
              'status': 'completed',
            }),
          );
        });

        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());
        final openedFiles = <String>[];

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: tempDir.path),
              hub: hub,
              onBackProjects: () {},
              onOpenFile: openedFiles.add,
              onModeChanged: (_) {},
              onStartConversation: (_) {},
            ),
          ),
        );

        for (var i = 0; i < 30; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
          if (find.text('评审项目打开页方案').evaluate().isNotEmpty) break;
        }

        expect(
          find.byKey(ProjectWorkbenchView.trellisTaskCardKey('01-plan-ui')),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.trellisTaskCardKey('02-build-cards')),
          findsOneWidget,
        );
        // Completed trellis task stays collapsed initially.
        expect(
          find.byKey(ProjectWorkbenchView.trellisTaskCardKey('03-done')),
          findsNothing,
        );

        // Tapping prd.md chip opens the file via onOpenFile.
        await tester.tap(find.text('prd.md'));
        await tester.pump();
        expect(openedFiles, [
          p.join(tempDir.path, '.trellis/tasks/01-plan-ui/prd.md'),
        ]);

        // Expanding completed reveals the completed trellis task card.
        await tester.tap(find.byKey(ProjectWorkbenchView.completedToggleKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ProjectWorkbenchView.trellisTaskCardKey('03-done')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Not-downloaded & Push-permission states', () {
    testWidgets(
      'not-downloaded project keeps 事情 viewable and shows download prompt in 代码',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/remote-only'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
          initialSessions: [
            fakeSession(
              hostId: 'local',
              id: 's1',
              title: '云端讨论',
              status: HarnessSessionStatus.working,
              cwd: root,
            ),
          ],
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());
        var downloadTapped = 0;

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: root),
              hub: hub,
              localCopyStatus: LocalCopyStatus.notDownloaded,
              onBackProjects: () {},
              onOpenFile: (_) {},
              onModeChanged: (_) {},
              onStartConversation: (_) {},
              onDownloadProject: () => downloadTapped++,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // 「事情」 remains viewable as normal.
        expect(find.text('云端讨论'), findsOneWidget);
        expect(find.byType(HubSessionView), findsOneWidget);

        // Switch to 「代码」: shows download prompt + solid green white-text button.
        await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ProjectWorkbenchView.notDownloadedCodeKey),
          findsOneWidget,
        );
        final downloadButton = tester.widget<FilledButton>(
          find.byKey(ProjectWorkbenchView.downloadProjectButtonKey),
        );
        expect(
          downloadButton.style?.foregroundColor?.resolve({}),
          const QfliTokens.light().onBrand,
        );
        expect(
          downloadButton.style?.backgroundColor?.resolve({}),
          const QfliTokens.light().brand,
        );

        await tester.tap(
          find.byKey(ProjectWorkbenchView.downloadProjectButtonKey),
        );
        await tester.pump();
        expect(downloadTapped, 1);
      },
    );

    testWidgets(
      '代码 tab preserves GitLocalRepositoryView and shows missing permission + 去授权 on push failure',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/protected-repo'));
        final backend = _FakeGitBackend(
          root: root,
          snapshotValue: const GitSnapshot(
            isRepository: true,
            branch: 'main',
            oid: 'abc1234',
            remotes: [
              GitRemoteInfo(
                name: 'origin',
                url: 'https://github.com/azurekiln2333/demo.git',
              ),
            ],
          ),
          pushError: const GitOperationException(
            'remote: error: GH006: Protected branch update failed for refs/heads/main.',
          ),
        );
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());
        var authorizeTapped = 0;
        var openEditorTapped = 0;

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: root),
              hub: hub,
              gitBackend: backend,
              onBackProjects: () {},
              onOpenFile: (_) {},
              onModeChanged: (_) {},
              onStartConversation: (_) {},
              onOpenEditor: () => openEditorTapped++,
              onAuthorize: () => authorizeTapped++,
            ),
            dark: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
        await tester.pumpAndSettle();

        // GitLocalRepositoryView is preserved inside 「代码」.
        expect(find.byType(GitLocalRepositoryView), findsOneWidget);

        // Single-instance editor trigger button works and uses white-on-green.
        final openEditorButton = tester.widget<FilledButton>(
          find.byKey(ProjectWorkbenchView.openEditorKey),
        );
        expect(
          openEditorButton.style?.foregroundColor?.resolve({}),
          const QfliTokens.dark().onBrand,
        );
        await tester.tap(find.byKey(ProjectWorkbenchView.openEditorKey));
        await tester.pump();
        expect(openEditorTapped, 1);

        // Trigger push -> stops cleanly with protected-branch explanation + 「去授权」 button.
        final pushButton = find.byKey(const ValueKey('git-push'));
        await tester.ensureVisible(pushButton);
        await tester.tap(pushButton);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('git-push-permission-banner')),
          findsOneWidget,
        );
        expect(find.textContaining('分支受保护'), findsWidgets);
        final authButtonFinder = find.byKey(
          const ValueKey('git-authorize-button'),
        );
        expect(authButtonFinder, findsOneWidget);
        expect(find.text('去授权'), findsOneWidget);

        await tester.ensureVisible(authButtonFinder);
        await tester.tap(authButtonFinder);
        await tester.pump();
        expect(authorizeTapped, 1);
      },
    );
  });

  group('Backup & Runtime partial data views', () {
    testWidgets('renders 备份 mirrors and 在哪跑 hosts from real data', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final root = p.normalize(p.absolute('work/mint-partial'));
      final host = FakeHarnessHost(
        id: 'local',
        label: '我的电脑',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: '重构项目页',
            status: HarnessSessionStatus.working,
            cwd: root,
          ),
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(() async => hub.dispose());

      await tester.pumpWidget(
        _wrap(
          ProjectWorkbenchView(
            project: makeProject(path: root),
            hub: hub,
            accountProject: const AccountProjectContent(
              name: 'MintApp',
              primary: AccountRemote(
                provider: 'github',
                url: 'https://github.com/azurekiln2333/mint-app.git',
              ),
              mirrors: [
                AccountRemote(
                  provider: 'gitee',
                  url: 'https://gitee.com/azurekiln2333/mint-app.git',
                ),
              ],
              defaultBranch: 'main',
            ),
            onBackProjects: () {},
            onOpenFile: (_) {},
            onModeChanged: (_) {},
            onStartConversation: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Switch to 「备份」.
      await tester.tap(find.byKey(ProjectWorkbenchView.backupTabKey));
      await tester.pumpAndSettle();
      expect(find.byKey(ProjectWorkbenchView.backupPanelKey), findsOneWidget);
      expect(find.textContaining('github'), findsWidgets);
      expect(find.textContaining('gitee'), findsWidgets);

      // Switch to 「在哪跑」.
      await tester.tap(find.byKey(ProjectWorkbenchView.runtimeTabKey));
      await tester.pumpAndSettle();
      expect(find.byKey(ProjectWorkbenchView.runtimePanelKey), findsOneWidget);
      expect(find.text('我的电脑'), findsOneWidget);
      expect(find.text('当前项目 1 个会话'), findsOneWidget);
    });

    testWidgets('备份 lists the repository remotes without account data', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final hub = HarnessHub(hosts: const [], desktop: true);
      addTearDown(() async => hub.dispose());
      const urls = {
        'origin': 'https://user:secret@github.com/me/mint.git',
        'gitee': 'git@gitee.com:me/mint.git',
      };
      final inspector = RemoteSyncInspector(
        runner: (cwd, args) async => (
          code: 0,
          out: args.length == 1 ? urls.keys.join('\n') : urls[args.last]!,
          err: '',
        ),
      );

      await tester.pumpWidget(
        _wrap(
          ProjectWorkbenchView(
            project: makeProject(
              path: p.normalize(p.absolute('work/mint-remotes')),
            ),
            hub: hub,
            remotesInspector: inspector,
            onBackProjects: () {},
            onOpenFile: (_) {},
            onModeChanged: (_) {},
            onStartConversation: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(ProjectWorkbenchView.backupTabKey));
      await tester.pumpAndSettle();

      expect(find.text('主仓库 · origin'), findsOneWidget);
      expect(find.text('github.com/me/mint.git'), findsOneWidget);
      expect(find.text('其他远端 · gitee'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      expect(find.textContaining('暂无备份仓库配置'), findsNothing);
    });

    testWidgets('a narrow split keeps the conversation readable', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(820, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final root = p.normalize(p.absolute('work/mint-split'));
      final host = FakeHarnessHost(
        id: 'local',
        label: '本机',
        kind: HarnessHostKind.local,
        initialSessions: [
          fakeSession(
            hostId: 'local',
            id: 's1',
            title: '窄窗口分屏',
            status: HarnessSessionStatus.working,
            cwd: root,
          ),
        ],
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(() async => hub.dispose());

      await tester.pumpWidget(
        _wrap(
          ProjectWorkbenchView(
            project: makeProject(path: root),
            hub: hub,
            onBackProjects: () {},
            onOpenFile: (_) {},
            onModeChanged: (_) {},
            onStartConversation: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final waiting = find.byKey(ProjectWorkbenchView.waitingSectionKey);
      expect(waiting, findsOneWidget);

      await tester.tap(find.byKey(ProjectWorkbenchView.splitToggleKey));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(waiting, findsNothing);
      expect(
        tester.getSize(find.byType(HubSessionView)).width,
        greaterThan(300),
      );

      await tester.tap(find.byKey(ProjectWorkbenchView.splitToggleKey));
      await tester.pump(const Duration(milliseconds: 300));
      expect(waiting, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Embedded editor inside desktop 「代码」 tab', () {
    testWidgets(
      'keeps outer project header and tabs persistently visible, preserves single editor instance across tab switches, and supports Editor/Git switch',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/mint-embedded'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
          initialSessions: [
            fakeSession(
              hostId: 'local',
              id: 's1',
              title: '嵌入编辑器验证',
              status: HarnessSessionStatus.working,
              cwd: root,
            ),
          ],
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());
        final backend = _FakeGitBackend(
          root: root,
          snapshotValue: const GitSnapshot(
            isRepository: true,
            branch: 'main',
            oid: 'abc1234',
          ),
        );
        var openEditorCalls = 0;
        final modes = <ProjectWorkbenchMode>[];
        final openedFiles = <String>[];
        final editorKey = GlobalKey<_KeepAliveEditorProbeState>();

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: root, name: 'MintEmbedded'),
              hub: hub,
              branch: 'main',
              gitBackend: backend,
              embeddedEditorHost: _KeepAliveEditorProbe(key: editorKey),
              onBackProjects: () {},
              onOpenFile: openedFiles.add,
              onModeChanged: modes.add,
              onStartConversation: (_) {},
              onOpenEditor: () => openEditorCalls++,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // Starts on 「事情」; embedded editor is mounted offstage (keep-alive).
        expect(find.byType(_KeepAliveEditorProbe), findsNothing);
        expect(
          find.byType(_KeepAliveEditorProbe, skipOffstage: false),
          findsOneWidget,
        );
        final initialState = editorKey.currentState!;
        final initialInstanceId = initialState.instanceId;

        // Tap 「代码」: embeds editor inside the Code tab without covering outer header/tabs.
        await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
        await tester.pumpAndSettle();
        expect(openEditorCalls, 1);
        expect(modes.last, ProjectWorkbenchMode.code);
        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.openEditorKey), findsNothing);
        expect(
          find.byKey(ProjectWorkbenchView.codeViewEditorButtonKey),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectWorkbenchView.codeViewGitButtonKey),
          findsOneWidget,
        );

        // Outer project header and all 4 tabs remain persistently visible.
        expect(find.byKey(ProjectWorkbenchView.backKey), findsOneWidget);
        expect(find.text('MintEmbedded'), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.thingsTabKey), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.codeTabKey), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.backupTabKey), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.runtimeTabKey), findsOneWidget);

        // Toggle to Git sub-view inside 「代码」 tab: GitLocalRepositoryView appears
        // while the embedded editor instance stays alive offstage.
        await tester.tap(find.byKey(ProjectWorkbenchView.codeViewGitButtonKey));
        await tester.pumpAndSettle();
        expect(find.byType(GitLocalRepositoryView), findsOneWidget);
        expect(find.byType(_KeepAliveEditorProbe), findsNothing);
        expect(editorKey.currentState, same(initialState));

        // Switch back to 「事情」 and 「备份」: editor stays alive, never recreated.
        await tester.tap(find.byKey(ProjectWorkbenchView.thingsTabKey));
        await tester.pump(const Duration(milliseconds: 200));
        expect(modes.last, ProjectWorkbenchMode.conversation);
        expect(editorKey.currentState, same(initialState));

        await tester.tap(find.byKey(ProjectWorkbenchView.backupTabKey));
        await tester.pumpAndSettle();
        expect(find.byKey(ProjectWorkbenchView.backupPanelKey), findsOneWidget);
        expect(editorKey.currentState, same(initialState));

        // Switch back to 「代码」: exact same editor instance is revealed.
        await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
        await tester.pumpAndSettle();
        expect(openEditorCalls, 2);
        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        expect(editorKey.currentState, same(initialState));
        expect(editorKey.currentState!.instanceId, initialInstanceId);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'works cleanly at 720px desktop threshold and switches to embedded Code tab when opening a file from 事情',
      (tester) async {
        tester.view.physicalSize = const Size(720, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/mint-narrow-desktop'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());
        final openedFiles = <String>[];

        const trellis = TrellisProject(
          root: 'work/mint-narrow-desktop',
          developer: 'alice',
          tasks: [
            TrellisTask(
              dirName: '01-doc',
              id: '01-doc',
              title: '查看设计稿',
              description: '',
              status: 'planning',
              docs: [
                TrellisTaskDoc(
                  name: 'design.md',
                  relativePath: '.trellis/tasks/01-doc/design.md',
                  exists: true,
                ),
              ],
            ),
          ],
          currentTask: null,
          specIndexes: [],
        );

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: root, name: 'NarrowDesk'),
              hub: hub,
              trellisProject: trellis,
              embeddedEditorHost: const _KeepAliveEditorProbe(),
              onBackProjects: () {},
              onOpenFile: openedFiles.add,
              onModeChanged: (_) {},
              onStartConversation: (_) {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // Tapping design.md switches directly to 「代码」 with the embedded editor visible.
        await tester.tap(find.text('design.md'));
        await tester.pumpAndSettle();

        expect(openedFiles, [p.join(root, '.trellis/tasks/01-doc/design.md')]);
        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        expect(find.text('NarrowDesk'), findsOneWidget);
        expect(find.byKey(ProjectWorkbenchView.thingsTabKey), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mounting with editorActive: true opens directly on 代码 tab with embedded editor visible',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final rootA = p.normalize(p.absolute('work/resume-editor-a'));
        final rootB = p.normalize(p.absolute('work/resume-editor-b'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        addTearDown(() async => hub.dispose());

        final reportedModes = <ProjectWorkbenchMode>[];
        var openEditorCalls = 0;

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: rootA, name: 'RepoA'),
              hub: hub,
              embeddedEditorHost: const _KeepAliveEditorProbe(),
              editorActive: true,
              onBackProjects: () {},
              onOpenFile: (_) {},
              onOpenEditor: () => openEditorCalls++,
              onModeChanged: reportedModes.add,
              onStartConversation: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Embedded editor must be on-stage immediately when editorActive is true.
        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        // Must report code mode rather than conversation (which would minimize the editor).
        expect(reportedModes, [ProjectWorkbenchMode.code]);
        expect(openEditorCalls, 0);

        // Switching to another project while editorActive stays true keeps 代码 active.
        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              project: makeProject(path: rootB, name: 'RepoB'),
              hub: hub,
              embeddedEditorHost: const _KeepAliveEditorProbe(),
              editorActive: true,
              onBackProjects: () {},
              onOpenFile: (_) {},
              onOpenEditor: () => openEditorCalls++,
              onModeChanged: reportedModes.add,
              onStartConversation: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        expect(reportedModes, [ProjectWorkbenchMode.code]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mobile header and 4 tab chips keep consistent size, padding, and outline border across all tabs including 代码',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/mint-mobile-chrome'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: false);
        addTearDown(() async => hub.dispose());

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              phonePage: true,
              project: makeProject(path: root, name: 'MintMobile'),
              hub: hub,
              embeddedEditorHost: const _KeepAliveEditorProbe(),
              onBackProjects: () {},
              onOpenFile: (_) {},
              onModeChanged: (_) {},
              onStartConversation: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final baselineTabBarRect = tester.getRect(
          find.byKey(ProjectWorkbenchView.mobileTabBarKey),
        );
        final baselineBackRect = tester.getRect(
          find.byKey(ProjectWorkbenchView.backKey),
        );
        final tabKeys = [
          ProjectWorkbenchView.thingsTabKey,
          ProjectWorkbenchView.codeTabKey,
          ProjectWorkbenchView.backupTabKey,
          ProjectWorkbenchView.runtimeTabKey,
        ];
        final tokens = const QfliTokens.light();

        void assertConsistentChrome(ValueKey<String> activeTabKey) {
          expect(
            tester.getRect(find.byKey(ProjectWorkbenchView.mobileTabBarKey)),
            baselineTabBarRect,
            reason: 'tab bar rect must stay fixed on $activeTabKey',
          );
          expect(
            tester.getRect(find.byKey(ProjectWorkbenchView.backKey)),
            baselineBackRect,
            reason: 'back button rect must stay fixed on $activeTabKey',
          );
          for (final key in tabKeys) {
            final chipFinder = find
                .ancestor(
                  of: find.byKey(key),
                  matching: find.byType(AnimatedContainer),
                )
                .first;
            expect(
              tester.getSize(chipFinder).height,
              34,
              reason: '$key height must remain 34 on $activeTabKey',
            );
            final container = tester.widget<AnimatedContainer>(chipFinder);
            final decoration = container.decoration! as BoxDecoration;
            if (key == activeTabKey) {
              expect(decoration.border, Border.all(color: Colors.transparent));
            } else {
              expect(
                decoration.border,
                Border.all(color: tokens.outline),
                reason:
                    'unselected tab $key must keep outline border on $activeTabKey',
              );
            }
          }
        }

        assertConsistentChrome(ProjectWorkbenchView.thingsTabKey);

        for (final target in [
          ProjectWorkbenchView.codeTabKey,
          ProjectWorkbenchView.backupTabKey,
          ProjectWorkbenchView.runtimeTabKey,
          ProjectWorkbenchView.thingsTabKey,
        ]) {
          await tester.tap(find.byKey(target));
          await tester.pumpAndSettle();
          assertConsistentChrome(target);
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tab switches and embedded editor enter/exit cross-fade smoothly without abrupt Offstage cutoff',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final root = p.normalize(p.absolute('work/mint-mobile-motion'));
        final host = FakeHarnessHost(
          id: 'local',
          label: '本机',
          kind: HarnessHostKind.local,
        );
        final hub = HarnessHub(hosts: [host], desktop: false);
        addTearDown(() async => hub.dispose());

        await tester.pumpWidget(
          _wrap(
            ProjectWorkbenchView(
              phonePage: true,
              project: makeProject(path: root, name: 'MintMotion'),
              hub: hub,
              embeddedEditorHost: const _KeepAliveEditorProbe(),
              onBackProjects: () {},
              onOpenFile: (_) {},
              onModeChanged: (_) {},
              onStartConversation: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        double editorOpacity() => tester
            .widget<FadeTransition>(
              find
                  .ancestor(
                    of: find.byType(_KeepAliveEditorProbe, skipOffstage: false),
                    matching: find.byType(FadeTransition, skipOffstage: false),
                  )
                  .first,
            )
            .opacity
            .value;

        // 1. Regular tab switch (事情 -> 在哪跑) uses AnimatedSwitcher fade.
        await tester.tap(find.byKey(ProjectWorkbenchView.runtimeTabKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final runtimeFade = tester.widget<FadeTransition>(
          find
              .ancestor(
                of: find.byKey(ProjectWorkbenchView.runtimePanelKey),
                matching: find.byType(FadeTransition),
              )
              .first,
        );
        expect(runtimeFade.opacity.value, greaterThan(0));
        expect(runtimeFade.opacity.value, lessThan(1));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ProjectWorkbenchView.runtimePanelKey),
          findsOneWidget,
        );

        // 2. Entering embedded editor (在哪跑 -> 代码) fades in the editor while
        //    keeping the outgoing tab onstage during the cross-fade.
        await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        expect(editorOpacity(), greaterThan(0));
        expect(editorOpacity(), lessThan(1));
        await tester.pumpAndSettle();
        expect(editorOpacity(), 1);
        expect(find.byKey(ProjectWorkbenchView.runtimePanelKey), findsNothing);

        // 3. Leaving embedded editor (代码 -> 在哪跑) keeps the editor onstage
        //    while fading out instead of cutting it off with Offstage immediately.
        await tester.tap(find.byKey(ProjectWorkbenchView.runtimeTabKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(_KeepAliveEditorProbe), findsOneWidget);
        expect(editorOpacity(), greaterThan(0));
        expect(editorOpacity(), lessThan(1));
        // Outgoing editor is already non-interactive during exit.
        final editorIgnore = tester.widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byType(_KeepAliveEditorProbe),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );
        expect(editorIgnore.ignoring, isTrue);

        await tester.pumpAndSettle();
        expect(find.byType(_KeepAliveEditorProbe), findsNothing);
        expect(editorOpacity(), 0);
        expect(
          find.byKey(ProjectWorkbenchView.runtimePanelKey),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _KeepAliveEditorProbe extends StatefulWidget {
  const _KeepAliveEditorProbe({super.key});

  @override
  State<_KeepAliveEditorProbe> createState() => _KeepAliveEditorProbeState();
}

class _KeepAliveEditorProbeState extends State<_KeepAliveEditorProbe> {
  static int _nextId = 1;
  late final int instanceId = _nextId++;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return Container(
      color: tokens.card,
      alignment: Alignment.center,
      child: Text('Embedded Editor #$instanceId'),
    );
  }
}

MaterialApp _wrap(Widget home, {bool dark = false}) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: dark ? AppTheme.dark : AppTheme.light,
  home: Scaffold(body: home),
);

class _FakeGitBackend implements GitBackend {
  _FakeGitBackend({
    required this.root,
    required this.snapshotValue,
    this.pushError,
  });

  @override
  final String root;
  final GitSnapshot snapshotValue;
  final Object? pushError;

  @override
  GitBackendKind get kind => GitBackendKind.cli;

  @override
  Future<GitSnapshot> snapshot() async => snapshotValue;

  @override
  Future<void> push({
    String remote = 'origin',
    GitCredentials? credentials,
  }) async {
    if (pushError != null) throw pushError!;
  }

  @override
  Future<void> checkout(String name) async {}

  @override
  Future<String> commit(String message, GitIdentity identity) async => '0000';

  @override
  Future<String> completeMerge(String message, GitIdentity identity) async =>
      '0000';

  @override
  Future<void> createBranch(String name) async {}

  @override
  Future<GitDiffData> diff(String path, {required GitChangeArea area}) async =>
      const GitDiffData();

  @override
  Future<void> dispose() async {}

  @override
  Future<void> fetch({
    String remote = 'origin',
    GitCredentials? credentials,
  }) async {}

  @override
  Future<List<GitCommitInfo>> history({int limit = 20}) async => const [];

  @override
  Future<void> init() async {}

  @override
  Future<GitMergeResult> merge(String ref, GitIdentity identity) async =>
      GitMergeResult.upToDate;

  @override
  Future<void> pullRebase() async {}

  @override
  Future<void> setRemote(String name, String url) async {}

  @override
  Future<void> stage(List<String> paths) async {}

  @override
  Future<void> stageAll() async {}

  @override
  Future<void> unstage(List<String> paths) async {}

  @override
  void cancelNetwork() {}
}
