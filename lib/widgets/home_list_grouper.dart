// 手机首页「等你 / 在跑 / 其他」三段清单的分组与计数（screens.md §1 第 4、
// 5、6 项）。纯函数，不碰状态、不发请求，方便外层用真实数据源喂进来。
//
// - 等你：有「要你处理」的事的项目（成品画面要看、两个选项要选、失败日志
//   要看）。排最前。
// - 在跑：有正在做的事（构建在跑、agent 在改）的项目。第二段。
// - 其他：剩下的全部项目。默认按最近使用排（外层给的就是最近序）。
//
// 「全部安静」时（没有等你、没有在跑）外层不显示前两段，直接渲染「其他」
// 清单——本函数照样给出三段，由外层决定空段不渲染。

import '../models/project.dart';

/// 一个项目当前在首页的「活动」归属。
enum HomeListActivity {
  /// 没有要你处理、也没有在跑的事。
  none,

  /// 有要你处理的事（等你）。优先级最高。
  waiting,

  /// 有正在做的事（在跑）。
  running,
}

/// 三段分组的结果。[waiting] / [running] / [other] 各自保持输入顺序。
class HomeListGroups {
  const HomeListGroups({
    required this.waiting,
    required this.running,
    required this.other,
  });

  /// 等你的项目。
  final List<Project> waiting;

  /// 在跑的项目。
  final List<Project> running;

  /// 其他项目。
  final List<Project> other;

  int get waitingCount => waiting.length;
  int get runningCount => running.length;
  int get otherCount => other.length;

  /// 是否「全部安静」：没有等你、没有在跑，外层直接渲染 [other]。
  bool get isQuiet => waiting.isEmpty && running.isEmpty;
}

/// 把 [projects] 按 [activityOf] 给的归属分成三段。
///
/// [activityOf] 由外层用真实数据源实现（agent 会话、构建状态、任务卡），
/// 对每个项目返回它的活动归属。保持输入顺序：同一段内项目的相对顺序就是
/// [projects] 里的顺序（外层给的通常是最近使用序）。
HomeListGroups groupHomeProjects(
  List<Project> projects,
  HomeListActivity Function(Project project) activityOf,
) {
  final waiting = <Project>[];
  final running = <Project>[];
  final other = <Project>[];
  for (final project in projects) {
    switch (activityOf(project)) {
      case HomeListActivity.waiting:
        waiting.add(project);
      case HomeListActivity.running:
        running.add(project);
      case HomeListActivity.none:
        other.add(project);
    }
  }
  return HomeListGroups(waiting: waiting, running: running, other: other);
}
