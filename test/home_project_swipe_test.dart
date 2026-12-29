// HomeProjectSwipe 的行为契约测试。本机不跑，CI 跑。
//
// 锁 design.md 手势表「项目行左滑」：只露「收藏」「说件事」，滑到底不自动
// 执行，轻点收起，显式点了才执行，避免父 TabBarView 手势竞争，减动画、大字
// 与语义覆盖。行本体用真实可点击的 InkWell，验证「打开时点行收起、不会
// 先触发行内 InkWell 打开项目」。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/widgets/home_project_swipe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 行本体：固定高 72 的真实可点击行，点它会调 onOpen（模拟打开项目）。
  Widget clickableRow({required VoidCallback onOpen}) => Material(
    color: Colors.white,
    child: InkWell(
      key: const ValueKey('row-inkwell'),
      onTap: onOpen,
      child: Container(
        height: 72,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: const Text('记账小本'),
      ),
    ),
  );

  Future<void> mount(
    WidgetTester tester, {
    bool favorite = false,
    VoidCallback? onFavorite,
    VoidCallback? onSay,
    VoidCallback? onOpen,
    double textScale = 1,
    bool disableAnimations = false,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: Scaffold(
            body: HomeProjectSwipe(
              favorite: favorite,
              onFavorite: onFavorite ?? () {},
              onSay: onSay ?? () {},
              child: clickableRow(onOpen: onOpen ?? () {}),
            ),
          ),
        ),
      ),
    );
  }

  /// 从右向左匀速滑 [dx] 像素并松手。分多步带时间戳，避免被当成快甩。
  Future<void> swipeLeft(WidgetTester tester, double dx) async {
    final center = tester.getCenter(find.byType(HomeProjectSwipe));
    final gesture = await tester.startGesture(center);
    const steps = 8;
    for (var i = 1; i <= steps; i++) {
      await gesture.moveBy(
        Offset(-dx / steps, 0),
        timeStamp: Duration(milliseconds: i * 30),
      );
    }
    // 停一下再松手，速度降到 0，走阈值分支而不是快甩分支。
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pump();
  }

  Future<void> openStrip(WidgetTester tester) async {
    await swipeLeft(tester, HomeProjectSwipe.actionExtent * 0.8);
    await tester.pumpAndSettle();
  }

  bool isOpenOf(WidgetTester tester) =>
      tester.state<HomeProjectSwipeState>(find.byType(HomeProjectSwipe)).isOpen;

  Finder favoriteAction() =>
      find.byKey(const ValueKey('home-project-swipe-favorite'));
  Finder sayAction() => find.byKey(const ValueKey('home-project-swipe-say'));

  group('左滑露出动作', () {
    testWidgets('滑过阈值松手停在打开位，露出收藏和说件事', (tester) async {
      await mount(tester);
      await tester.pump();
      expect(sayAction(), findsNothing);

      await openStrip(tester);

      expect(favoriteAction(), findsOneWidget);
      expect(sayAction(), findsOneWidget);
      expect(find.text('说件事'), findsOneWidget);
      expect(isOpenOf(tester), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('滑一点点没超过阈值就弹回收起', (tester) async {
      await mount(tester);
      await tester.pump();
      // 滑到阈值（0.4）以下、过 touch slop：弹回收起，不停在打开位。
      await swipeLeft(tester, HomeProjectSwipe.actionExtent * 0.25);
      await tester.pumpAndSettle();
      expect(isOpenOf(tester), isFalse);
      expect(sayAction(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('滑到底也不自动执行任何动作', (tester) async {
      var favorited = false;
      var said = false;
      await mount(
        tester,
        onFavorite: () => favorited = true,
        onSay: () => said = true,
      );
      await tester.pump();
      // 拖过整行宽（远超 actionExtent），松手仍不执行。
      await swipeLeft(tester, 600);
      await tester.pumpAndSettle();
      expect(favorited, isFalse);
      expect(said, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('快速反复拖动不残留动画、最终状态一致', (tester) async {
      await mount(tester);
      await tester.pump();
      // 连续两次左滑打开、再左滑（已开）、再右滑收起，反复打断补间。
      await openStrip(tester);
      expect(isOpenOf(tester), isTrue);
      await swipeLeft(tester, HomeProjectSwipe.actionExtent * 0.6);
      await tester.pump(); // 中途不 settle，立刻再来一次。
      await swipeLeft(tester, HomeProjectSwipe.actionExtent * 0.6);
      await tester.pumpAndSettle();
      expect(isOpenOf(tester), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('收起与显式执行（真实可点击行）', () {
    testWidgets('打开后点行内容只收起，不触发行内 InkWell 打开项目', (tester) async {
      var opened = false;
      await mount(tester, onOpen: () => opened = true);
      await tester.pump();
      await openStrip(tester);
      expect(isOpenOf(tester), isTrue);

      // 打开后行向左平移了 actionExtent（152px），行矩形左边已滑出屏幕
      // （rowRect.left 为负）。点行仍可见的左半部：取屏幕内安全坐标。
      final rowRect = tester.getRect(find.byKey(const ValueKey('row-inkwell')));
      final tapX = rowRect.left + 40 < 8 ? 8.0 : rowRect.left + 40;
      await tester.tapAt(Offset(tapX, rowRect.center.dy));
      await tester.pumpAndSettle();
      expect(isOpenOf(tester), isFalse);
      expect(opened, isFalse);
    });

    testWidgets('未打开时点行正常触发行内 InkWell 打开项目', (tester) async {
      var opened = false;
      await mount(tester, onOpen: () => opened = true);
      await tester.pump();
      await tester.tap(find.text('记账小本'));
      await tester.pump();
      expect(opened, isTrue);
    });

    testWidgets('展开后点收藏动作执行并收起', (tester) async {
      var favorited = false;
      await mount(tester, onFavorite: () => favorited = true);
      await tester.pump();
      await openStrip(tester);

      await tester.tap(favoriteAction());
      await tester.pumpAndSettle();
      expect(favorited, isTrue);
      expect(isOpenOf(tester), isFalse);
    });

    testWidgets('展开后点说件事动作执行并收起', (tester) async {
      var said = false;
      await mount(tester, onSay: () => said = true);
      await tester.pump();
      await openStrip(tester);

      await tester.tap(sayAction());
      await tester.pumpAndSettle();
      expect(said, isTrue);
      expect(isOpenOf(tester), isFalse);
    });

    testWidgets('favorite=true 时动作标签变成「取消收藏」', (tester) async {
      await mount(tester, favorite: true);
      await tester.pump();
      await openStrip(tester);
      expect(find.text('取消收藏'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    });
  });

  group('手势竞争', () {
    testWidgets('竖向拖动不露出动作（竖滚优先）', (tester) async {
      await mount(tester);
      await tester.pump();
      final center = tester.getCenter(find.byType(HomeProjectSwipe));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(0, -120));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(isOpenOf(tester), isFalse);
      expect(sayAction(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('在父 TabBarView 里左滑只动本行，不抢页面横切', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DefaultTabController(
            length: 2,
            child: Scaffold(
              body: TabBarView(
                children: [
                  HomeProjectSwipe(
                    favorite: false,
                    onFavorite: () {},
                    onSay: () {},
                    child: clickableRow(onOpen: () {}),
                  ),
                  const Center(child: Text('工作区')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // DefaultTabController 里 TabBarView 的 controller 由 DefaultTabController
      // 提供，TabBarView.controller 属性是 null，要用 DefaultTabController.of。
      final tabContext = tester.element(find.byType(TabBarView));
      final pageController = DefaultTabController.of(tabContext);
      expect(pageController.index, 0);

      await openStrip(tester);

      // 本行露出动作，TabBarView 没切页。
      expect(sayAction(), findsOneWidget);
      expect(pageController.index, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('减动画', () {
    testWidgets('减动画时动作条叠在行上层、可点收藏', (tester) async {
      var favorited = false;
      await mount(
        tester,
        disableAnimations: true,
        onFavorite: () => favorited = true,
      );
      await tester.pump();
      await swipeLeft(tester, HomeProjectSwipe.actionExtent * 0.8);
      await tester.pump();
      // 减动画下动作条用 Opacity 淡入而不是 Align widthFactor 位移，且可点。
      expect(sayAction(), findsOneWidget);
      final opacity = tester.widget<Opacity>(
        find.ancestor(of: sayAction(), matching: find.byType(Opacity)).first,
      );
      expect(opacity.opacity, greaterThan(0));
      await tester.tap(favoriteAction());
      await tester.pumpAndSettle();
      expect(favorited, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('大字与语义', () {
    testWidgets('200% 文本下动作条不溢出', (tester) async {
      await mount(tester, textScale: 2);
      await tester.pump();
      await openStrip(tester);
      expect(sayAction(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('收藏动作是带标签的按钮，反映当前收藏状态', (tester) async {
      await mount(tester, favorite: false);
      await tester.pump();
      await openStrip(tester);
      final semantics = tester.getSemantics(favoriteAction());
      expect(semantics.flagsCollection.isButton, isTrue);
      expect(semantics.label, contains('收藏'));
    });
  });
}
