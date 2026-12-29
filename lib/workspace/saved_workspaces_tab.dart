import 'dart:io';

import 'package:flutter/material.dart';

import '../editor/retained_editor_host.dart';
import '../models/project.dart';
import '../services/cloud_cache_service.dart';
import '../services/cloud_project_actions.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import 'saved_workspace.dart';
import 'workspace_card.dart';
import 'workspace_dialogs.dart';
import 'workspace_member_editor.dart';
import 'workspace_picker_sheet.dart';
import 'workspace_store.dart';

/// Home tab listing explicitly saved workspaces.
///
/// Each row is a [WorkspaceCard]; the three-dot menu runs open / rename /
/// edit members / set primary / delete against the real [WorkspaceStore].
/// Opening a workspace validates every member against the current project
/// registry and the filesystem. Missing members are reported and skipped, a
/// missing primary falls back to a surviving member, and an all-missing
/// workspace offers an actionable way to remove only its metadata.
class SavedWorkspacesTab extends StatefulWidget {
  const SavedWorkspacesTab({
    super.key,
    required this.store,
    required this.auth,
    required this.settings,
    this.workspaceStore,
    this.searchQuery = '',
    @visibleForTesting this.downloadOverride,
    @visibleForTesting this.cacheOverride,
  });

  final ProjectStore store;
  final AuthStore auth;
  final SettingsStore settings;
  final WorkspaceStore? workspaceStore;

  /// The home search query (screens.md §1.1 搜索: while the workspace segment
  /// is selected, search matches the workspace name and its member names).
  /// Empty shows every workspace. Matching is case-insensitive and trims
  /// surrounding whitespace; a workspace is kept when its name or any member
  /// name contains the query.
  final String searchQuery;

  /// Test hook: replaces the real cloud download. Null in production.
  final Future<CloudCacheStatus> Function(Project project)? downloadOverride;

  /// Test seam: a [CloudCacheService] other than the global instance, so the
  /// busy count can be driven by a real, isolated cache in tests. Production
  /// always passes null and uses [CloudCacheService.instance].
  final CloudCacheService? cacheOverride;

  @override
  State<SavedWorkspacesTab> createState() => _SavedWorkspacesTabState();
}

class _SavedWorkspacesTabState extends State<SavedWorkspacesTab> {
  WorkspaceStore get _workspaces =>
      widget.workspaceStore ?? WorkspaceStore.instance;

  /// The shared cache, listened to for live busy state. Reading busy state is
  /// scope-derived from each member (no login gate): a member is downloading
  /// when the cache's busy set holds its scope/id, which only ever happens
  /// while a logged-in download runs. Test seam: [SavedWorkspacesTab.cacheOverride]
  /// swaps in an isolated cache so the busy count is drivable without the
  /// global static instance.
  late final CloudCacheService _cache =
      (widget.cacheOverride ?? CloudCacheService.instance)
        ..addListener(_onCloudChanged);

  /// Per-workspace member-cache summary, filled by a background resolve after
  /// load. Only the not-downloaded count needs filesystem IO; the busy count
  /// is recomputed synchronously from the cache on every rebuild. Entries are
  /// dropped whenever the workspace list reloads so stale counts never linger.
  final Map<String, _WorkspaceCacheSummary> _summaries = {};
  int _summaryGeneration = 0;

  @override
  void initState() {
    super.initState();
    _workspaces.load();
    _workspaces.addListener(_onWorkspacesChanged);
    // The list may already be loaded synchronously (cached in memory), in
    // which case no change notification fires for the initial resolve.
    if (_workspaces.loaded) _resolveSummaries();
  }

  @override
  void dispose() {
    _summaryGeneration++;
    _workspaces.removeListener(_onWorkspacesChanged);
    _cache.removeListener(_onCloudChanged);
    super.dispose();
  }

  /// The workspace list reloaded (or membership changed): drop cached
  /// summaries and re-resolve in the background so counts reflect the latest
  /// registry and filesystem, never a stale snapshot.
  ///
  /// ListenableBuilder subscribes to the store even when the tab is not the
  /// mounted State (plain mountContract scenes), so this callback must not
  /// gate the initial resolve on [mounted]: without it the member-cache
  /// counts (「N 个未下载」) would never appear there.
  void _onWorkspacesChanged() {
    if (!_workspaces.loaded) return;
    _resolveSummaries();
  }

