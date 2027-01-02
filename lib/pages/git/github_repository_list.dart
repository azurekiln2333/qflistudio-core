import 'dart:async';

import 'package:flutter/material.dart';

import '../../github/github_auth_controller.dart';
import '../../github/github_models.dart';
import '../../i18n/studio_localizations.dart';
import '../../theme/qfli_tokens.dart';
import '../../widgets/project_avatar.dart';
import 'github_api_error_localizations.dart';

/// Inline repository browser. The host owns authentication, clone/open work,
/// and progress. This widget never pushes or pops a route or cancels shared I/O.
class GitHubRepositoryList extends StatefulWidget {
  const GitHubRepositoryList({
    super.key,
    required this.controller,
    required Future<void> Function(GitHubRepository) onOpenRepository,
    required VoidCallback onConnect,
    this.actionLabel,
    this.isCloned,
    this.progress,
    this.searchQuery = '',
  }) : _onOpenRepository = onOpenRepository,
       _onConnect = onConnect,
       _selectionMode = false;

  /// Checkbox presentation used by the legacy multi-repository picker.
  const GitHubRepositoryList.selection({
    super.key,
    required this.controller,
    this.searchQuery = '',
  }) : _onOpenRepository = null,
       _onConnect = null,
       _selectionMode = true,
       actionLabel = null,
       isCloned = null,
       progress = null;

  final GitHubAuthController controller;
  final Future<void> Function(GitHubRepository)? _onOpenRepository;
  final VoidCallback? _onConnect;
  final bool _selectionMode;

  /// Defaults to "Clone". Hosts can return "Open" for mapped local projects.
  final String? Function(GitHubRepository)? actionLabel;

  /// Reports whether a repository is already cloned locally. Defaults to false.
  final bool Function(GitHubRepository)? isCloned;
  final Widget? progress;

  /// Optional search query provided by the host (e.g. Home's shared top search
  /// bar). Empty shows every loaded repository. Matching is case-insensitive
  /// and trims surrounding whitespace against repository fullName and
  /// description.
  final String searchQuery;

  @override
  State<GitHubRepositoryList> createState() => _GitHubRepositoryListState();
}

class _GitHubRepositoryListState extends State<GitHubRepositoryList> {
  String? _actionError;
  int? _openingId;
  int _revision = 0;

