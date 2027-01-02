import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../github/github_auth_controller.dart';
import '../../github/github_models.dart';
import '../../i18n/studio_localizations.dart';
import '../../services/runner_service.dart';
import '../../theme/qfli_tokens.dart';
import 'github_api_error_localizations.dart';

/// GitHub connection controls for the GitHub account management page and the
/// standalone repository picker.
///
/// The host restores and disposes [controller]. When [cancelOnHide] is true
/// (default, used by standalone/legacy picker panels), hiding or covering this
/// panel cancels a device flow it started. When [cancelOnHide] is false (used
/// by the dedicated secondary management page), an active `device_code` session
/// is retained across navigation and backgrounding until completed, expired,
/// denied, or explicitly cancelled.
class GitHubConnectionPanel extends StatefulWidget {
  const GitHubConnectionPanel({
    super.key,
    required this.controller,
    this.isActive = true,
    this.cancelOnHide = true,
    this.showConnectedHeader = true,
    this.openUrl,
    this.onAuthenticated,
  });

  final GitHubAuthController controller;
  final bool isActive;
  final bool cancelOnHide;
  final bool showConnectedHeader;
  final Future<void> Function(String url)? openUrl;
  final VoidCallback? onAuthenticated;

  @override
  State<GitHubConnectionPanel> createState() => _GitHubConnectionPanelState();
}

