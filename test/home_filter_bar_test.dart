// 首页筛选条新增行为的契约测试（screens.md §1 第 3 项，2026-12-28 重排）：
// 「全部」固定第一且始终显示、有收藏才显示「收藏」、按语言出条、顺序存进
// HomeFilterOrderStore；三段分组 home_list_grouper.dart 的等你/在跑/其他。
//
// 不碰网络与磁盘：orderStore 用 LocalMemoryBackend，数据用内存 fixture。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/widgets/home_filter_order_store.dart';
import 'package:qfli_studio_core/widgets/home_list_grouper.dart';
import 'package:qfli_studio_core/widgets/home_project_filters.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project project(String id, {String language = '', bool favorite = false}) =>
      Project(
        id: id,
        name: id,
        path: '/x/$id',
        language: language,
        favorite: favorite,
        createdAt: DateTime(2026),
        lastOpenedAt: DateTime(2026),
      );

  group('HomeFilterOrderStore', () {
    test('save 后能读回顺序', () async {
      final backend = LocalMemoryBackend();
      final store = HomeFilterOrderStore(backend: backend);
      await store.save(['favorite', 'unpushed', 'all']);
      final reread = HomeFilterOrderStore(backend: backend);
      await reread.load();
      expect(reread.order, ['favorite', 'unpushed', 'all']);
    });

    test('损坏的 payload 按没存过处理', () async {
      final backend = LocalMemoryBackend('not json');
      final store = HomeFilterOrderStore(backend: backend);
      await store.load();
      expect(store.order, isEmpty);
    });

    test('丢弃无法解析的 id', () async {
      final backend = LocalMemoryBackend(
        '{"version":1,"order":["all","bogus","language:Java","x:"]}',
      );
      final store = HomeFilterOrderStore(backend: backend);
      await store.load();
      expect(store.order, ['all', 'language:Java']);
    });
  });

  group('groupHomeProjects', () {
    test('按归属分三段并保持输入顺序', () {
      final projects = [project('a'), project('b'), project('c'), project('d')];
      final groups = groupHomeProjects(projects, (p) {
        return switch (p.id) {
          'a' => HomeListActivity.waiting,
          'c' => HomeListActivity.running,
          _ => HomeListActivity.none,
        };
      });
      expect(groups.waiting.map((p) => p.id), ['a']);
      expect(groups.running.map((p) => p.id), ['c']);
      expect(groups.other.map((p) => p.id), ['b', 'd']);
      expect(groups.isQuiet, isFalse);
    });

    test('全部安静时 waiting/running 为空', () {
      final groups = groupHomeProjects([
        project('a'),
      ], (_) => HomeListActivity.none);
      expect(groups.isQuiet, isTrue);
      expect(groups.otherCount, 1);
    });
  });

  group('筛选条新增项', () {
    Future<void> pump(WidgetTester tester, List<Project> projects) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeProjectFilters(
              projects: projects,
              revision: 0,
              orderStore: HomeFilterOrderStore(backend: LocalMemoryBackend()),
              builder: (context, filtered) => const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('「全部」始终显示且无计数', (tester) async {
      await pump(tester, [project('a'), project('b')]);
      expect(find.text('全部'), findsOneWidget);
    });

    testWidgets('有收藏才显示「收藏」并计数', (tester) async {
      await pump(tester, [project('a', favorite: true), project('b')]);
      expect(find.text('收藏 1'), findsOneWidget);
    });

    testWidgets('没有收藏时不显示「收藏」', (tester) async {
      await pump(tester, [project('a'), project('b')]);
      expect(find.textContaining('收藏'), findsNothing);
    });

    testWidgets('每种非空语言出一条并计数', (tester) async {
      await pump(tester, [
        project('a', language: 'Java'),
        project('b', language: 'Java'),
        project('c', language: 'Python'),
      ]);
      expect(find.text('Java 2'), findsOneWidget);
      expect(find.text('Python 1'), findsOneWidget);
    });
  });
}
