// 首页筛选条（screens.md §1 第 3 项）：没推送 / 没下载 / 没备份 / 复刻来的 /
// GitHub 账号。只展示有真实数据源的筛选条件，未知或无数据源的条件不渲染。
//
// 数据全部来自内存里已有的只读对象，不发起新网络请求，不在 build 里同步读
// 磁盘：
// - 没推送 / 没下载：LocalCopyInspector 对本地项目做一次后台 inspect，结果
//   按 revision 缓存；云项目用 CloudProjectActions 已持有的 CloudCacheStatus
//   折算成 LocalCopyStatus（fromCloudCache）。
// - 没备份 / 复刻来的：AccountProjectStore 的 AccountProjectContent.mirrors /
//   forkOf，经 buildProjectCatalog 关联到本地 Project。
// - GitHub 账号：GitHubAuthController.repositories 的 ownerLogin + isFork，
//   经 GitHubProjectLinks.repositoryIdentity(cloneUrl) 匹配本地项目的 origin
//   远端身份（同一套只读匹配，不写链接文件、不联网）。
//
// 语言过滤与收藏由外层提供（home_page._buildProjectList 的 FilterChip 与
// ProjectScope.favorite），本组件不重复实现；它输出的清单供外层再过语言与
// 收藏，与两者正交。
//
// 异步状态全部走后台 isolate/事件，build 里只读已缓存的同步快照；换账号
// （auth sessionGeneration 变化）或 revision 前进时丢弃旧缓存重新后台加载，
// 期间 chips 按「未知」处理——不显示，而不是显示一个假的空结果。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../host/remote_identity.dart';
import '../models/project.dart';
import '../services/cloud_project_actions.dart';
import '../store/auth_store.dart';
import '../github/github_auth_controller.dart';
import '../workbench/account_project.dart';
import '../workbench/account_project_store.dart';
import '../workbench/local_copy.dart';
import '../workbench/project_origin_labels.dart';

/// 筛选条的 id。各 id 的语义见 [HomeProjectFilters]。
enum HomeProjectFilterId { unpushed, notDownloaded, notBackedUp, fork, account }

/// 一个可显示的筛选条件。[count] 是命中当前清单的项目数；为 0 的条件不渲染
/// （screens.md：「有数的才显示数字」）。
@immutable
class HomeProjectFilter {
  const HomeProjectFilter({
    required this.id,
    required this.label,
    required this.count,
    this.accountLogin,
  });

  final HomeProjectFilterId id;
  final String label;
  final int count;

  /// 仅 [HomeProjectFilterId.account]：这个筛选条对应的 GitHub 登录名。
  final String? accountLogin;

  @override
  bool operator ==(Object other) =>
      other is HomeProjectFilter &&
      other.id == id &&
      other.label == label &&
      other.count == count &&
      other.accountLogin == accountLogin;

  @override
  int get hashCode => Object.hash(id, label, count, accountLogin);
}

/// 筛选条画在别处时，两边用它对话：[HomeProjectFilters] 报出现在有哪些条件，
/// 画筛选条的一方改选中项。
class HomeProjectFilterController extends ChangeNotifier {
  List<HomeProjectFilter> _filters = const [];
  HomeProjectFilterId? _selected;
  String? _selectedAccountLogin;
  bool _disposed = false;

  /// 现在有数的筛选条件，按显示顺序。
  List<HomeProjectFilter> get filters => _filters;

  /// 有没有选中某个状态筛选。
  bool get active => _selected != null;

  bool isSelected(HomeProjectFilter filter) =>
      _selected == filter.id && _selectedAccountLogin == filter.accountLogin;

  /// 选中 [filter]；已经选中就取消。
  void toggle(HomeProjectFilter filter) {
    if (isSelected(filter)) {
      clear();
      return;
    }
    _selected = filter.id;
    _selectedAccountLogin = filter.accountLogin;
    notifyListeners();
  }

