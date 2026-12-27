// 首页筛选条（screens.md §1 第 3 项）：全部 / 收藏 / 没推送 / 没备份 /
// 没下载 / 复刻来的 / 按语言 / 按 GitHub 账号。只展示有真实数据源的筛选
// 条件，未知或无数据源的条件不渲染；「全部」始终在，是默认选中项。
//
// 顺序可长按拖动调整，沿用 HomeFilterOrderStore（本地小 JSON 文件，复用
// LocalStoreBackend 模式）。「全部」固定第一，不参与拖动。
//
// 数据全部来自内存里已有的只读对象，不发起新网络请求，不在 build 里同步读
// 磁盘：
// - 收藏：Project.favorite。
// - 没推送 / 没下载：LocalCopyInspector 对本地项目做一次后台 inspect，结果
//   按 revision 缓存；云项目用 CloudProjectActions 已持有的 CloudCacheStatus
//   折算成 LocalCopyStatus（fromCloudCache）。
// - 没备份 / 复刻来的：AccountProjectStore 的 AccountProjectContent.mirrors /
//   forkOf，经 buildProjectCatalog 关联到本地 Project。
// - 按语言：Project.language 的非空 distinct 值。
// - GitHub 账号：GitHubAuthController.repositories 的 ownerLogin + isFork，
//   经 RemoteIdentity 匹配本地项目的 origin 远端身份（只读匹配，不联网）。
//
// 异步状态全部走后台 isolate/事件，build 里只读已缓存的同步快照；换账号
// （auth sessionGeneration 变化）或 revision 前进时丢弃旧缓存重新后台加载，
// 期间 chips 按「未知」处理——不显示，而不是显示一个假的空结果。

import 'package:flutter/material.dart';

import '../github/github_auth_controller.dart';
import '../host/remote_identity.dart';
import '../models/project.dart';
import '../services/cloud_project_actions.dart';
import '../store/auth_store.dart';
import '../theme/qfli_tokens.dart';
import '../workbench/account_project.dart';
import '../workbench/account_project_store.dart';
import '../workbench/local_copy.dart';
import '../workbench/project_catalog.dart';
import 'home_filter_order_store.dart';

/// 筛选条的 id。各 id 的语义见 [HomeProjectFilters]。
enum HomeProjectFilterId {
  all,
  favorite,
  unpushed,
  notBackedUp,
  notDownloaded,
  fork,
  language,
  account,
}

/// 一个可显示的筛选条件。[count] 是命中当前清单的项目数；除「全部」外为 0
/// 的条件不渲染（screens.md：「有数的才显示数字」）。
@immutable
class HomeProjectFilter {
  const HomeProjectFilter({
    required this.id,
    required this.label,
    required this.count,
    required this.filterKey,
    this.language,
    this.accountLogin,
  });

  final HomeProjectFilterId id;
  final String label;
  final int count;

  /// 排序存储用的稳定 key（见 [HomeFilterKey.key]）。
  final String filterKey;

  /// 仅 [HomeProjectFilterId.language]：这个筛选条对应的语言值。
  final String? language;

  /// 仅 [HomeProjectFilterId.account]：这个筛选条对应的 GitHub 登录名。
  final String? accountLogin;

  bool get isAll => id == HomeProjectFilterId.all;
}

