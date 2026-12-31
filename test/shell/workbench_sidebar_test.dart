import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';

Project _project(String id, String name, {String language = ''}) => Project(
  id: id,
  name: name,
  path: '/tmp/$id',
  language: language,
  favorite: true,
  createdAt: DateTime(2026, 12, 1),
  lastOpenedAt: DateTime(2026, 12, 20),
);

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('侧栏收藏项目：图标无文字、无语言吉祥物、不套外环', (tester) async {
    final rustProject = _project('p-rust', 'Rust 服务', language: 'rust');
    await tester.pumpWidget(
      _wrap(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          favorites: [rustProject],
          onOpenFavorite: (_) {},
          projectSessions: const {'p-rust': HarnessSessionStatus.working},
        ),
      ),
    );

    final favRow = find.byKey(WorkbenchSidebar.favoriteKey('p-rust'));
    expect(favRow, findsOneWidget);

    final avatar = find.descendant(
      of: favRow,
      matching: find.byType(ProjectAvatar),
    );
    expect(avatar, findsOneWidget);
    // 图标里没有首字、没有语言吉祥物贴纸、不套外环。
    expect(
      find.descendant(of: avatar, matching: find.byType(Text)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: avatar,
        matching: find.byKey(const ValueKey('project-avatar-mascot')),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: avatar,
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsNothing,
    );
  });

  testWidgets('侧栏收藏项目：运行/等待/失败在项目名右侧画小圆环，安静项目不画，未推送数字留在圆环左面', (tester) async {
    final running = _project('run', '在跑项目', language: 'dart');
    final waiting = _project('wait', '等你项目', language: 'python');
    final quiet = _project('idle', '安静项目', language: 'go');

    await tester.pumpWidget(
      _wrap(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          favorites: [running, waiting, quiet],
          onOpenFavorite: (_) {},
          projectSessions: const {
            'run': HarnessSessionStatus.working,
            'wait': HarnessSessionStatus.blocked,
            'idle': HarnessSessionStatus.idle,
          },
          unpushedCounts: const {'run': 3, 'idle': 1},
        ),
      ),
    );

    final runRing = find.byKey(const ValueKey('workbench-sidebar-ring-run'));
    final runUnpushed = find.byKey(
      const ValueKey('workbench-sidebar-unpushed-run'),
    );
    final waitRing = find.byKey(const ValueKey('workbench-sidebar-ring-wait'));
    final idleRing = find.byKey(const ValueKey('workbench-sidebar-ring-idle'));
    final idleUnpushed = find.byKey(
      const ValueKey('workbench-sidebar-unpushed-idle'),
    );

    expect(runRing, findsOneWidget);
    expect(runUnpushed, findsOneWidget);
    expect(waitRing, findsOneWidget);
    expect(idleRing, findsNothing);
    expect(idleUnpushed, findsOneWidget);

    // 未推送数字在项目名右侧，小圆环在最右。
    final runNameRight = tester.getTopRight(find.text('在跑项目')).dx;
    final unpushedLeft = tester.getTopLeft(runUnpushed).dx;
    final ringLeft = tester.getTopLeft(runRing).dx;
    expect(unpushedLeft, greaterThanOrEqualTo(runNameRight));
    expect(ringLeft, greaterThan(unpushedLeft));
  });
}