  /// Cache busy state changed: rebuild so the synchronous busy count refreshes.
  /// When a download finishes the not-downloaded count can drop (the checkout
  /// now exists), so refresh summaries too — but only after confirming the
  /// cache is idle, to avoid re-resolving on every per-file progress tick.
  void _onCloudChanged() {
    if (!mounted) return;
    setState(() {});
    final anyBusy = _workspaces.workspaces.any((workspace) {
      return workspace.members.any((member) => _isBusy(member));
    });
    if (!anyBusy) _resolveSummaries();
  }

  /// Resolves every workspace once in the background to count members whose
  /// checkout is genuinely absent (real filesystem check, same rule as
  /// [WorkspaceStore.resolve]). Results are stored by id; a generation guard
  /// discards results that land after a reload or dispose.
  void _resolveSummaries() {
    final generation = ++_summaryGeneration;
    final workspaces = List<SavedWorkspace>.of(_workspaces.workspaces);
    for (final workspace in workspaces) {
      // Only workspaces with at least one cloud member can have a
      // not-downloaded count; local-only workspaces skip the IO entirely.
      final hasCloud = workspace.members.any((member) {
        final project = _cloudProjectFor(member);
        return project?.isCloud ?? false;
      });
      if (!hasCloud) {
        _summaries.remove(workspace.id);
        continue;
      }
      _workspaces
          .resolve(workspace, widget.store)
          .then((resolution) {
            if (generation != _summaryGeneration) return;
            // Store the count even when the State is not the mounted owner
            // (ListenableBuilder alone rebuilds the card off the store).
            _summaries[workspace.id] = _WorkspaceCacheSummary(
              notDownloaded: resolution.notDownloaded.length,
            );
            if (mounted) setState(() {});
          })
          .catchError((_) {
            // A resolve failure leaves no summary rather than a guessed count.
            if (generation != _summaryGeneration) return;
            _summaries.remove(workspace.id);
            if (mounted) setState(() {});
          });
    }
  }

  /// Whether one member is currently downloading, derived from its own scope
  /// and the cache's busy set. No login gate: the busy set is only populated
  /// by an in-flight download, so a member absent from it is simply not busy.
  bool _isBusy(WorkspaceMember member) {
    final project = _cloudProjectFor(member);
    if (project == null || !project.isCloud) return false;
    final origin = project.cloudOrigin;
    final accountId = project.cloudAccountId;
    if (origin == null || accountId == null) return false;
    return _cache.isBusy(
      CloudProjectScope(origin: origin, accountId: accountId),
      project.cloudId!,
    );
  }

  /// Synchronous busy count for one workspace: how many cloud members the
  /// shared cache is currently downloading. No IO, always current.
  int _busyCount(SavedWorkspace workspace) {
    var count = 0;
    for (final member in workspace.members) {
      if (_isBusy(member)) count++;
    }
    return count;
  }

  Future<void> _refresh() => _workspaces.load(force: true);