  @override
  void didUpdateWidget(GitHubRepositoryList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _revision++;
      _openingId = null;
      _actionError = null;
    }
  }

  Future<void> _invoke(Future<void> Function() action) async {
    final revision = _revision;
    final accountId = widget.controller.account?.id;
    setState(() => _actionError = null);
    try {
      await action();
    } catch (_) {
      if (mounted &&
          revision == _revision &&
          accountId == widget.controller.account?.id) {
        setState(
          () => _actionError = StudioLocalizations.of(
            context,
          ).githubRequestFailed,
        );
      }
    }
  }

  Future<void> _open(GitHubRepository repository) async {
    if (_openingId != null ||
        widget.controller.status != GitHubAuthStatus.authenticated) {
      return;
    }
    final revision = _revision;
    setState(() => _openingId = repository.id);
    await _invoke(() => widget._onOpenRepository!(repository));
    if (mounted && revision == _revision) {
      setState(() => _openingId = null);
    }
  }

  static const double _maxContentWidth = 1360;
  static const double _wideBreakpoint = 720;

  String _resolveActionLabel(
    GitHubRepository repository,
    StudioLocalizations l10n,
  ) => widget.actionLabel?.call(repository) ?? l10n.githubClone;

  bool _resolveIsCloned(GitHubRepository repository) =>
      widget.isCloned?.call(repository) ?? false;

  Future<void> _showRepositoryDetails(
    GitHubRepository repository,
    StudioLocalizations l10n,
  ) async {
    final shouldOpen = await showDialog<bool>(
      context: context,
      builder: (context) => _GitHubRepositoryDetailDialog(
        repository: repository,
        l10n: l10n,
        isCloned: _resolveIsCloned(repository),
        actionLabel: _resolveActionLabel(repository, l10n),
        actionDisabled: _openingId != null,
      ),
    );
    if (shouldOpen == true && mounted) {
      unawaited(_open(repository));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final auth = widget.controller;
      final l10n = StudioLocalizations.of(context);
      final displayedAuthError = localizeGitHubApiError(
        l10n,
        auth.errorMessage ?? '',
        statusCode: auth.errorStatusCode,
      );
      final signedIn = auth.status == GitHubAuthStatus.authenticated;
      final query = widget.searchQuery.trim().toLowerCase();
      final repositories = signedIn
          ? auth.repositories
                .where(
                  (repository) =>
                      query.isEmpty ||
                      repository.fullName.toLowerCase().contains(query) ||
                      (repository.description ?? '').toLowerCase().contains(
                        query,
                      ),
                )
                .toList()
          : <GitHubRepository>[];
      return RefreshIndicator(
        onRefresh: () => _invoke(auth.refreshRepositories),
        child: CustomScrollView(
          key: const ValueKey('github-repositories'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?widget.progress,
                        if (_actionError ??
                                (auth.errorMessage == null
                                    ? null
                                    : displayedAuthError)
                            case final error?)
                          Text(
                            error,
                            key: const ValueKey('github-error'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (signedIn) ...[
                          Text(
                            auth.account?.login ?? '',
                            key: const ValueKey('github-account'),
                          ),
                          Text(
                            l10n.githubRepositoryScope,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              TextButton.icon(
                                key: const ValueKey('github-refresh'),
                                onPressed: auth.isLoadingRepositories
                                    ? null
                                    : () => _invoke(auth.refreshRepositories),
                                icon: const Icon(Icons.refresh),
                                label: Text(l10n.refresh),
                              ),
                              if (widget._selectionMode) ...[
                                TextButton(
                                  onPressed: auth.selectVisibleRepositories,
                                  child: Text(l10n.githubSelectLoaded),
                                ),
                                TextButton(
                                  onPressed: auth.clearSelection,
                                  child: Text(l10n.githubClearSelection),
                                ),
                              ],
                            ],
                          ),
                          Text(
                            l10n.githubLoadedCount(auth.repositories.length),
                          ),
                          if (auth.isLoadingRepositories)
                            const LinearProgressIndicator(),
                        ] else ...[
                          if (auth.isBusy) const LinearProgressIndicator(),
                          if (widget._onConnect != null)
                            FilledButton.icon(
                              key: const ValueKey('github-connect'),
                              onPressed: widget._onConnect,
                              icon: const Icon(Icons.link),
                              label: Text(l10n.githubConnect),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (widget._selectionMode)
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _selectionTile(repositories[index], l10n),
                  childCount: repositories.length,
                ),
              )
            else if (repositories.isNotEmpty)
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final tokens = qfliTokens(context);
                  final width = constraints.crossAxisExtent;
                  if (width > _wideBreakpoint) {
                    final horizontalPadding = ((width - _maxContentWidth) / 2)
                        .clamp(16.0, double.infinity);
                    final scale = MediaQuery.textScalerOf(context).scale(1);
                    final itemExtent = (42 + 76 * scale)
                        .clamp(112.0, 240.0)
                        .toDouble();
                    return SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPadding,
                        4,
                        horizontalPadding,
                        8,
                      ),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 460,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          mainAxisExtent: itemExtent,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => ClipRRect(
                            borderRadius: QfliTokens.radiusAll,
                            child: ColoredBox(
                              color: tokens.card,
                              child: _repositoryCard(
                                repositories[index],
                                l10n,
                                borderRadius: QfliTokens.radiusAll,
                              ),
                            ),
                          ),
                          childCount: repositories.length,
                        ),
                      ),
                    );
                  }
                  return SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final first = index == 0;
                        final last = index == repositories.length - 1;
                        final rowRadius = BorderRadius.vertical(
                          top: first
                              ? const Radius.circular(QfliTokens.radius)
                              : Radius.zero,
                          bottom: last
                              ? const Radius.circular(QfliTokens.radius)
                              : Radius.zero,
                        );
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (index > 0)
                              const SizedBox(
                                key: ValueKey('github-list-gap'),
                                height: 2,
                              ),
                            ClipRRect(
                              key: first
                                  ? const ValueKey('github-list-block')
                                  : null,
                              borderRadius: rowRadius,
                              child: ColoredBox(
                                color: tokens.card,
                                child: _repositoryCard(
                                  repositories[index],
                                  l10n,
                                  borderRadius: rowRadius,
                                ),
                              ),
                            ),
                          ],
                        );
                      }, childCount: repositories.length),
                    ),
                  );
                },
              ),
            if (signedIn)
              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: _maxContentWidth,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          if (repositories.isEmpty &&
                              !auth.isLoadingRepositories)
                            Text(l10n.githubNoRepositories),
                          if (auth.hasMoreRepositories)
                            OutlinedButton(
                              key: const ValueKey('github-load-more'),
                              onPressed: auth.isLoadingRepositories
                                  ? null
                                  : () => _invoke(auth.loadNextRepositoryPage),
                              child: Text(l10n.githubLoadMore),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _selectionTile(GitHubRepository repository, StudioLocalizations l10n) {
    final details = [
      if (repository.isPrivate) l10n.githubPrivate,
      if (repository.archived) l10n.githubArchived,
      if (repository.description?.isNotEmpty == true) repository.description!,
    ].join(' · ');
    return CheckboxListTile(
      key: ValueKey('github-repository-${repository.id}'),
      value: widget.controller.selectedRepositoryIds.contains(repository.id),
      onChanged: (value) => widget.controller.setRepositorySelected(
        repository.id,
        value ?? false,
      ),
      title: Text(repository.fullName),
      subtitle: Text(details),
      controlAffinity: ListTileControlAffinity.leading,
    );
  }

  Widget _repositoryCard(
    GitHubRepository repository,
    StudioLocalizations l10n, {
    required BorderRadius borderRadius,
  }) {
    return _GitHubRepositoryCard(
      key: ValueKey('github-repository-${repository.id}'),
      repository: repository,
      l10n: l10n,
      isCloned: _resolveIsCloned(repository),
      actionLabel: _resolveActionLabel(repository, l10n),
      isOpening: _openingId == repository.id,
      actionDisabled: _openingId != null,
      borderRadius: borderRadius,
      onOpen: () => _open(repository),
      onShowDetails: () => unawaited(_showRepositoryDetails(repository, l10n)),
    );
  }
}