/// 首页项目筛选条。
///
/// [projects] 是外层当前作用域筛完之前的项目全集；本组件在它上面再叠加状态
/// 筛选，把结果交给 [builder] 渲染。
///
/// [revision] 是外层给的缓存代次：项目集变动、下拉刷新或 git 刷新时外层把它
/// +1，本组件据此丢弃旧的状态缓存并后台重读。同一个 revision 内不重复读盘。
///
/// [orderStore] 存筛选条的拖动顺序；测试可注入内存后端。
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
    this.orderStore,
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

  /// 筛选条顺序存储；测试可注入内存后端。默认写本地文件。
  final HomeFilterOrderStore? orderStore;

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

  /// 选中的筛选 key。null 表示「全部」（不过滤）。
  String? _selectedKey;

  /// 拖动中的筛选 key；拖动期间该 chip 让位。
  String? _draggingKey;

  late final HomeFilterOrderStore _orderStore =
      widget.orderStore ?? HomeFilterOrderStore();

  LocalCopyInspector get _inspector =>
      widget.inspector ?? const LocalCopyInspector();

  @override
  void initState() {
    super.initState();
    widget.auth?.addListener(_onSourceChanged);
    widget.github?.addListener(_onSourceChanged);
    widget.accountStore?.addListener(_onSourceChanged);
    if (_orderStore.canReadNow) {
      _orderStore.load();
    }
  }

  @override
  void didUpdateWidget(covariant HomeProjectFilters oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    return _statuses[project.id];
  }

  /// 项目在本组件语义下是否「没推送」：本地仓库、已下载、已知 unpushed>0。
  bool _isUnpushed(LocalCopyStatus? status) =>
      status != null && (status.unpushed ?? 0) > 0;

  /// 是否「没下载」：本地 phase 是 notDownloaded，或云缓存明确还没落地。
  bool _isNotDownloaded(Project project, LocalCopyStatus? status) {
    if (project.isCloud) {
      if (status == null) return false;
      return status.phase == LocalCopyPhase.notDownloaded ||
          status.phase == LocalCopyPhase.failed;
    }
    return status?.phase == LocalCopyPhase.notDownloaded;
  }

  Map<String, LocalCopyStatus> _knownStatuses() =>
      Map<String, LocalCopyStatus>.of(_statuses);

  /// 跑一遍 catalog，把本地项目 id 关联到它的账号项 content（forkOf /
  /// mirrors 的来源）。
  Map<String, AccountProjectContent> _accountContentByProject() {
    final store = widget.accountStore;
    if (store == null) return const {};
    final catalog = buildProjectCatalog(
      account: store.projects,
      projects: widget.projects,
      statuses: _knownStatuses(),
    );
    final result = <String, AccountProjectContent>{};
    for (final entry in catalog) {
      final content = entry.account?.content;
      if (content == null) continue;
      for (final copy in entry.locals) {
        result[copy.project.id] = content;
      }
    }
    return result;
  }

  /// 用远端身份关联本地副本。一个仓库可有多份本地副本。
  Map<String, Set<String>> _accountProjects(Set<String> forks) {
    final github = widget.github;
    if (github == null) return const {};
    final locals = <RemoteIdentity, Set<String>>{};
    for (final project in widget.projects) {
      if (project.isCloud) continue;
      final origin = _statuses[project.id]?.origin;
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

  /// 按 key 排序的可用筛选 → 命中的项目 id 集。
  ///
  /// 「全部」永远存在且固定第一；其余按 [HomeFilterOrderStore] 的顺序排，
  /// 顺序里出现但当前不可用的项丢弃，当前可用但顺序里没记过的项按默认次序
  /// 排在已记过的后面。
  Map<HomeProjectFilter, Set<String>> _availableFilters() {
    final favorite = <String>{};
    final unpushed = <String>{};
    final notDownloaded = <String>{};
    final notBackedUp = <String>{};
    final forks = <String>{};
    final languages = <String, Set<String>>{};
    final content = _accountContentByProject();
    for (final project in widget.projects) {
      if (project.favorite) favorite.add(project.id);
      final status = _statusOf(project);
      if (_isUnpushed(status)) unpushed.add(project.id);
      if (_isNotDownloaded(project, status)) notDownloaded.add(project.id);
      final language = project.language;
      if (language.isNotEmpty) {
        languages.putIfAbsent(language, () => <String>{}).add(project.id);
      }
      if (project.isCloud) continue;
      final account = content[project.id];
      if (account == null) continue;
      if (account.mirrors.isEmpty) notBackedUp.add(project.id);
      if (account.forkOf != null) forks.add(project.id);
    }
    final accounts = _accountProjects(forks);

    // 按默认次序装配（全部固定第一），再用存好的顺序重排其余项。
    final defaultOrder = <HomeProjectFilter, Set<String>>{};
    void add(
      HomeProjectFilterId id,
      String label,
      Set<String> ids, {
      required String filterKey,
      String? language,
      String? accountLogin,
      bool force = false,
    }) {
      if (ids.isEmpty && !force) return;
      defaultOrder[HomeProjectFilter(
            id: id,
            label: label,
            count: ids.length,
            filterKey: filterKey,
            language: language,
            accountLogin: accountLogin,
          )] =
          ids;
    }

    final allIds = widget.projects.map((p) => p.id).toSet();
    add(HomeProjectFilterId.all, '全部', allIds, filterKey: 'all', force: true);
    add(HomeProjectFilterId.favorite, '收藏', favorite, filterKey: 'favorite');
    add(HomeProjectFilterId.unpushed, '没推送', unpushed, filterKey: 'unpushed');
    add(
      HomeProjectFilterId.notBackedUp,
      '没备份',
      notBackedUp,
      filterKey: 'notBackedUp',
    );
    add(
      HomeProjectFilterId.notDownloaded,
      '没下载',
      notDownloaded,
      filterKey: 'notDownloaded',
    );
    add(HomeProjectFilterId.fork, '复刻来的', forks, filterKey: 'fork');
    for (final entry in languages.entries) {
      add(
        HomeProjectFilterId.language,
        entry.key,
        entry.value,
        filterKey: 'language:${entry.key}',
        language: entry.key,
      );
    }
    for (final account in accounts.entries) {
      add(
        HomeProjectFilterId.account,
        account.key,
        account.value,
        filterKey: 'account:${account.key}',
        accountLogin: account.key,
      );
    }

    return _applySavedOrder(defaultOrder);
  }

  /// 用存好的顺序重排；「全部」固定第一不参与。
  Map<HomeProjectFilter, Set<String>> _applySavedOrder(
    Map<HomeProjectFilter, Set<String>> defaultOrder,
  ) {
    final saved = _orderStore.order;
    if (saved.isEmpty) return defaultOrder;
    final byKey = {for (final e in defaultOrder.entries) e.key.filterKey: e};
    final result = <HomeProjectFilter, Set<String>>{};
    final all = byKey.remove('all');
    if (all != null) result[all.key] = all.value;
    final seen = <String>{};
    for (final key in saved) {
      final entry = byKey.remove(key);
      if (entry == null) continue;
      seen.add(key);
      result[entry.key] = entry.value;
    }
    // 没记过顺序的项按默认次序排在后面。
    for (final entry in defaultOrder.entries) {
      if (entry.key.isAll || seen.contains(entry.key.filterKey)) continue;
      if (result.containsKey(entry.key)) continue;
      result[entry.key] = entry.value;
    }
    return result;
  }

  void _onReorder(HomeProjectFilter dragged, HomeProjectFilter target) {
    if (dragged.isAll || target.isAll) return;
    final current = _availableFilters().keys.map((f) => f.filterKey).toList();
    current.remove('all');
    final from = current.indexOf(dragged.filterKey);
    final to = current.indexOf(target.filterKey);
    if (from < 0 || to < 0 || from == to) return;
    final moved = current.removeAt(from);
    current.insert(to, moved);
    setState(() {});
    _orderStore.save(current);
  }

  void _toggle(HomeProjectFilter filter) {
    setState(() {
      if (filter.isAll) {
        _selectedKey = null;
      } else if (_selectedKey == filter.filterKey) {
        _selectedKey = null;
      } else {
        _selectedKey = filter.filterKey;
      }
    });
  }

  bool _isSelected(HomeProjectFilter filter) =>
      filter.isAll ? _selectedKey == null : _selectedKey == filter.filterKey;

  @override
  Widget build(BuildContext context) {
    _invalidateIfStale();
    _ensureStatuses();
    final matches = _availableFilters();
    final filters = matches.keys.toList();
    // 选中的项在新数据下消失了：回退到「全部」。
    final selectedKey = _selectedKey;
    final selected = selectedKey == null
        ? filters.firstWhere((f) => f.isAll, orElse: () => filters.first)
        : filters.where((f) => f.filterKey == selectedKey).firstOrNull;
    final effective =
        selected ??
        filters.firstWhere((f) => f.isAll, orElse: () => filters.first);
    if (selected == null) _selectedKey = null;
    final ids = matches[effective];
    final output = (effective.isAll || ids == null)
        ? widget.projects
        : widget.projects.where((p) => ids.contains(p.id)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final filter in filters)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _FilterChipWidget(
                    filter: filter,
                    selected: _isSelected(filter),
                    dragging: _draggingKey == filter.filterKey,
                    onTap: () => _toggle(filter),
                    onDragStarted: filter.isAll
                        ? null
                        : () => setState(() => _draggingKey = filter.filterKey),
                    onDragEnded: filter.isAll
                        ? null
                        : () => setState(() => _draggingKey = null),
                    onAccept: filter.isAll
                        ? null
                        : (dragged) => _onReorder(dragged, filter),
                  ),
                ),
            ],
          ),
        ),
        Expanded(child: widget.builder(context, output)),
      ],
    );
  }
}

