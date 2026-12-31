import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';
import 'package:qfli_studio_core/widgets/workbench_tokens.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

Project _project(
  String id,
  String name, {
  String? path,
  String language = '',
  DateTime? lastOpenedAt,
}) => Project(
  id: id,
  name: name,
  path: path ?? '/tmp/$id',
  language: language,
  createdAt: DateTime(2026, 12, 1),
  lastOpenedAt: lastOpenedAt ?? DateTime(2026, 12, 20, 10, 30),
);

HarnessSessionInfo _session({
  required String id,
  required String cwd,
  String title = '改代码',
  HarnessSessionStatus status = HarnessSessionStatus.working,
  DateTime? updatedAt,
}) => HarnessSessionInfo(
  id: id,
  hostId: 'local',
  providerId: 'pi',
  title: title,
  status: status,
  capabilities: const {HarnessCapability.transcript},
  cwd: cwd,
  updatedAt: updatedAt,
);

Widget _wrap(Widget child, {double width = 1200}) {
  return MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      body: Center(
        child: SizedBox(width: width, height: 480, child: child),
      ),
    ),
  );
}

void main() {
  testWidgets('表头七列，与行用同一套比例列宽，上下对齐', (tester) async {
    final projects = [_project('a', '旅行清单'), _project('b', '小博客')];
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: projects,
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
        ),
      ),
    );

    final header = find.byKey(DesktopProjectTable.headerKey);
    expect(header, findsOneWidget);
    for (final label in ['项目', '在做的事', '这台电脑', '分支', '大小', '备份或来源', '最近']) {
      expect(
        find.descendant(of: header, matching: find.text(label)),
        findsOneWidget,
        reason: '表头缺 $label',
      );
    }

    // 表头与行共用同一套 Flex 比例列宽：每列的 Expanded 边界上下对齐。
    // 「项目」列行内是头像加名字，头像是该列第一个 widget，left 即列的
    // Expanded 左缘，与表头「项目」Text 的 left 严格对齐（行内容左缘 =
    // 高亮带 8px 内缩 + rowPadding，表头内边距取同值，flex 比例同一份）。
    // 比直接比 name Text 更准：name Text 有头像缩进。
    final firstRow = find.byKey(const ValueKey('desktop-project-row-a'));
    expect(firstRow, findsOneWidget);
    final headerName = find.descendant(of: header, matching: find.text('项目'));
    final rowAvatar = find.descendant(
      of: firstRow,
      matching: find.byType(ProjectAvatar),
    );
    expect(rowAvatar, findsOneWidget);
    expect(
      tester.getTopLeft(headerName).dx,
      closeTo(tester.getTopLeft(rowAvatar).dx, 0.01),
      reason: '「项目」列表头与行未按同一比例对齐',
    );
  });

  testWidgets('主区不足 760 时只留项目、在做的事、这台电脑、最近四列', (tester) async {
    final projects = [
      _project(
        'a',
        '旅行清单',
        lastOpenedAt: DateTime.now().subtract(const Duration(days: 3)),
      ),
    ];
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: projects,
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          compact: true,
          statuses: const {
            'a': LocalCopyStatus(
              phase: LocalCopyPhase.complete,
              branch: 'main',
            ),
          },
        ),
        width: 720,
      ),
    );

    final header = find.byKey(DesktopProjectTable.headerKey);
    expect(
      find.descendant(of: header, matching: find.text('项目')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('在做的事')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('这台电脑')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('最近')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.text('分支')),
      findsNothing,
    );
    expect(
      find.descendant(of: header, matching: find.text('大小')),
      findsNothing,
    );
    expect(
      find.descendant(of: header, matching: find.text('备份或来源')),
      findsNothing,
    );
  });

  testWidgets('没数据的格子留空，不编', (tester) async {
    final projects = [_project('a', '旅行清单')];
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: projects,
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
        ),
      ),
    );

    final row = find.byKey(const ValueKey('desktop-project-row-a'));
    expect(row, findsOneWidget);
    // 没有 LocalCopyStatus：分支列、这台电脑列都是空文本，不显示占位词。
    expect(find.text('已下载'), findsNothing);
    expect(find.text('没下载'), findsNothing);
    expect(find.text('未知'), findsNothing);
    // 没有会话：在做的事列空。
    expect(find.text('改代码'), findsNothing);
    // 没有大小与备份标签：不显示编出来的字。
    expect(find.textContaining('MB'), findsNothing);
    expect(find.text('已备份'), findsNothing);
  });

  testWidgets('悬停整行浅底，最近列换成终端、下载、更多三个图标', (tester) async {
    final project = _project('a', '旅行清单');
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [project],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [Text('菜单项')],
          statuses: const {'a': LocalCopyStatus.notDownloaded},
          onDownload: (_) {},
        ),
      ),
    );

    // 未悬停：没有三个动作图标。
    expect(
      find.byKey(const ValueKey('desktop-row-action-terminal')),
      findsNothing,
    );

    // 指针悬停到行上。
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    final row = find.byKey(const ValueKey('desktop-project-row-a'));
    await gesture.moveTo(tester.getCenter(row));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('desktop-row-action-terminal')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('desktop-row-action-download')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('desktop-row-action-more')),
      findsOneWidget,
    );
  });

  testWidgets('悬停/选中高亮左右留 8px 不贴边，选中比 hover 稍深的中性底', (tester) async {
    final tokens = AppTheme.light.extension<QfliTokens>()!;
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [_project('a', '旅行清单'), _project('b', '小博客')],
          currentId: 'a',
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
        ),
      ),
    );
    await tester.pump();

    final tableLeft = tester.getTopLeft(
      find.byKey(DesktopProjectTable.tableKey),
    );
    // 行本体铺满整宽（悬停热区与行顶分隔线都在里面）；8px 留白落在行内
    // 的高亮带上，所以量每行 AnimatedContainer（高亮带）的左缘。
    final bandRect = (String id) => tester.getRect(
      find.descendant(
        of: find.byKey(ValueKey('desktop-project-row-$id')),
        matching: find.byType(AnimatedContainer),
      ),
    );
    BoxDecoration? highlightOf(String id) {
      final row = find.byKey(ValueKey('desktop-project-row-$id'));
      final container = tester.widget<AnimatedContainer>(
        find.descendant(of: row, matching: find.byType(AnimatedContainer)),
      );
      final decoration = container.decoration;
      return decoration is BoxDecoration ? decoration : null;
    }

    // 高亮带左右各内缩约 8px（用户要求 hover/选中要有边距），圆角 8。
    // 选中行（a）：无悬停也按稍深的中性 sunkDeep 高亮。
    final selectedDecoration = highlightOf('a');
    expect(selectedDecoration?.color, tokens.sunkDeep);
    expect(selectedDecoration?.borderRadius, BorderRadius.circular(8));
    expect(bandRect('a').left - tableLeft.dx, 8);
    // 未选中且未悬停的行（b）：不高亮。
    expect(highlightOf('b')?.color, Colors.transparent);

    // 悬停到 b 行：b 用柔和 sunk（比选中的 sunkDeep 浅），同样左右留 8px。
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('desktop-project-row-b'))),
    );
    await tester.pump();
    expect(highlightOf('b')?.color, tokens.sunk);
    expect(bandRect('b').left - tableLeft.dx, 8);
  });

  testWidgets('项目表质感对齐原型：方形彩色头像、13.5px 主文、薄荷推送标签', (tester) async {
    final tokens = AppTheme.light.extension<QfliTokens>()!;
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [_project('a', '旅行清单'), _project('push', '菜谱盒子')],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          statuses: const {
            'push': LocalCopyStatus(
              phase: LocalCopyPhase.complete,
              unpushed: 2,
            ),
          },
          onPush: (_) {},
        ),
      ),
    );
    await tester.pump();

    // 1) 项目名左侧是无文字的圆角方形彩色头像（边长 < 36 时按比例缩圆角），
    // 按项目 id 稳定配色。两行头像共用同一个静态 key，取 a 行那一个。
    final face = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('desktop-project-row-a')),
        matching: find.byKey(const ValueKey('project-avatar-face')),
      ),
    );
    final faceDecoration = face.decoration! as BoxDecoration;
    expect(faceDecoration.shape, BoxShape.rectangle);
    expect(
      faceDecoration.borderRadius,
      QfliTokens.avatarBorderRadius(28 * 0.9),
    );
    expect(faceDecoration.color, avatarHueFor(tokens, 'a').bg);

    // 2) 「项目」主文 13.5px、字重 550 取上一档 600（原型行标题）。
    final name = tester.widget<Text>(find.text('旅行清单'));
    expect(name.style?.fontSize, 13.5);
    expect(name.style?.fontWeight, FontWeight.w600);

    // 3) 「推送 2 个提交」是薄荷浅底小圆角标签（原型 .pc .mini：tonal 底
    // + onTonal 字、12.5px、高 28）。
    final pushButton = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('推送 2 个提交'),
        matching: find.byType(TextButton),
      ),
    );
    expect(pushButton.style?.backgroundColor?.resolve({}), tokens.tonal);
    expect(pushButton.style?.foregroundColor?.resolve({}), tokens.onTonal);
    expect(pushButton.style?.textStyle?.resolve({})?.fontSize, 12.5);
    expect(pushButton.style?.minimumSize?.resolve({})?.height, 28);
  });

  testWidgets('点开更多菜单后移出鼠标到选项上，菜单保持打开且可点击', (tester) async {
    final project = _project('a', '旅行清单');
    var opened = false;
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [project],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => [
            MenuItemButton(
              onPressed: () => opened = true,
              child: const Text('打开项目'),
            ),
          ],
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    final row = find.byKey(const ValueKey('desktop-project-row-a'));
    await gesture.moveTo(tester.getCenter(row));
    await tester.pumpAndSettle();

    final moreButton = find.descendant(
      of: find.byKey(const ValueKey('desktop-row-action-more')),
      matching: find.byType(IconButton),
    );
    await tester.tap(moreButton);
    await tester.pumpAndSettle();

    final menuItem = find.text('打开项目');
    expect(menuItem, findsOneWidget);

    // 模拟鼠标离开项目行、移动到弹出菜单选项上。
    await gesture.moveTo(tester.getCenter(menuItem));
    await tester.pumpAndSettle();
    expect(menuItem, findsOneWidget);

    await tester.tap(menuItem);
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('在做的事第二行显示绿色状态加用时', (tester) async {
    // desktopDoingFromSession 用真实 DateTime.now() 算用时（widget 不接注入
    // 时钟），所以 updatedAt 取「现在往前 1 分 40 秒」，format 后是 1:40。
    final project = _project('a', '旅行清单', path: '/work/list');
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [project],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          sessions: [
            _session(
              id: 's1',
              cwd: '/work/list',
              title: '行李可以按天分组',
              updatedAt: DateTime.now().subtract(
                const Duration(minutes: 1, seconds: 40),
              ),
            ),
          ],
        ),
      ),
    );

    expect(find.text('行李可以按天分组'), findsOneWidget);
    // 第二行：状态加用时（1:40）。
    expect(find.textContaining('正在改'), findsOneWidget);
    expect(find.textContaining('1:40'), findsOneWidget);
  });

  testWidgets('在做的事：Windows 路径斜杠与盘符大小写不同也能匹配', (tester) async {
    // 项目注册的路径与会话上报的 cwd 在 Windows 上可能差斜杠方向、盘符
    // 大小写或末尾斜杠（见 services/path_key.dart）。在 Linux CI 上跑时
    // 归一化逻辑同样生效。
    final project = _project('a', '旅行清单', path: r'D:\Work\List');
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [project],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          sessions: [
            _session(id: 's1', cwd: r'd:\work\list\', title: '行李可以按天分组'),
          ],
        ),
      ),
    );

    expect(find.text('行李可以按天分组'), findsOneWidget);
  });

  testWidgets('「这台电脑」列：没推送显示推送按钮，下载中显示进度加百分比', (tester) async {
    final projects = [
      _project('push', '菜谱盒子'),
      _project('dl', '颜色卡片'),
      _project('only', '算法练习'),
    ];
    var pushed = false;
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: projects,
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          statuses: const {
            'push': LocalCopyStatus(
              phase: LocalCopyPhase.complete,
              unpushed: 2,
            ),
            'dl': LocalCopyStatus(
              phase: LocalCopyPhase.downloading,
              progress: 0.62,
            ),
            'only': LocalCopyStatus(phase: LocalCopyPhase.complete),
          },
          onPush: (_) {},
        ),
      ),
    );

    // 推送按钮按真实的 unpushed 计数。本组件的 onPush 是空回调，所以只
    // 验证按钮存在，点击不验证跳转（接线在 p16）。
    expect(find.text('推送 2 个提交'), findsOneWidget);
    // 下载中：进度条 + 62%。
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('62%'), findsOneWidget);
    // 已下载。
    expect(find.text('已下载'), findsOneWidget);
    expect(pushed, isFalse);
  });

  testWidgets('项目表图标不套外环、右下角显示语言吉祥物、活跃项目在名字右侧显示小圆环', (tester) async {
    final running = _project(
      'run',
      'Rust 引擎',
      path: '/work/run',
      language: 'rust',
    );
    final luaQuiet = _project(
      'lua',
      'Lua 脚本',
      path: '/work/lua',
      language: 'lua',
    );
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [running, luaQuiet],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          sessions: [
            _session(
              id: 's-run',
              cwd: '/work/run',
              status: HarnessSessionStatus.working,
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    final runRow = find.byKey(const ValueKey('desktop-project-row-run'));
    final luaRow = find.byKey(const ValueKey('desktop-project-row-lua'));

    // 图标自身不套外环，且无文字。
    final runAvatar = find.descendant(
      of: runRow,
      matching: find.byType(ProjectAvatar),
    );
    expect(
      find.descendant(
        of: runAvatar,
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: runAvatar, matching: find.byType(Text)),
      findsNothing,
    );

    // Rust 显示右下角吉祥物贴纸，Lua 不显示。
    expect(
      find.descendant(
        of: runRow,
        matching: find.byKey(const ValueKey('project-avatar-mascot')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: luaRow,
        matching: find.byKey(const ValueKey('project-avatar-mascot')),
      ),
      findsNothing,
    );

    // 在跑项目在项目名右侧显示 MiniProgressRing；安静项目不显示。
    final runRing = find.byKey(const ValueKey('desktop-project-ring-run'));
    final luaRing = find.byKey(const ValueKey('desktop-project-ring-lua'));
    expect(runRing, findsOneWidget);
    expect(luaRing, findsNothing);
    expect(
      tester.getTopLeft(runRing).dx,
      greaterThan(tester.getTopLeft(find.text('Rust 引擎')).dx),
    );
  });

  testWidgets('已结束会话（exited）不在项目表显示进度环', (tester) async {
    final ended = _project(
      'ended',
      '已停服务',
      path: '/work/ended',
      language: 'go',
    );
    await tester.pumpWidget(
      _wrap(
        DesktopProjectTable(
          projects: [ended],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          sessions: [
            _session(
              id: 's-ended',
              cwd: '/work/ended',
              status: HarnessSessionStatus.exited,
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('desktop-project-ring-ended')),
      findsNothing,
    );
  });
}