class _GitHubRepositoryCard extends StatelessWidget {
  const _GitHubRepositoryCard({
    super.key,
    required this.repository,
    required this.l10n,
    required this.isCloned,
    required this.actionLabel,
    required this.isOpening,
    required this.actionDisabled,
    required this.borderRadius,
    required this.onOpen,
    required this.onShowDetails,
  });

  final GitHubRepository repository;
  final StudioLocalizations l10n;
  final bool isCloned;
  final String actionLabel;
  final bool isOpening;
  final bool actionDisabled;
  final BorderRadius borderRadius;
  final VoidCallback onOpen;
  final VoidCallback onShowDetails;

  String get _inlineDescription {
    final raw = repository.description?.trim() ?? '';
    if (raw.isEmpty) return '';
    return raw.replaceAll(RegExp(r'\s+'), ' ');
  }

  String _metaLine() {
    final parts = <String>[
      repository.isPrivate ? l10n.githubPrivate : l10n.githubPublic,
      if (repository.archived) l10n.githubArchived,
      if (repository.language?.trim().isNotEmpty == true)
        repository.language!.trim(),
      if (repository.defaultBranch?.trim().isNotEmpty == true)
        repository.defaultBranch!.trim(),
    ];
    return parts.join(' · ');
  }

  Widget _buildCloneStatusBadge(QfliTokens tokens, TextTheme textTheme) {
    final background = isCloned ? tokens.tonal : tokens.sunk;
    final foreground = isCloned ? tokens.onTonal : tokens.mute;
    return DecoratedBox(
      key: ValueKey('github-clone-status-${repository.id}'),
      decoration: BoxDecoration(
        color: background,
        borderRadius: QfliTokens.radiusAll,
        border: isCloned ? null : Border.all(color: tokens.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isCloned) ...[
              Icon(Icons.check, size: 12, color: foreground),
              const SizedBox(width: 2),
            ],
            Flexible(
              child: Text(
                isCloned ? l10n.githubCloned : l10n.githubNotCloned,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final textTheme = Theme.of(context).textTheme;
    final preview = _inlineDescription;
    final meta = _metaLine();

    final avatar = ExcludeSemantics(
      child: ProjectAvatar(
        projectId: 'github-${repository.id}',
        name: repository.name,
        size: 44,
        language: repository.language,
        badgeGapColor: tokens.card,
      ),
    );

    final statusBadge = _buildCloneStatusBadge(tokens, textTheme);

    final textColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          repository.fullName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: tokens.ink,
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Flexible(flex: 0, child: statusBadge),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                meta,
                key: ValueKey('github-meta-${repository.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(color: tokens.mute),
              ),
            ),
          ],
        ),
        if (preview.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            preview,
            key: ValueKey('github-description-preview-${repository.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: tokens.mute),
          ),
        ],
      ],
    );

    final cloneButton = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 160),
      child: FilledButton.tonal(
        key: ValueKey('github-open-${repository.id}'),
        onPressed: actionDisabled ? null : onOpen,
        style: FilledButton.styleFrom(
          backgroundColor: tokens.tonal,
          foregroundColor: tokens.onTonal,
          elevation: 0,
          shape: QfliTokens.shape,
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        child: Text(actionLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: borderRadius,
        onTap: onShowDetails,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1);
                  final wrapActions =
                      constraints.maxWidth < 240 ||
                      (constraints.maxWidth < 300 && textScale >= 1.5);
                  if (wrapActions) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            avatar,
                            const SizedBox(width: 14),
                            Expanded(child: textColumn),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: cloneButton,
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(child: textColumn),
                      const SizedBox(width: 12),
                      cloneButton,
                    ],
                  );
                },
              ),
            ),
            if (isOpening) const LinearProgressIndicator(minHeight: 3),
          ],
        ),
      ),
    );
  }
}