class _GitHubConnectionPanelState extends State<GitHubConnectionPanel>
    with AutomaticKeepAliveClientMixin {
  final _pat = TextEditingController();
  GitHubAuthMethod _method = GitHubAuthMethod.oauthDevice;
  _PanelDeviceFlow? _deviceFlow;
  AppLifecycleListener? _lifecycleListener;
  bool _active = true;
  bool _reconnecting = false;
  String? _actionError;
  String? _lastAutoCopiedCode;

  bool get _ownsPendingDeviceFlow => _deviceFlow?.finished == false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _onAppResumed);
    widget.controller.addListener(_onControllerChanged);
  }

  void _onAppResumed() {
    if (!mounted) return;
    unawaited(widget.controller.resumeDeviceOAuth(immediate: true));
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final code = widget.controller.deviceAuthorization?.userCode;
    if (code != null && code != _lastAutoCopiedCode && _ownsPendingDeviceFlow) {
      _lastAutoCopiedCode = code;
      unawaited(_copyCodeSilentlyWithNotice(code, openingBrowser: true));
    } else if (code == null) {
      _lastAutoCopiedCode = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateVisibility();
  }

  @override
  void didUpdateWidget(GitHubConnectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      if (widget.cancelOnHide) _cancelOwnedDeviceFlow();
      _pat.clear();
      _reconnecting = false;
      _actionError = null;
      _lastAutoCopiedCode = null;
    }
    _updateVisibility();
  }

  void _updateVisibility() {
    _active =
        widget.isActive &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    if (!_active) {
      _pat.clear();
      if (widget.cancelOnHide) {
        _cancelOwnedDeviceFlow();
      }
    }
  }

  void _cancelOwnedDeviceFlow() {
    final flow = _deviceFlow;
    if (flow == null) return;
    _deviceFlow = null;
    // An inherited visibility change or disposal can occur during a parent
    // build. Defer notification until the current build has finished.
    unawaited(
      Future<void>.microtask(() async {
        try {
          await flow.cancel();
        } catch (_) {
          // Lifecycle cleanup must not expose transport/credential errors.
        }
      }),
    );
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    widget.controller.removeListener(_onControllerChanged);
    if (widget.cancelOnHide) {
      _cancelOwnedDeviceFlow();
    } else {
      _deviceFlow?.finish();
      _deviceFlow = null;
    }
    _pat.dispose();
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

  Future<void> _copyCodeSilentlyWithNotice(
    String code, {
    required bool openingBrowser,
  }) async {
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted) return;
      final l10n = StudioLocalizations.of(context);
      _showSnackBar(
        openingBrowser
            ? l10n.githubCodeCopiedOpeningBrowser(code)
            : l10n.githubCodeCopied(code),
      );
    } on Object {
      // Clipboard failure must never block opening the browser or polling.
    }
  }

  Future<void> _openBrowserWithAutoCopy(
    GitHubDeviceAuthorization device,
  ) async {
    await _copyCodeSilentlyWithNotice(device.userCode, openingBrowser: true);
    final opener = widget.openUrl ?? RunnerService.openUrl;
    await _invoke(() => opener(device.verificationUri.toString()));
  }

  Future<void> _copyCode(String code) async {
    await _invoke(() async {
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted) return;
      _showSnackBar(StudioLocalizations.of(context).githubCodeCopied(code));
    });
  }

  Future<void> _invoke(Future<void> Function() action) async {
    final controller = widget.controller;
    setState(() => _actionError = null);
    try {
      await action();
    } catch (_) {
      if (mounted && controller == widget.controller) {
        setState(
          () => _actionError = StudioLocalizations.of(
            context,
          ).githubRequestFailed,
        );
      }
    }
  }

  Future<void> _beginDeviceOAuth() async {
    final controller = widget.controller;
    if (!_active || controller.isBusy || _ownsPendingDeviceFlow) return;
    final flow = _PanelDeviceFlow(controller);
    _deviceFlow = flow;
    await _invoke(() async {
      try {
        await controller.beginDeviceOAuth();
      } finally {
        flow.finish();
      }
    });
    if (!mounted || _deviceFlow != flow) return;
    setState(() {
      _deviceFlow = null;
      if (controller.status == GitHubAuthStatus.authenticated) {
        _reconnecting = false;
      }
    });
    if (controller.status == GitHubAuthStatus.authenticated) {
      widget.onAuthenticated?.call();
    }
  }

  Future<void> _retryDeviceOAuth() async {
    final controller = widget.controller;
    if (!_active) return;
    await _invoke(() => controller.resumeDeviceOAuth(immediate: true));
    if (mounted &&
        controller == widget.controller &&
        controller.status == GitHubAuthStatus.authenticated) {
      setState(() => _reconnecting = false);
      widget.onAuthenticated?.call();
    }
  }

  Future<void> _restartDeviceOAuth() async {
    final controller = widget.controller;
    if (!_active) return;
    _deviceFlow?.finish();
    final flow = _PanelDeviceFlow(controller);
    _deviceFlow = flow;
    await _invoke(() async {
      try {
        await controller.restartDeviceOAuth();
      } finally {
        flow.finish();
      }
    });
    if (!mounted || _deviceFlow != flow) return;
    setState(() {
      _deviceFlow = null;
      if (controller.status == GitHubAuthStatus.authenticated) {
        _reconnecting = false;
      }
    });
    if (controller.status == GitHubAuthStatus.authenticated) {
      widget.onAuthenticated?.call();
    }
  }

  Future<void> _cancelDeviceOAuth() async {
    final flow = _deviceFlow;
    _deviceFlow = null;
    if (flow != null) {
      await _invoke(flow.cancel);
    } else {
      await _invoke(widget.controller.cancelDeviceOAuth);
    }
  }

  Future<void> _changeMethod(GitHubAuthMethod method) async {
    final controller = widget.controller;
    if (!_active || (controller.isBusy && !_ownsPendingDeviceFlow)) return;
    if (_ownsPendingDeviceFlow || controller.hasPendingDeviceAuthorization) {
      await _cancelDeviceOAuth();
    }
    if (!mounted || controller != widget.controller) return;
    _pat.clear();
    setState(() {
      _method = method;
      _actionError = null;
    });
  }

  Future<void> _signInPat() async {
    final controller = widget.controller;
    final value = _pat.text.trim();
    if (!_active || controller.isBusy || value.isEmpty) return;
    _pat.clear();
    FocusScope.of(context).unfocus();
    await _invoke(() => controller.signInWithPat(value));
    if (mounted &&
        controller == widget.controller &&
        controller.status == GitHubAuthStatus.authenticated) {
      setState(() => _reconnecting = false);
      widget.onAuthenticated?.call();
    }
  }

  Future<void> _disconnect() async {
    _deviceFlow = null;
    _pat.clear();
    setState(() => _reconnecting = false);
    await _invoke(widget.controller.disconnect);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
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
        final device = auth.deviceAuthorization;
        final hasPendingDevice = device != null || _ownsPendingDeviceFlow;
        final showAuthForm =
            !widget.showConnectedHeader ||
            !signedIn ||
            _reconnecting ||
            device != null;
        final canChangeMethod = _active && (!auth.isBusy || hasPendingDevice);
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_actionError ??
                      (auth.errorMessage == null ? null : displayedAuthError)
                  case final error?) ...[
                Text(
                  error,
                  key: const ValueKey('github-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 12),
              ],
              if (widget.showConnectedHeader &&
                  (auth.hasConnection || signedIn)) ...[
                Text(
                  auth.account?.login ?? 'GitHub',
                  key: const ValueKey('github-account'),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('github-reconnect'),
                      onPressed: !_active || auth.isBusy
                          ? null
                          : () {
                              setState(() => _reconnecting = true);
                            },
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        l10n.isEnglish
                            ? 'Reconnect GitHub'
                            : l10n.isTraditionalChinese
                            ? '重新連接 GitHub'
                            : '重新连接 GitHub',
                      ),
                    ),
                    TextButton.icon(
                      key: const ValueKey('github-disconnect'),
                      onPressed: _active ? _disconnect : null,
                      icon: const Icon(Icons.link_off),
                      label: Text(l10n.githubDisconnect),
                    ),
                  ],
                ),
              ],
              if (showAuthForm) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(l10n.githubOAuth),
                      avatar: const Icon(Icons.open_in_browser, size: 18),
                      selected: _method == GitHubAuthMethod.oauthDevice,
                      onSelected: canChangeMethod
                          ? (_) => _changeMethod(GitHubAuthMethod.oauthDevice)
                          : null,
                    ),
                    ChoiceChip(
                      label: Text(l10n.githubPat),
                      avatar: const Icon(Icons.key, size: 18),
                      selected: _method == GitHubAuthMethod.personalAccessToken,
                      onSelected: canChangeMethod
                          ? (_) => _changeMethod(
                              GitHubAuthMethod.personalAccessToken,
                            )
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (_method == GitHubAuthMethod.oauthDevice) ...[
                  Text(l10n.githubOAuthHint),
                  const SizedBox(height: 12),
                  if (device != null) ...[
                    Text(l10n.githubAuthorizationCode),
                    SelectableText(
                      device.userCode,
                      key: const ValueKey('github-user-code'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    SelectableText(device.verificationUri.toString()),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('github-copy-code'),
                          onPressed: !_active
                              ? null
                              : () => _copyCode(device.userCode),
                          icon: const Icon(Icons.copy),
                          label: Text(l10n.githubCopyCode),
                        ),
                        FilledButton.icon(
                          key: const ValueKey('github-open-browser'),
                          onPressed: !_active
                              ? null
                              : () => _openBrowserWithAutoCopy(device),
                          icon: const Icon(Icons.open_in_browser),
                          label: Text(l10n.githubOpenBrowser),
                        ),
                        FilledButton.tonalIcon(
                          key: const ValueKey('github-retry-poll'),
                          onPressed: !_active ? null : _retryDeviceOAuth,
                          icon: const Icon(Icons.sync),
                          label: Text(l10n.githubRetryCheckAuth),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      auth.isDeviceAuthorizationRetrying
                          ? l10n.githubTransientNetworkNotice
                          : l10n.githubWaiting,
                      key: const ValueKey('github-device-status'),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          key: const ValueKey('github-restart-oauth'),
                          onPressed: !_active ? null : _restartDeviceOAuth,
                          child: Text(l10n.githubRestartDeviceFlow),
                        ),
                        TextButton(
                          key: const ValueKey('github-cancel-oauth'),
                          onPressed: !_active ? null : _cancelDeviceOAuth,
                          child: Text(l10n.cancel),
                        ),
                      ],
                    ),
                  ] else ...[
                    FilledButton.icon(
                      key: const ValueKey('github-oauth-connect'),
                      onPressed: !_active || auth.isBusy
                          ? null
                          : _beginDeviceOAuth,
                      icon: const Icon(Icons.login),
                      label: Text(l10n.githubConnect),
                    ),
                    if (_ownsPendingDeviceFlow)
                      TextButton(
                        key: const ValueKey('github-cancel-oauth'),
                        onPressed: !_active ? null : _cancelDeviceOAuth,
                        child: Text(l10n.cancel),
                      ),
                  ],
                ] else ...[
                  TextField(
                    key: const ValueKey('github-pat'),
                    controller: _pat,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: _active && !auth.isBusy,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: l10n.githubPatHint,
                      border: const OutlineInputBorder(
                        borderRadius: QfliTokens.radiusAll,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _signInPat(),
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.githubPatPrivacy),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const ValueKey('github-pat-connect'),
                    onPressed:
                        !_active || auth.isBusy || _pat.text.trim().isEmpty
                        ? null
                        : _signInPat,
                    icon: const Icon(Icons.login),
                    label: Text(l10n.githubConnect),
                  ),
                ],
              ],
              if (auth.isBusy) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PanelDeviceFlow {
  _PanelDeviceFlow(this.controller) {
    controller.addListener(_authChanged);
  }

  final GitHubAuthController controller;
  bool finished = false;

  // A disconnected or completed flow may still be awaiting its polling sleep.
  // Observe terminal state synchronously so a later PAT/restore request cannot
  // be mistaken for this panel's still-pending device request.
  void _authChanged() {
    if (controller.status != GitHubAuthStatus.loading &&
        controller.status != GitHubAuthStatus.awaitingDeviceAuthorization) {
      finish();
    }
  }

  void finish() {
    if (finished) return;
    finished = true;
    controller.removeListener(_authChanged);
  }

  Future<void> cancel() async {
    if (finished) return;
    try {
      await controller.cancelDeviceOAuth();
    } finally {
      finish();
    }
  }
}