  void clear() {
    if (_selected == null) return;
    _selected = null;
    _selectedAccountLogin = null;
    notifyListeners();
  }

  /// 换成新算出来的条件。选中的那条没有了就一起取消。
  void _publish(List<HomeProjectFilter> next) {
    if (_disposed) return;
    final lost = active && !next.any(isSelected);
    if (!lost && listEquals(next, _filters)) return;
    _filters = List.unmodifiable(next);
    if (lost) {
      _selected = null;
      _selectedAccountLogin = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 首页项目筛选条。
///
/// [projects] 是外层当前作用域（含语言与收藏）筛完之前的项目全集；本组件在
/// 它上面再叠加状态筛选，把结果交给 [builder] 渲染。
///
/// [revision] 是外层给的缓存代次：项目集变动、下拉刷新或 git 刷新时外层把它
/// +1，本组件据此丢弃旧的状态缓存并后台重读。同一个 revision 内不重复读盘。
///
/// [builder] 收到「应用了当前选中筛选之后」的项目清单。
class HomeProjectFilters extends StatefulWidget {
  const HomeProjectFilters({
    super.key,
    required this.projects,
    required this.revision,
    required this.builder,
    this.auth,
    this.github,
    this.accountStore,
    this.cloudActions,
    this.inspector,
    this.statuses,
    this.controller,
  });

  final List<Project> projects;
  final int revision;
  final Widget Function(BuildContext context, List<Project> filtered) builder;

  /// 账号变化（sessionGeneration）触发状态缓存失效。可为 null，表示不关心。
  final AuthStore? auth;

  /// GitHub 账号筛选与 fork 判定的数据源。null 时不显示账号与 fork 条。
  final GitHubAuthController? github;

  /// 没备份 / 复刻判定的账号项目清单。null 时这两个条件不显示。
  final AccountProjectStore? accountStore;

  /// 云项目缓存状态。null 时云项目不参与「没下载」判定。
  final CloudProjectActions? cloudActions;

  /// 本地项目状态读取器；测试可注入假实现。默认 [LocalCopyInspector]。
  final LocalCopyInspector? inspector;

  /// 外层已经读好的本机状态。给了就直接用，不再自己读一遍盘。
  final Map<String, LocalCopyStatus>? statuses;

  /// 给了就不在这里画筛选条：条件报给它，选中哪条也听它的。
  final HomeProjectFilterController? controller;

  @override
  State<HomeProjectFilters> createState() => _HomeProjectFiltersState();
}

class _HomeProjectFiltersState extends State<HomeProjectFilters> {
  /// 每个本地项目 id 最近一次后台 inspect 的结果。key 在表示「读过」。
  final Map<String, LocalCopyStatus> _statuses = {};

  /// 当前生效的缓存代次与账号代次。任一前进就清缓存重读。
  int _revision = -1;
  int _sessionGeneration = -1;

  // 每批状态只读一次，失败时留空，等下一次刷新再试。
  int _generation = 0;
  final _inspected = <String>{};

  /// 筛选条画在这里时用自己的一份选中状态。
  final HomeProjectFilterController _own = HomeProjectFilterController();

  HomeProjectFilterController get _filters => widget.controller ?? _own;

  LocalCopyInspector get _inspector =>
      widget.inspector ?? const LocalCopyInspector();

  @override
  void initState() {
    super.initState();
    widget.auth?.addListener(_onSourceChanged);
    widget.github?.addListener(_onSourceChanged);
    widget.accountStore?.addListener(_onSourceChanged);
    _filters.addListener(_onSourceChanged);
  }

  @override
  void didUpdateWidget(covariant HomeProjectFilters oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _own).removeListener(_onSourceChanged);
      _filters.addListener(_onSourceChanged);
    }
    if (oldWidget.auth != widget.auth) {
      oldWidget.auth?.removeListener(_onSourceChanged);
      widget.auth?.addListener(_onSourceChanged);
    }
    if (oldWidget.github != widget.github) {
      oldWidget.github?.removeListener(_onSourceChanged);
      widget.github?.addListener(_onSourceChanged);
    }
    if (oldWidget.accountStore != widget.accountStore) {
      oldWidget.accountStore?.removeListener(_onSourceChanged);
      widget.accountStore?.addListener(_onSourceChanged);
    }
  }

  @override
  void dispose() {
    widget.auth?.removeListener(_onSourceChanged);
    widget.github?.removeListener(_onSourceChanged);
    widget.accountStore?.removeListener(_onSourceChanged);
    _filters.removeListener(_onSourceChanged);
    _own.dispose();
    super.dispose();
  }

  void _onSourceChanged() {
    // GitHub / 账号项目变化不换状态缓存（本地 git 状态没动），只需重建 chips。
    if (mounted) setState(() {});
  }

  /// 账号代次。sessionGeneration 前进表示换号或登出，旧缓存全部作废。
  int get _currentSessionGeneration => widget.auth?.sessionGeneration ?? 0;

  void _invalidateIfStale() {
    final generation = _currentSessionGeneration;
    if (_revision == widget.revision && _sessionGeneration == generation) {
      return;
    }
    _revision = widget.revision;
    _sessionGeneration = generation;
    _statuses.clear();
    _generation++;
    _inspected.clear();
    // 选中项可能在新数据下不再成立，交给下面的 chips 计算收敛。
  }

  void _ensureStatuses() {
    if (widget.statuses != null) return;
    final pending = [
      for (final project in widget.projects)
        if (!project.isCloud && _inspected.add(project.id)) project,
    ];
    if (pending.isEmpty) return;
    final captured = _generation;
    _inspector
        .inspectAll(pending)
        .then((result) {
          if (!mounted || captured != _generation) return;
          setState(() => _statuses.addAll(result));
        })
        .onError<Object>((_, __) {
          // 保持未知。刷新或换账号后再读，避免在 build 中反复触发。
        });
  }

  /// 取一个项目的状态；本地缺失时后台补，云项目用缓存折算。
  /// 返回 null 表示「未知」（还没读到或读不到）。
  LocalCopyStatus? _statusOf(Project project) {
    if (project.isCloud) {
      final actions = widget.cloudActions;
      if (actions == null) return null;
      return LocalCopyInspector.fromCloudCache(actions.status(project));
    }
    return _localStatuses[project.id];
  }

  /// 项目在本组件语义下是否「没推送」：本地仓库、已下载、已知 unpushed>0。
  bool _isUnpushed(LocalCopyStatus? status) =>
      status != null && (status.unpushed ?? 0) > 0;

  /// 是否「没下载」：本地 phase 是 notDownloaded，或云缓存明确还没落地。
  /// 本地 status 为 null（还没读到 / 读不到）一律按未知处理，不算没下载。
  bool _isNotDownloaded(Project project, LocalCopyStatus? status) {
    if (project.isCloud) {
      // 云项目：缓存明确不存在 / 失败才算「没下载」；caching 视为下载中
      // （不算），null（无 cloudActions）按未知不算。
      if (status == null) return false;
      return status.phase == LocalCopyPhase.notDownloaded ||
          status.phase == LocalCopyPhase.failed;
    }
    return status?.phase == LocalCopyPhase.notDownloaded;
  }

  /// buildProjectCatalog 需要只读快照；用已缓存的 status（未知就给不出）。
  /// 本地项目的 origin 远端身份是 catalog 把本地目录关联到账号项的唯一键，
  /// 所以这里必须带上完整的 status（含 origin），不能只给 phase。
  Map<String, LocalCopyStatus> _knownStatuses() =>
      Map<String, LocalCopyStatus>.of(_localStatuses);

  Map<String, LocalCopyStatus> get _localStatuses =>
      widget.statuses ?? _statuses;

  /// 跑一遍 catalog，把本地项目 id 关联到它的账号项 content（forkOf /
  /// mirrors 的来源）。没有账号数据或关联不上时该项目不在结果里。
  ///
  /// catalog 用 [statuses] 里本地项目的 origin 身份与账号项 primary/mirror
  /// 的身份做等值连接（RemoteIdentity 按 host+path 判等）。因此只在已读到
  /// 带 origin 的 status 时才关联得上；读不到的项目不出现在结果中，对应
  /// 的 fork / 备份条件按「未知」处理，不显示、不命中。
  Map<String, AccountProjectContent> _accountContentByProject() =>
      accountContentByProject(
        store: widget.accountStore,
        projects: widget.projects,
        statuses: _knownStatuses(),
      );

  /// 用远端身份关联本地副本。一个仓库可有多份本地副本。
  Map<String, Set<String>> _accountProjects(Set<String> forks) {
    final github = widget.github;
    if (github == null) return const {};
    final locals = <RemoteIdentity, Set<String>>{};
    for (final project in widget.projects) {
      if (project.isCloud) continue;
      final origin = _localStatuses[project.id]?.origin;
      if (origin != null) {
        locals.putIfAbsent(origin, () => <String>{}).add(project.id);
      }
    }
    final result = <String, Set<String>>{};
    for (final repository in github.repositories) {
      final ids = locals[RemoteIdentity.parse(repository.cloneUrl)];
      if (ids == null) continue;
      if (repository.isFork) forks.addAll(ids);
      result.putIfAbsent(repository.ownerLogin, () => <String>{}).addAll(ids);
    }
    return result;
  }

  Map<HomeProjectFilter, Set<String>> _availableFilters() {
    final unpushed = <String>{};
    final notDownloaded = <String>{};
    final notBackedUp = <String>{};
    final forks = <String>{};
    final content = _accountContentByProject();
    for (final project in widget.projects) {
      final status = _statusOf(project);
      if (_isUnpushed(status)) unpushed.add(project.id);
      if (_isNotDownloaded(project, status)) notDownloaded.add(project.id);
      if (project.isCloud) continue;
      final account = content[project.id];
      if (account == null) continue;
      if (account.mirrors.isEmpty) notBackedUp.add(project.id);
      if (account.forkOf != null) forks.add(project.id);
    }
    final accounts = _accountProjects(forks);
    final filters = <HomeProjectFilter, Set<String>>{};
    void add(HomeProjectFilterId id, String label, Set<String> ids) {
      if (ids.isEmpty) return;
      filters[HomeProjectFilter(
            id: id,
            label: label,
            count: ids.length,
            accountLogin: id == HomeProjectFilterId.account ? label : null,
          )] =
          ids;
    }

    add(HomeProjectFilterId.unpushed, '没推送', unpushed);
    add(HomeProjectFilterId.notBackedUp, '没备份', notBackedUp);
    add(HomeProjectFilterId.notDownloaded, '没下载', notDownloaded);
    add(HomeProjectFilterId.fork, '复刻来的', forks);
    for (final account in accounts.entries) {
      add(HomeProjectFilterId.account, account.key, account.value);
    }
    return filters;
  }

  @override
  Widget build(BuildContext context) {
    _invalidateIfStale();
    _ensureStatuses();
    final matches = _availableFilters();
    final filters = matches.keys.toList(growable: false);
    // 报数和取消失效的选中项会通知别处重建，等这一帧画完再说。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _filters._publish(filters);
    });
    final ids = matches[filters.where(_filters.isSelected).firstOrNull];
    final output = ids == null
        ? widget.projects
        : widget.projects.where((p) => ids.contains(p.id)).toList();
    final list = widget.builder(context, output);
    if (widget.controller != null) return list;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (filters.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final filter in filters)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: FilterChip(
                      label: Text('${filter.label} ${filter.count}'),
                      selected: _filters.isSelected(filter),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => _filters.toggle(filter),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(child: list),
      ],
    );
  }
}