class _GitHubRepositoryDetailDialog extends StatelessWidget {
  const _GitHubRepositoryDetailDialog({
    required this.repository,
    required this.l10n,
    required this.isCloned,
    required this.actionLabel,
    required this.actionDisabled,
  });

  final GitHubRepository repository;
  final StudioLocalizations l10n;
  final bool isCloned;
  final String actionLabel;
  final bool actionDisabled;

  String _visibilitySummary() {
    final parts = <String>[
      repository.isPrivate ? l10n.githubPrivate : l10n.githubPublic,
      if (repository.archived) l10n.githubArchived,
      if (repository.isFork) 'Fork',
    ];
    return parts.join(' · ');
  }

  String _formatSize(int sizeKb) {
    if (sizeKb < 1024) return '$sizeKb KB';
    final mb = sizeKb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    return '${(mb / 1024).toStringAsFixed(1)} GB';
  }

  String _formatTimestamp(DateTime timestamp) {
    final local = timestamp.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final textTheme = Theme.of(context).textTheme;
    final description = repository.description?.trim() ?? '';
    final updatedAt = repository.pushedAt ?? repository.updatedAt;

    return Dialog(
      key: ValueKey('github-repository-detail-dialog-${repository.id}'),
      shape: QfliTokens.shape,
      backgroundColor: tokens.card,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProjectAvatar(
                    projectId: 'github-${repository.id}',
                    name: repository.name,
                    size: 48,
                    language: repository.language,
                    badgeGapColor: tokens.card,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          repository.fullName,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: tokens.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _visibilitySummary(),
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.mute,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close, size: 20, color: tokens.mute),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: tokens.sunk,
                          borderRadius: QfliTokens.radiusAll,
                          border: Border.all(color: tokens.line),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.githubDescription,
                              style: textTheme.labelSmall?.copyWith(
                                color: tokens.mute,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              description.isEmpty
                                  ? l10n.githubNoDescription
                                  : description,
                              key: ValueKey(
                                'github-detail-description-${repository.id}',
                              ),
                              style: textTheme.bodyMedium?.copyWith(
                                color: description.isEmpty
                                    ? tokens.mute
                                    : tokens.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _DetailInfoRow(
                        icon: isCloned
                            ? Icons.check_circle_outline
                            : Icons.cloud_download_outlined,
                        label: l10n.githubCloneStatus,
                        value: isCloned
                            ? l10n.githubCloned
                            : l10n.githubNotCloned,
                      ),
                      _DetailInfoRow(
                        icon: repository.isPrivate
                            ? Icons.lock_outline
                            : Icons.public_outlined,
                        label: l10n.githubVisibility,
                        value: _visibilitySummary(),
                      ),
                      if (repository.defaultBranch?.trim().isNotEmpty == true)
                        _DetailInfoRow(
                          icon: Icons.call_split_outlined,
                          label: l10n.githubDefaultBranch,
                          value: repository.defaultBranch!.trim(),
                          monospace: true,
                        ),
                      if (repository.language?.trim().isNotEmpty == true)
                        _DetailInfoRow(
                          icon: Icons.code_outlined,
                          label: l10n.githubLanguage,
                          value: repository.language!.trim(),
                        ),
                      if (repository.stargazersCount != null)
                        _DetailInfoRow(
                          icon: Icons.star_outline_rounded,
                          label: l10n.githubStars,
                          value: '${repository.stargazersCount}',
                        ),
                      if (repository.sizeKb != null)
                        _DetailInfoRow(
                          icon: Icons.storage_outlined,
                          label: l10n.githubSize,
                          value: _formatSize(repository.sizeKb!),
                        ),
                      if (updatedAt != null)
                        _DetailInfoRow(
                          icon: Icons.schedule_outlined,
                          label: l10n.githubUpdatedAt,
                          value: _formatTimestamp(updatedAt),
                        ),
                      _DetailInfoRow(
                        icon: Icons.link_outlined,
                        label: l10n.githubRepositoryUrl,
                        value: repository.htmlUrl,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: tokens.line),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: ValueKey('github-detail-close-${repository.id}'),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(l10n.close),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    key: ValueKey('github-detail-open-${repository.id}'),
                    onPressed: actionDisabled
                        ? null
                        : () => Navigator.of(context).pop(true),
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.tonal,
                      foregroundColor: tokens.onTonal,
                      elevation: 0,
                      shape: QfliTokens.shape,
                    ),
                    child: Text(actionLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailInfoRow extends StatelessWidget {
  const _DetailInfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: tokens.mute),
          const SizedBox(width: 10),
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(color: tokens.mute),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: textTheme.bodyMedium?.copyWith(
                color: tokens.ink,
                fontFamily: monospace ? 'RobotoMono' : null,
                fontFamilyFallback: monospace ? const ['monospace'] : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
