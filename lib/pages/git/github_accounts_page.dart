import 'dart:async';

import 'package:flutter/material.dart';

import '../../github/github_auth_controller.dart';
import '../../github/github_models.dart';
import '../../i18n/studio_localizations.dart';
import '../../shell/large_screen_controller.dart';
import '../../theme/qfli_tokens.dart';
import 'github_connection_panel.dart';

/// Dedicated secondary page for managing bound GitHub accounts, switching the
/// active account, re-authorizing, unbinding, and adding new accounts via
/// Device Flow or PAT.
class GitHubAccountsPage extends StatefulWidget {
  const GitHubAccountsPage({super.key, required this.controller, this.openUrl});

  final GitHubAuthController controller;

  /// Optional URL opener override for deterministic widget tests.
  final Future<void> Function(String url)? openUrl;

  @override
  State<GitHubAccountsPage> createState() => _GitHubAccountsPageState();
}

class _GitHubAccountsPageState extends State<GitHubAccountsPage> {
  bool _showAddPanel = false;
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _onAppResumed);
  }

  void _onAppResumed() {
    if (!mounted) return;
    unawaited(widget.controller.resumeDeviceOAuth(immediate: true));
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _switchAccount(GitHubBoundAccount item) async {
    await widget.controller.switchAccount(item.account.id);
    if (!mounted) return;
    final l10n = StudioLocalizations.of(context);
    _showSnackBar(l10n.githubSwitchedToAccount(item.account.login));
  }

  Future<void> _confirmUnbind(GitHubBoundAccount item) async {
    final l10n = StudioLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.githubUnbindConfirmTitle(item.account.login)),
        content: Text(l10n.githubUnbindConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: ValueKey('github-unbind-confirm-${item.account.id}'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.githubUnbind),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.controller.removeAccount(item.account.id);
    if (!mounted) return;
    _showSnackBar(l10n.githubUnboundAccount(item.account.login));
  }

  ShapeBorder _cardShape(BuildContext context) {
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    if (!largeScreen) {
      return const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll);
    }
    return RoundedRectangleBorder(
      borderRadius: QfliTokens.radiusAll,
      side: BorderSide(color: qfliTokens(context).line),
    );
  }

  Color? _cardColor(BuildContext context) {
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    return largeScreen ? qfliTokens(context).card : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.githubAccountsTitle)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final auth = widget.controller;
            final accounts = auth.accounts;
            final activeId = auth.activeAccountId;
            final hasPendingDevice = auth.deviceAuthorization != null;
            final showAddCard =
                accounts.isEmpty || _showAddPanel || hasPendingDevice;

            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: largeScreen ? 760 : 840),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    largeScreen ? 22 : 16,
                    16,
                    largeScreen ? 22 : 16,
                    32,
                  ),
                  children: [
                    if (accounts.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          l10n.githubBoundAccountsHeader(accounts.length),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                      Card(
                        margin: EdgeInsets.zero,
                        elevation: 0,
                        color: _cardColor(context),
                        shape: _cardShape(context),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < accounts.length; i++) ...[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: qfliTokens(context).line,
                                ),
                              _buildAccountTile(
                                context,
                                accounts[i],
                                isActive: accounts[i].account.id == activeId,
                                busy: auth.isBusy,
                                l10n: l10n,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (!showAddCard)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                          key: const ValueKey('github-add-account'),
                          onPressed: auth.isBusy
                              ? null
                              : () => setState(() => _showAddPanel = true),
                          style: FilledButton.styleFrom(
                            backgroundColor: qfliTokens(context).brand,
                            foregroundColor: qfliTokens(context).onBrand,
                            shape: const RoundedRectangleBorder(
                              borderRadius: QfliTokens.radiusAll,
                            ),
                          ),
                          icon: const Icon(Icons.person_add_outlined),
                          label: Text(l10n.githubAddAccount),
                        ),
                      ),
                    if (showAddCard) ...[
                      if (accounts.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.githubAddAccount,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                              if (!hasPendingDevice)
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _showAddPanel = false),
                                  child: Text(l10n.cancel),
                                ),
                            ],
                          ),
                        ),
                      Card(
                        margin: EdgeInsets.zero,
                        elevation: 0,
                        color: _cardColor(context),
                        shape: _cardShape(context),
                        clipBehavior: Clip.antiAlias,
                        child: GitHubConnectionPanel(
                          controller: auth,
                          cancelOnHide: false,
                          showConnectedHeader: false,
                          openUrl: widget.openUrl,
                          onAuthenticated: () {
                            if (mounted) {
                              setState(() => _showAddPanel = false);
                            }
                          },
                        ),
                      ),
                    ],
                    if (accounts.isEmpty && auth.hasConnection) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('github-disconnect'),
                          onPressed: auth.isBusy
                              ? null
                              : () => unawaited(auth.disconnect()),
                          icon: const Icon(Icons.link_off),
                          label: Text(l10n.githubDisconnect),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildAccountTile(
    BuildContext context,
    GitHubBoundAccount item, {
    required bool isActive,
    required bool busy,
    required StudioLocalizations l10n,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = qfliTokens(context);
    final account = item.account;
    final displayName = account.name != null && account.name!.trim().isNotEmpty
        ? account.name!.trim()
        : account.login;
    final methodLabel = item.authMethod == GitHubAuthMethod.oauthDevice
        ? l10n.githubAuthMethodOAuth
        : l10n.githubAuthMethodPat;

    return Padding(
      key: ValueKey('github-account-item-${account.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GitHubAccountAvatar(account: account, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 8),
                          Container(
                            key: ValueKey('github-active-badge-${account.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.brand,
                              borderRadius: QfliTokens.radiusAll,
                            ),
                            child: Text(
                              l10n.githubActiveAccountBadge,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.onBrand,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        if (item.requiresReauth) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              borderRadius: QfliTokens.radiusAll,
                            ),
                            child: Text(
                              l10n.githubNeedsReauthBadge,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@${account.login} · $methodLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!isActive)
                OutlinedButton.icon(
                  key: ValueKey('github-switch-${account.id}'),
                  onPressed: busy ? null : () => _switchAccount(item),
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: Text(l10n.githubSwitchAccount),
                ),
              TextButton.icon(
                key: ValueKey('github-reauth-${account.id}'),
                onPressed: busy
                    ? null
                    : () => setState(() => _showAddPanel = true),
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(l10n.githubReauthorize),
              ),
              TextButton.icon(
                key: ValueKey('github-unbind-${account.id}'),
                onPressed: busy ? null : () => _confirmUnbind(item),
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                icon: const Icon(Icons.link_off, size: 18),
                label: Text(l10n.githubUnbind),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Safe rounded avatar for a GitHub account with deterministic initial fallback.
class GitHubAccountAvatar extends StatelessWidget {
  const GitHubAccountAvatar({super.key, required this.account, this.size = 40});

  final GitHubAccount account;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final scheme = Theme.of(context).colorScheme;
    final initial = account.login.isNotEmpty
        ? account.login.substring(0, 1).toUpperCase()
        : 'G';
    final fallback = Center(
      child: Text(
        initial,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    final avatarUrl = account.avatarUrl;
    final validUrl =
        avatarUrl != null &&
        avatarUrl.trim().isNotEmpty &&
        (Uri.tryParse(avatarUrl)?.scheme == 'https');

    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.tonal,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: validUrl
          ? Image.network(
              avatarUrl,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            )
          : fallback,
    );
  }
}