  Future<void> _open(SavedWorkspace workspace) async {
    // The card can hold a snapshot taken before a later session write (or
    // before the record was deleted). Always resolve the latest by id.
    if (!_workspaces.loaded) await _workspaces.load();
    if (!mounted) return;
    final latest = _workspaces.byId(workspace.id);
    if (latest == null) {
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该工作区记录已被删除，列表已刷新')));
      return;
    }
    final resolution = await _workspaces.resolve(latest, widget.store);
    if (!mounted) return;
    if (resolution.isEmpty) {
      await _showUnavailable(resolution);
      return;
    }
    if (resolution.notDownloaded.isNotEmpty) {
      final action = await _confirmNotDownloaded(resolution);
      if (!mounted || action == null) return;
      if (action == _NotDownloadedAction.download) {
        final outcome = await _downloadMembers(resolution);
        if (!mounted) return;
        if (outcome.signedOut) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('请先登录云端账号，再下载这些项目')));
          return;
        }
        if (outcome.failed.isNotEmpty) {
          final retry = await _confirmPartialFailure(outcome);
          if (!mounted) return;
          if (retry == true) {
            // Re-resolve: the members that did download are now openable, so
            // the not-downloaded list shrinks to just the failed ones.
            await _open(latest);
          }
          return;
        }
        // Every member downloaded: checkouts now exist, re-resolve and open.
        await _open(latest);
        return;
      }
    }
    if (resolution.missing.isNotEmpty) {
      final action = await _confirmMissing(resolution);
      if (!mounted || action == null) return;
      if (action == _MissingAction.removeMissing) {
        // Remove only the missing members from the workspace record. Project
        // files are never touched (removeMembers edits metadata only).
        await _removeMissingMembers(resolution);
        return;
      }
      // openAvailable falls through to the primary/open below.
    }
    final primary = resolution.primary;
    if (primary == null) return;
    final current = _workspaces.byId(workspace.id);
    if (current == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该工作区记录已被删除，未打开')));
      return;
    }
    widget.store.touch(primary);
    await openEditorPage(
      context,
      project: primary,
      auth: widget.auth,
      store: widget.store,
      settings: widget.settings,
      workspace: current,
      workspaceProjects: resolution.projects,
      workspaceStore: widget.workspaceStore,
    );
  }

  Future<_NotDownloadedAction?> _confirmNotDownloaded(
    WorkspaceResolution resolution,
  ) {
    final names = resolution.notDownloaded
        .map((member) => '· ${member.name}')
        .join('\n');
    return showDialog<_NotDownloadedAction>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('有成员没下载'),
        content: SingleChildScrollView(
          child: Text(
            '这些云端项目还没下载到这台设备：\n$names\n\n'
            '可以先下载再一起打开，或者先打开已经在这台设备上的成员。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, _NotDownloadedAction.openAvailable),
            child: const Text('先开已有的'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _NotDownloadedAction.download),
            child: const Text('下载后打开'),
          ),
        ],
      ),
    );
  }

  /// Downloads every not-downloaded member through the real cloud cache and
  /// reports which finished. One member's failure never discards the members
  /// that already downloaded (preserve already-downloaded, never invent
  /// progress counts): the outcome lists exactly what the cache reported.
  ///
  /// While downloading, a dialog shows the live CloudCacheStatus of the
  /// member currently downloading: its phase, completed/total file counts and
  /// downloaded bytes all come straight from [CloudCacheService] (a
  /// ChangeNotifier). No percentage or count is ever synthesized — when the
  /// cache has not reported a total yet, only the member name is shown.
  Future<_DownloadOutcome> _downloadMembers(
    WorkspaceResolution resolution,
  ) async {
    final override = widget.downloadOverride;
    final actions = override == null
        ? CloudProjectActions(auth: widget.auth, store: widget.store)
        : null;
    final progress = ValueNotifier<_MemberDownload?>(null);
    final succeeded = <WorkspaceMember>[];
    final failed = <WorkspaceMember>[];
    String? firstError;
    try {
      if (override == null && !(actions!.available)) {
        return _DownloadOutcome(
          succeeded: succeeded,
          failed: failed,
          signedOut: true,
        );
      }
      // Show the live progress dialog for both real and overridden downloads.
      // With a real download the numbers come from CloudCacheService; with the
      // test override there is no cache to observe, so the dialog shows only
      // the member name (never a fabricated count). The dialog closes itself
      // when the download loop clears the progress value.
      final dialogFuture = _showDownloadProgress(
        resolution.notDownloaded,
        progress,
        actions,
      );
      try {
        for (final member in resolution.notDownloaded) {
          if (!mounted) break;
          final project = _cloudProjectFor(member);
          if (project == null) continue;
          progress.value = _MemberDownload(member: member, project: project);
          try {
            final status = override != null
                ? await override(project)
                : await actions!.cacheProject(project);
            if (status.phase == CloudCachePhase.cached) {
              succeeded.add(member);
            } else {
              failed.add(member);
              firstError ??= status.error;
            }
          } on Object catch (error) {
            failed.add(member);
            firstError ??= error is CloudOperationException
                ? error.message
                : '$error';
          }
        }
      } finally {
        progress.value = null;
      }
      final outcome = _DownloadOutcome(
        succeeded: succeeded,
        failed: failed,
        error: firstError,
      );
      // The progress dialog closes itself on progress==null; wait for it so
      // the result dialog does not stack on top.
      await dialogFuture;
      return outcome;
    } finally {
      progress.dispose();
      actions?.dispose();
    }
  }

  /// Shows the live per-member download progress. The dialog rebuilds from
  /// [progress] (the member being downloaded) and [actions] (the cache's
  /// ChangeNotifier), so every number is the cache's real CloudCacheStatus.
  /// It pops itself when [progress] becomes null (download loop finished).
  Future<void> _showDownloadProgress(
    List<WorkspaceMember> members,
    ValueNotifier<_MemberDownload?> progress,
    CloudProjectActions? actions,
  ) async {
    // Defer to the next frame so the caller has entered the download loop.
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    var popped = false;
    void closeWhenDone() {
      if (!popped && progress.value == null) {
        popped = true;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    progress.addListener(closeWhenDone);
    // The download loop may have finished before the listener attached (a
    // synchronous override). Close immediately if so, without showing a dialog.
    if (progress.value == null) {
      popped = true;
      progress.removeListener(closeWhenDone);
      return;
    }
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => ListenableBuilder(
          // Rebuild on either the current member changing (progress) or the
          // cache pushing a new CloudCacheStatus (actions). Both are real.
          listenable: Listenable.merge([
            progress,
            if (actions != null) actions,
          ]),
          builder: (context, _) {
            final current = progress.value;
            if (current == null) {
              return const SizedBox.shrink();
            }
            final status = actions == null
                ? null
                : actions.status(current.project);
            return AlertDialog(
              title: const Text('正在下载成员'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    current.member.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Text(
                    _downloadProgressLabel(status),
                    key: const ValueKey('workspace-download-progress'),
                  ),
                ],
              ),
            );
          },
        ),
      );
    } finally {
      progress.removeListener(closeWhenDone);
    }
  }

  /// Shown when some (or all) members failed to download. Offers a retry of
  /// only the failed ones; the already-downloaded members are left in place
  /// and are picked up on the re-resolve.
  Future<bool?> _confirmPartialFailure(_DownloadOutcome outcome) {
    final names = outcome.failed.map((member) => '· ${member.name}').join('\n');
    final downloaded = outcome.succeeded.isEmpty
        ? ''
        : '\n\n已下载 ${outcome.succeeded.length} 个，会保留。';
    final reason = outcome.error == null ? '' : '\n\n原因：${outcome.error}';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('有成员没下完'),
        content: SingleChildScrollView(
          child: Text('这些项目没下载成功：\n$names$downloaded$reason'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('先不开'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('重试没下完的'),
          ),
        ],
      ),
    );
  }

  Project? _cloudProjectFor(WorkspaceMember member) {
    for (final project in widget.store.projects) {
      if (project.id == member.projectId) return project;
    }
    final key = workspacePathKey(member.path);
    for (final project in widget.store.projects) {
      if (workspacePathKey(project.path) == key) return project;
    }
    return null;
  }

  /// Three-way missing-member choice (screens.md §1.1 有成员找不到了):
  /// cancel, open while skipping the missing, or remove only the missing
  /// members from the workspace (project files are never touched).
  Future<_MissingAction?> _confirmMissing(WorkspaceResolution resolution) {
    final names = resolution.missing
        .map((member) => '· ${member.name}\n  ${member.path}')
        .join('\n');
    final primary = resolution.primary;
    final fallback = resolution.primaryMissing && primary != null
        ? '\n\n主项目已缺失，将改用「${primary.name}」作为主项目打开。'
        : '';
    final count = resolution.missing.length;
    return showDialog<_MissingAction>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$count 个项目找不到，会跳过'),
        content: SingleChildScrollView(
          child: Text('以下项目已被移除、删除或无法访问：\n$names$fallback'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, _MissingAction.removeMissing),
            child: const Text('移出工作区'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _MissingAction.openAvailable),
            child: const Text('接着打开'),
          ),
        ],
      ),
    );
  }

  /// Removes exactly the missing members from the workspace record (metadata
  /// only — project files are untouched). When every member is missing the
  /// record would become empty, so instead of silently dropping it the user
  /// is told to delete the record; that path keeps its own confirmation.
  Future<void> _removeMissingMembers(WorkspaceResolution resolution) async {
    final workspace = resolution.workspace;
    final keys = <String>[
      for (final member in resolution.missing) ...[
        member.projectId,
        member.path,
      ],
    ];
    final updated = await _workspaces.removeMembers(workspace.id, keys);
    if (!mounted) return;
    if (updated == null) {
      // removeMembers returns null when the record is gone or removal would
      // empty it. Distinguish: still present means it would empty.
      final stillThere = _workspaces.byId(workspace.id) != null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            stillThere ? '成员全都找不到，无法仅移出；请改用「删除工作区」' : '该工作区记录已被删除，列表已刷新',
          ),
        ),
      );
      if (!stillThere) await _refresh();
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已移出 ${resolution.missing.length} 个找不到的项目')),
    );
  }

  /// Replaces the old all-missing dialog. Distinguishes "every remaining
  /// member just needs a download" (offer 全部下载) from "members are truly
  /// gone" (offer delete). Never reports a not-downloaded member as unusable.
  Future<void> _showUnavailable(WorkspaceResolution resolution) async {
    final allNotDownloaded =
        resolution.missing.isEmpty && resolution.notDownloaded.isNotEmpty;
    if (allNotDownloaded) {
      final names = resolution.notDownloaded
          .map((member) => '· ${member.name}')
          .join('\n');
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('成员都还没下载'),
          content: SingleChildScrollView(
            child: Text(
              '工作区「${resolution.workspace.name}」的成员都是云端项目，还没下载到这台设备：\n$names\n\n'
              '登录云端账号后下载即可一起打开。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'download'),
              child: const Text('全部下载'),
            ),
          ],
        ),
      );
      if (action != 'download' || !mounted) return;
      final outcome = await _downloadMembers(resolution);
      if (!mounted) return;
      if (outcome.signedOut) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先登录云端账号，再下载这些项目')));
        return;
      }
      if (outcome.failed.isNotEmpty) {
        final retry = await _confirmPartialFailure(outcome);
        if (retry == true && mounted) {
          final refreshed = await _workspaces.resolve(
            resolution.workspace,
            widget.store,
          );
          if (!mounted) return;
          if (refreshed.isEmpty) {
            await _showUnavailable(refreshed);
          } else {
            await _open(resolution.workspace);
          }
        }
        return;
      }
      // All downloaded: re-open, which now resolves them as openable.
      await _open(resolution.workspace);
      return;
    }
    await _showAllMissing(resolution);
  }

  Future<void> _showAllMissing(WorkspaceResolution resolution) async {
    final names = resolution.missing
        .map((member) => '· ${member.name}\n  ${member.path}')
        .join('\n');
    final notDownloadedNames = resolution.notDownloaded
        .map((member) => '· ${member.name}')
        .join('\n');
    final downloadNote = notDownloadedNames.isEmpty
        ? ''
        : '\n\n这些云端项目还没下载到这台设备，登录云端账号后下载即可打开：\n$notDownloadedNames';
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('无法打开工作区'),
        content: SingleChildScrollView(
          child: Text(
            '工作区「${resolution.workspace.name}」中的项目都不可用：\n\n$names$downloadNote\n\n'
            '请重新添加这些项目，或删除这条工作区记录（不会删除任何项目文件夹）。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'readd'),
            child: const Text('重新添加'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('删除工作区记录'),
          ),
        ],
      ),
    );
    if (action == 'readd') {
      // Re-add: open the member editor so the user can re-pick members from
      // the projects that are registered now. The record itself is kept.
      if (!mounted) return;
      await _editMembers(resolution.workspace);
      return;
    }
    if (action != 'delete' || !mounted) return;
    if (!await confirmWorkspaceDelete(context, resolution.workspace)) return;
    await _removeWithRetry(resolution.workspace);
  }

  Future<void> _delete(SavedWorkspace workspace) async {
    if (!await confirmWorkspaceDelete(context, workspace)) return;
    await _removeWithRetry(workspace);
  }

  /// Metadata deletion can fail while the entry is retained. Surface the error
  /// with a retry action instead of pretending the workspace is gone.
  Future<void> _removeWithRetry(SavedWorkspace workspace) async {
    try {
      await _workspaces.remove(workspace.id);
    } on Object catch (error) {
      if (!mounted) return;
      final message = error is FileSystemException ? error.message : '$error';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('删除工作区记录失败：$message'),
          action: SnackBarAction(
            label: '重试',
            onPressed: () => _removeWithRetry(workspace),
          ),
        ),
      );
    }
  }

  Future<void> _rename(SavedWorkspace workspace) async {
    final controller = TextEditingController(text: workspace.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('改名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(labelText: '工作区名称'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final updated = await _workspaces.rename(workspace.id, name);
    if (!mounted) return;
    if (updated == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('改名失败：名称为空、已存在同名工作区，或记录已被删除')),
      );
    }
  }

  Future<void> _setPrimary(SavedWorkspace workspace) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('设为主项目'),
        children: [
          for (final member in workspace.members)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, member.path),
              child: Row(
                children: [
                  if (member.primary)
                    Icon(
                      Icons.star,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      member.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    final updated = await _workspaces.setPrimary(workspace.id, chosen);
    if (!mounted) return;
    if (updated == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('设主项目失败：成员或工作区记录不存在')));
    }
  }

  Future<void> _editMembers(SavedWorkspace workspace) async {
    // Resolve the latest record: membership can change while the menu is open.
    if (!_workspaces.loaded) await _workspaces.load();
    if (!mounted) return;
    final latest = _workspaces.byId(workspace.id);
    if (latest == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该工作区记录已被删除，列表已刷新')));
      return;
    }
    final result = await showWorkspaceMemberEditor(
      context,
      workspace: latest,
      projects: widget.store.projects,
    );
    if (result == null || result.isEmpty || !mounted) return;
    if (result.added.isNotEmpty) {
      final additions = [
        for (final project in widget.store.projects)
          if (result.added.any(
            (path) => workspacePathKey(path) == workspacePathKey(project.path),
          ))
            project,
      ];
      await _workspaces.addMembers(latest.id, additions);
    }
    if (result.removed.isNotEmpty) {
      final updated = await _workspaces.removeMembers(
        latest.id,
        result.removed,
      );
      if (!mounted) return;
      if (updated == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('移除成员失败：工作区至少需要一个项目，或记录已被删除')),
        );
      }
    }
  }

  Future<void> _createWorkspace() async {
    final localProjects = [
      for (final project in widget.store.projects)
        if (!project.isCloud) project,
    ];
    if (localProjects.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('还没有本地项目可加入工作区')));
      return;
    }
    final result = await showWorkspacePickerSheet(
      context,
      projects: localProjects,
    );
    if (result == null || !mounted) return;
    final primary = result.projects.first;
    final saved = await _workspaces.save(
      name: result.name,
      members: result.projects,
      primary: primary,
    );
    if (!mounted) return;
    if (saved.error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(saved.error!)));
    }
  }

  void _onAction(SavedWorkspace workspace, String action) {
    switch (action) {
      case WorkspaceCardAction.rename:
        _rename(workspace);
      case WorkspaceCardAction.editMembers:
        _editMembers(workspace);
      case WorkspaceCardAction.setPrimary:
        _setPrimary(workspace);
      case WorkspaceCardAction.delete:
        _delete(workspace);
    }
  }

  /// Whether one workspace matches the current [SavedWorkspacesTab.searchQuery]:
  /// the query is empty, or the workspace name or any member name contains it
  /// (case-insensitive). Member names come from the saved record, so a member
  /// whose directory is missing still matches by name.
  bool _matchesQuery(SavedWorkspace workspace, String query) {
    if (query.isEmpty) return true;
    final needle = query.toLowerCase();
    if (workspace.name.toLowerCase().contains(needle)) return true;
    for (final member in workspace.members) {
      if (member.name.toLowerCase().contains(needle)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _workspaces,
      builder: (context, _) {
        if (!_workspaces.loaded) {
          return const Center(child: CircularProgressIndicator());
        }
        final query = widget.searchQuery.trim();
        final workspaces = [
          for (final workspace in _workspaces.workspaces)
            if (_matchesQuery(workspace, query)) workspace,
        ];
        if (workspaces.isEmpty) {
          return RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: query.isNotEmpty
                      ? _NoSearchMatch(query: query)
                      : _EmptyWorkspaces(onCreate: _createWorkspace),
                ),
              ],
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            // While searching the trailing 新建工作区 button is hidden: a
            // filtered list is not the place to create a new record.
            itemCount: workspaces.length + (query.isEmpty ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == workspaces.length) {
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: TextButton.icon(
                      onPressed: _createWorkspace,
                      icon: const Icon(Icons.add, size: 20),
                      label: const Text('新建工作区'),
                    ),
                  ),
                );
              }
              final workspace = workspaces[index];
              final summary = _summaries[workspace.id];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: WorkspaceCard(
                  key: ValueKey('workspace-${workspace.id}'),
                  workspace: workspace,
                  onOpen: () => _open(workspace),
                  onAction: (action) => _onAction(workspace, action),
                  notDownloadedCount: summary?.notDownloaded ?? 0,
                  downloadingCount: _busyCount(workspace),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

enum _NotDownloadedAction { download, openAvailable }

enum _MissingAction { openAvailable, removeMissing }

/// The member currently being downloaded, paired with its registry project so
/// the progress dialog can read the live CloudCacheStatus.
class _MemberDownload {
  const _MemberDownload({required this.member, required this.project});

  final WorkspaceMember member;
  final Project project;
}

/// Honest progress text: only numbers the cache actually reported. When no
/// total is known yet, no count is shown; a count appears only while the
/// cache reports a non-zero total, and bytes only when any have downloaded.
String _downloadProgressLabel(CloudCacheStatus? status) {
  if (status == null) return '正在下载…';
  if (status.phase == CloudCachePhase.cached) return '已下载完成';
  if (status.phase == CloudCachePhase.failed) {
    return status.error ?? '下载失败';
  }
  if (status.totalFiles > 0) {
    final files = '${status.completedFiles}/${status.totalFiles} 个文件';
    if (status.downloadedBytes > 0) {
      return '$files · ${_formatBytes(status.downloadedBytes)}';
    }
    return files;
  }
  return '正在下载…';
}

String _formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100 || value == value.roundToDouble()
      ? value.round().toString()
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

/// The result of one download pass over the not-downloaded members.
/// [succeeded] and [failed] partition the attempted members; [signedOut]
/// means no download ran because there is no cloud session.
class _DownloadOutcome {
  const _DownloadOutcome({
    required this.succeeded,
    required this.failed,
    this.signedOut = false,
    this.error,
  });

  final List<WorkspaceMember> succeeded;
  final List<WorkspaceMember> failed;
  final bool signedOut;
  final String? error;
}

/// The member-cache summary for one workspace, filled by a background
/// filesystem resolve. Only provable counts are stored.
class _WorkspaceCacheSummary {
  const _WorkspaceCacheSummary({required this.notDownloaded});

  /// Members whose local checkout genuinely does not exist (filesystem check).
  final int notDownloaded;
}

class _NoSearchMatch extends StatelessWidget {
  const _NoSearchMatch({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off,
              size: 64,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              '没有叫「$query」的工作区',
              key: const ValueKey('workspace-search-empty'),
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyWorkspaces extends StatelessWidget {
  const _EmptyWorkspaces({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.workspaces_outline,
              size: 64,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              '把几个一起改的项目放成一个工作区',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '打开任意项目，在编辑器的文件树中点击工作区按钮，即可把多个项目保存为一个工作区。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.playlist_add, size: 20),
              label: const Text('选项目'),
            ),
          ],
        ),
      ),
    );
  }
}
