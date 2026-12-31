// 首页「备份或来源」一列和「没备份」「复刻来的」两个筛选的数据。
//
// 只用内存里已有的数据：本机 git 状态（LocalCopyStatus）、账号项目清单
// （AccountProjectStore 的 mirrors / forkOf）、GitHub 仓库清单（isFork）。
// 不联网、不读盘；关联不上的项目不给结论，格子留空。

import '../github/github_models.dart';
import '../host/remote_identity.dart';
import '../models/project.dart';
import 'account_project.dart';
import 'account_project_store.dart';
import 'local_copy.dart';
import 'project_catalog.dart';

/// 把本地项目 id 关联到它的账号项内容（mirrors / forkOf 的来源）。
///
/// 用本地仓库 origin 的远端身份与账号项的主仓库、镜像做等值连接；没有账号
/// 数据或关联不上时，该项目不在结果里。
Map<String, AccountProjectContent> accountContentByProject({
  required AccountProjectStore? store,
  required List<Project> projects,
  required Map<String, LocalCopyStatus> statuses,
}) {
  if (store == null) return const {};
  final catalog = buildProjectCatalog(
    account: store.projects,
    projects: projects,
    statuses: statuses,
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

/// 一个项目的备份或来源，按已知事实给。
class ProjectOriginFacts {
  const ProjectOriginFacts({
    this.isCloud = false,
    this.backedUp,
    this.isFork = false,
    this.forkOf,
  });

  /// 项目在云端，本机只是一份缓存。
  final bool isCloud;

  /// true：有镜像。false：确定没有备份。null：不知道。
  final bool? backedUp;

  /// 复刻来的。
  final bool isFork;

  /// 复刻自哪个仓库（`作者/仓库`）。只知道是复刻、不知道上游时为 null。
  final String? forkOf;

  /// 「备份或来源」列的字。不知道时为 null，格子留空。
  String? get label {
    if (isCloud) return '云端';
    if (forkOf case final source?) return '复刻自 $source';
    if (isFork) return '复刻来的';
    return switch (backedUp) {
      true => '已备份',
      false => '没备份',
      null => null,
    };
  }
}

/// 逐个项目算 [ProjectOriginFacts]。纯函数。
Map<String, ProjectOriginFacts> projectOriginFacts({
  required List<Project> projects,
  required Map<String, LocalCopyStatus> statuses,
  AccountProjectStore? accountStore,
  Iterable<GitHubRepository> repositories = const [],
}) {
  final content = accountContentByProject(
    store: accountStore,
    projects: projects,
    statuses: statuses,
  );
  final forks = <RemoteIdentity, GitHubRepository>{
    for (final repository in repositories)
      if (repository.isFork)
        if (RemoteIdentity.parse(repository.cloneUrl) case final identity?)
          identity: repository,
  };
  final result = <String, ProjectOriginFacts>{};
  for (final project in projects) {
    if (project.isCloud) {
      result[project.id] = const ProjectOriginFacts(isCloud: true);
      continue;
    }
    final status = statuses[project.id];
    final account = content[project.id];
    final origin = status?.origin;
    final fork = origin == null ? null : forks[origin];
    final source = account?.forkOf ?? fork?.parentHtmlUrl;
    // 本地仓库没有任何远端，或账号项里一个镜像都没有，才算确定没备份。
    final localOnly =
        status != null &&
        status.phase == LocalCopyPhase.complete &&
        status.origin == null &&
        status.unpushed == null;
    result[project.id] = ProjectOriginFacts(
      backedUp: account != null
          ? account.mirrors.isNotEmpty
          : (localOnly ? false : null),
      isFork: fork != null || account?.forkOf != null,
      forkOf: source == null ? null : RemoteIdentity.parse(source)?.path,
    );
  }
  return result;
}
