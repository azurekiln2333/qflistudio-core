@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';

Project _project(String id) => Project(
  id: id,
  name: '项目 $id',
  path: '/tmp/$id',
  createdAt: DateTime(2026, 12, 1),
  lastOpenedAt: DateTime(2026, 12, 20),
);

HarnessSessionInfo _session(String id) => HarnessSessionInfo(
  id: id,
  hostId: 'local',
  providerId: 'claude',
  title: '会话 $id',
  status: HarnessSessionStatus.working,
  capabilities: const {},
);

void main() {
  late LargeScreenController controller;

  setUp(() => controller = LargeScreenController());
  tearDown(() => controller.dispose());

  test('widening the window brings back a sidebar closed as a drawer', () {
    controller.setCompact(true);
    controller.closeCompactSidebar();
    expect(controller.sidebarVisible, isFalse);
    controller.setCompact(false);
    expect(controller.sidebarVisible, isTrue);

    // Hidden by shortcut in a wide window, it stays hidden.
    controller.toggleSidebar();
    controller.setCompact(false);
    expect(controller.sidebarVisible, isFalse);
  });

  test('project workspace state starts empty and notifies on change', () {
    expect(controller.activeProject, isNull);
    expect(controller.selectedProjectSession, isNull);
    expect(controller.projectWorkspaceMode, ProjectWorkspaceMode.conversation);

    var notified = 0;
    controller.addListener(() => notified++);

    final project = _project('a');
    controller.setActiveProject(project);
    expect(controller.activeProject, same(project));
    expect(notified, 1);

    final session = _session('s1');
    controller.selectProjectSession(session);
    expect(controller.selectedProjectSession, same(session));
    expect(notified, 2);

    controller.setProjectWorkspaceMode(ProjectWorkspaceMode.split);
    expect(controller.projectWorkspaceMode, ProjectWorkspaceMode.split);
    expect(notified, 3);

    // 相同的值不再重复通知。
    controller.setActiveProject(project);
    controller.selectProjectSession(session);
    controller.setProjectWorkspaceMode(ProjectWorkspaceMode.split);
    expect(notified, 3);

    controller.selectProjectSession(null);
    expect(controller.selectedProjectSession, isNull);
    controller.setActiveProject(null);
    expect(controller.activeProject, isNull);
  });

  test(
    'openProjectFile switches conversation to code and forwards the path',
    () {
      final opened = <String>[];
      final owner = Object();
      controller.bindProjectFileOpener(owner, opened.add);

      expect(
        controller.projectWorkspaceMode,
        ProjectWorkspaceMode.conversation,
      );
      controller.openProjectFile('/tmp/a/lib/main.dart');
      expect(controller.projectWorkspaceMode, ProjectWorkspaceMode.code);
      expect(opened, ['/tmp/a/lib/main.dart']);

      // 已经是 code：不再重复通知，只转发。
      var notified = 0;
      controller.addListener(() => notified++);
      controller.openProjectFile('/tmp/a/lib/app.dart');
      expect(controller.projectWorkspaceMode, ProjectWorkspaceMode.code);
      expect(notified, 0);
      expect(opened, ['/tmp/a/lib/main.dart', '/tmp/a/lib/app.dart']);
    },
  );

  test('openProjectFile keeps split mode untouched', () {
    final opened = <String>[];
    controller
      ..bindProjectFileOpener(Object(), opened.add)
      ..setProjectWorkspaceMode(ProjectWorkspaceMode.split);
    var notified = 0;
    controller.addListener(() => notified++);

    controller.openProjectFile('/tmp/a/x.dart');
    expect(controller.projectWorkspaceMode, ProjectWorkspaceMode.split);
    expect(notified, 0);
    expect(opened, ['/tmp/a/x.dart']);
  });

  test('file opener binding is owner-scoped and safe to rebind', () {
    final first = <String>[];
    final second = <String>[];
    final ownerA = Object();
    final ownerB = Object();

    controller.bindProjectFileOpener(ownerA, first.add);
    // 别的 owner 解绑不影响当前绑定。
    controller.unbindProjectFileOpener(ownerB);
    controller.openProjectFile('/tmp/a');
    expect(first, ['/tmp/a']);

    // 换绑后旧 owner 不再收到路径。
    controller.bindProjectFileOpener(ownerB, second.add);
    controller.openProjectFile('/tmp/b');
    expect(first, ['/tmp/a']);
    expect(second, ['/tmp/b']);

    controller.unbindProjectFileOpener(ownerB);
    controller.openProjectFile('/tmp/c');
    expect(second, ['/tmp/b']);
  });

  test('dispose releases a bound file opener', () {
    final local = LargeScreenController();
    final owner = Object();
    final opened = <String>[];
    local.bindProjectFileOpener(owner, opened.add);
    local.dispose();
    local.openProjectFile('/tmp/a');
    expect(opened, isEmpty);
  });
}
