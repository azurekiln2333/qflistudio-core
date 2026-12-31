import '../models/cloud_project.dart';

/// 云项目同步状态的只读快照（用户 2026-12-30「远端与同步」卡）。
///
/// 由持有 CloudProjectActions / CloudCacheService 的外层（工作台壳）从
/// 本地缓存拼好传给右栏：全部是内存缓存的同步读取，右栏不拿到
/// CloudProjectActions 本身，也不会触发任何网络请求。
class CloudSyncSnapshot {
  const CloudSyncSnapshot({
    required this.online,
    required this.phase,
    required this.localChanges,
    this.cloudHasNewer,
    this.cachedAt,
    this.error,
  });

  /// 账号会话当前可用（未登录/过期为 false）。
  ///
  /// 注意：这只覆盖「会话不可用」的离线；临时断网只有编辑器里的
  /// CloudSyncService 知道，右栏读不到。
  final bool online;

  /// 本地缓存阶段（[CloudCacheStatus.phase] 的直传）。
  final CloudCachePhase phase;

  /// 有本地改动未上传（CloudWorkspaceActivity 的 dirty/pending 标记）。
  final bool localChanges;

  /// 云端有比本地缓存更新的内容。null 表示「不知道」：只靠缓存数据无法
  /// 判断远端有没有新东西（那需要账号库的远端记录或一次刷新），调用方
  /// 没有可靠来源时传 null，卡片不显示这个状态。
  final bool? cloudHasNewer;

  /// 最后一次写入本地缓存的时间（即最后同步时间）；没有缓存为 null。
  final DateTime? cachedAt;

  /// 缓存阶段失败时的错误（[CloudCacheStatus.error] 的直传）。
  final String? error;
}

/// 卡片上要显示的同步状态（四种加两种缓存过程态）。
enum CloudSyncStateLabel {
  /// 离线（会话不可用）。
  offline,

  /// 有本地改动未上传。
  localChanges,

  /// 云端有更新（仅在外层有可靠来源且为 true 时出现）。
  cloudHasUpdates,

  /// 已同步（在线、已缓存、没有未上传改动、没有已知的云端更新）。
  synced,

  /// 正在下载/同步缓存。
  caching,

  /// 上次缓存失败。
  failed,

  /// 还没有缓存。
  notCached,
}

/// 从快照折算显示状态。优先级：离线 > 本地改动 > 云端更新 > 缓存阶段。
CloudSyncStateLabel cloudSyncStateOf(CloudSyncSnapshot snapshot) {
  if (!snapshot.online) return CloudSyncStateLabel.offline;
  if (snapshot.localChanges) return CloudSyncStateLabel.localChanges;
  if (snapshot.cloudHasNewer == true) {
    return CloudSyncStateLabel.cloudHasUpdates;
  }
  return switch (snapshot.phase) {
    CloudCachePhase.cached => CloudSyncStateLabel.synced,
    CloudCachePhase.caching => CloudSyncStateLabel.caching,
    CloudCachePhase.failed => CloudSyncStateLabel.failed,
    CloudCachePhase.notCached => CloudSyncStateLabel.notCached,
  };
}