/// 一个筛选条 chip。高 34、8 圆角、横滑；选中用薄荷 tonal 底；非「全部」可
/// 长按拖动排序。
class _FilterChipWidget extends StatelessWidget {
  const _FilterChipWidget({
    required this.filter,
    required this.selected,
    required this.dragging,
    required this.onTap,
    this.onDragStarted,
    this.onDragEnded,
    this.onAccept,
  });

  final HomeProjectFilter filter;
  final bool selected;
  final bool dragging;
  final VoidCallback onTap;
  final VoidCallback? onDragStarted;
  final VoidCallback? onDragEnded;
  final ValueChanged<HomeProjectFilter>? onAccept;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chip = Material(
      color: selected ? scheme.secondaryContainer : Colors.transparent,
      borderRadius: QfliTokens.radiusAll,
      child: InkWell(
        borderRadius: QfliTokens.radiusAll,
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: QfliTokens.radiusAll,
            border: selected ? null : Border.all(color: scheme.outline),
          ),
          alignment: Alignment.center,
          child: Text(
            filter.isAll ? filter.label : '${filter.label} ${filter.count}',
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.labelLarge?.copyWith(
              color: selected
                  ? scheme.onSecondaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );

    if (filter.isAll || onAccept == null) return chip;

    return DragTarget<HomeProjectFilter>(
      onAcceptWithDetails: (details) => onAccept!(details.data),
      builder: (context, candidate, rejected) {
        return LongPressDraggable<HomeProjectFilter>(
          data: filter,
          feedback: Material(
            color: scheme.secondaryContainer,
            borderRadius: QfliTokens.radiusAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                '${filter.label} ${filter.count}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: chip),
          onDragStarted: onDragStarted,
          onDragEnd: (_) => onDragEnded?.call(),
          child: chip,
        );
      },
    );
  }
}
