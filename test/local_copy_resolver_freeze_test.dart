@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

/// Counts inspect() calls and tracks the peak in-flight concurrency while
/// the REAL inspectAll worker pool drives it.
class _CountingInspector extends LocalCopyInspector {
  _CountingInspector({this.delay = const Duration(milliseconds: 2)});

  final Duration delay;
  final List<String> inspected = <String>[];
  int current = 0;
  int peak = 0;

  @override
  Future<LocalCopyStatus> inspect(Project project) async {
    current++;
    if (current > peak) peak = current;
    inspected.add(project.id);
    await Future<void>.delayed(delay);
    current--;
    return LocalCopyStatus.notDownloaded;
  }
}

Project _project(String id) => Project.create(name: id, path: '/tmp/$id');

Future<void> _settle() async {
  // Drain the worker pool with generous headroom for CI machines.
  await Future<void>.delayed(const Duration(milliseconds: 600));
}

void main() {
  test('重新排序或切换子集：已探测项目绝不重扫', () async {
    final inspector = _CountingInspector();
    final projects = [for (var i = 0; i < 6; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await _settle();
    // 并发 2 的完成顺序可能交错，用集合比对。
    expect(inspector.inspected.toSet(), projects.map((p) => p.id).toSet());
    // 从未离开列表的项目 id（前 3 个一直留在子集里）。
    final alwaysPresent = projects.sublist(0, 3).map((p) => p.id).toSet();

    // 换序 + 子集 + 父集，revision 不变：留下的绝不重扫。
    resolver.updateProjects(projects.reversed.toList(), revision: 0);
    resolver.updateProjects(projects.sublist(0, 3), revision: 0);
    resolver.updateProjects(projects, revision: 0);
    await _settle();
    // 从未离开的项目恰好各探测一次。
    for (final id in alwaysPresent) {
      expect(
        inspector.inspected.where((seen) => seen == id),
        hasLength(1),
        reason: '$id 不应重扫',
      );
    }
    // 离开又回来的项目状态被清掉，回来后会重探测一次：总数 6 + 3。
    expect(inspector.inspected, hasLength(9));
    // 子集期间被移除的 id 状态被清掉，回来后仍在。
    expect(resolver.statuses.keys.toSet(), projects.map((p) => p.id).toSet());
  });

  test('增量新增 1 个项目：只探测那 1 个', () async {
    final inspector = _CountingInspector();
    final projects = [for (var i = 0; i < 4; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await _settle();
    expect(inspector.inspected, hasLength(4));

    // Project.create 自动生成随机 id，比对要用创建出来的对象。
    final added = _project('p4');
    resolver.updateProjects([...projects, added], revision: 0);
    await _settle();
    expect(inspector.inspected, hasLength(5));
    expect(inspector.inspected.last, added.id);
  });

  test('revision 显式递增才全量重查', () async {
    final inspector = _CountingInspector();
    final projects = [for (var i = 0; i < 3; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await _settle();
    expect(inspector.inspected, hasLength(3));

    resolver.updateProjects(projects, revision: 1);
    await _settle();
    expect(inspector.inspected, hasLength(6));
  });

  test('dispose 立刻中止：队列里剩余项目不再被探测', () async {
    final inspector = _CountingInspector(
      delay: const Duration(milliseconds: 20),
    );
    final projects = [for (var i = 0; i < 30; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    // 立刻销毁：worker 中止，不再派生新探测。
    resolver.dispose();
    await _settle();
    final frozen = inspector.inspected.length;
    expect(frozen, lessThan(30));
    // 再等一轮：计数冻结，没有新的派生。
    await _settle();
    expect(inspector.inspected.length, frozen);
  });

  test('新 revision 也会让旧的 in-flight 探测中止', () async {
    final inspector = _CountingInspector(
      delay: const Duration(milliseconds: 20),
    );
    final projects = [for (var i = 0; i < 30; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    resolver.updateProjects(projects, revision: 1);
    await _settle();
    // 旧队列中止，revision 1 全量重查 30 个：总数 = 旧已跑 + 30。
    expect(inspector.inspected.length, greaterThanOrEqualTo(30));
    final rev1Ids = inspector.inspected.sublist(
      inspector.inspected.length - 30,
    );
    expect(rev1Ids.toSet(), projects.map((p) => p.id).toSet());
  });

  test('updateProjects 不同步 notifyListeners（build 期间安全）', () async {
    final inspector = _CountingInspector();
    final resolver = LocalCopyResolver(
      projects: [_project('a')],
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await _settle();
    var notified = 0;
    resolver.addListener(() => notified++);
    resolver.updateProjects([_project('a'), _project('b')], revision: 0);
    expect(notified, 0);
    await _settle();
    expect(notified, greaterThan(0));
  });

  test('导入 30 个项目：同时在跑的 inspect 并发绝不超过 2', () async {
    final inspector = _CountingInspector();
    final projects = [for (var i = 0; i < 30; i++) _project('p$i')];
    final resolver = LocalCopyResolver(
      projects: projects,
      revision: 0,
      inspector: inspector,
    );
    addTearDown(resolver.dispose);
    await _settle();
    expect(inspector.inspected, hasLength(30));
    expect(inspector.peak, lessThanOrEqualTo(2));
  });

  test('真实 inspectAll：预先取消时一个项目都不探测', () async {
    final inspector = _CountingInspector();
    // 走真实 inspectAll（worker 池），isCancelled 从一开始就成立。
    final result = await inspector.inspectAll([
      _project('a'),
      _project('b'),
      _project('c'),
    ], isCancelled: () => true);
    expect(result, isEmpty);
    expect(inspector.inspected, isEmpty);
  });

  test('真实 inspectAll：默认并发上限 2', () async {
    final inspector = _CountingInspector();
    final projects = [for (var i = 0; i < 10; i++) _project('p$i')];
    final result = await inspector.inspectAll(projects);
    expect(result, hasLength(10));
    expect(inspector.peak, lessThanOrEqualTo(2));
  });
}
