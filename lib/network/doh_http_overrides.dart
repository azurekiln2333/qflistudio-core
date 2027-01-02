import 'dart:io';

import '../store/settings_store.dart';
import 'doh_config.dart';
import 'doh_resolver.dart';

/// 全局 HTTP 拦截器：将应用内所有 `dart:io` `HttpClient` 及 `package:http` 请求
/// （含 GitHub API、GitHub OAuth / Device Flow、仓库列表与资源下载）接入全局 DoH 解析。
class DohHttpOverrides extends HttpOverrides {
  DohHttpOverrides({
    required this.resolver,
    this.connectTimeout = const Duration(seconds: 10),
  });

  final DohResolver resolver;
  final Duration connectTimeout;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) {
      return _connectionFactory(uri, proxyHost, proxyPort, context);
    };
    return client;
  }

  Future<ConnectionTask<Socket>> _connectionFactory(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
    SecurityContext? securityContext,
  ) async {
    final isSecure = uri.scheme.toLowerCase() == 'https';
    final port = uri.hasPort ? uri.port : (isSecure ? 443 : 80);

    // 配置了 HTTP 代理时直接连代理，由代理侧解析目标域名。
    if (proxyHost != null) {
      return Socket.startConnect(proxyHost, proxyPort ?? port);
    }

    // DoH 关闭或命中本地/IP/局域网跳过规则时直连系统 DNS。
    if (!resolver.config.enabled || DohResolver.shouldBypassHost(uri.host)) {
      if (isSecure) {
        return SecureSocket.startConnect(
          uri.host,
          port,
          context: securityContext,
        );
      }
      return Socket.startConnect(uri.host, port);
    }

    final addresses = await resolver.resolve(uri.host);
    if (addresses.isEmpty) {
      // DoH 全部节点不可用时自动回退到系统 DNS。
      if (isSecure) {
        return SecureSocket.startConnect(
          uri.host,
          port,
          context: securityContext,
        );
      }
      return Socket.startConnect(uri.host, port);
    }

    return connectWithResolvedIps(
      uri: uri,
      port: port,
      addresses: addresses,
      securityContext: securityContext,
      connectTimeout: connectTimeout,
      fallbackToSystemDns: true,
    );
  }
}

/// 应用级全局 DoH 管理器：负责将 `SettingsStore` 与 `DohResolver` / `HttpOverrides.global` 联动。
class GlobalDohManager {
  GlobalDohManager._();

  static final GlobalDohManager instance = GlobalDohManager._();

  final DohResolver resolver = DohResolver();
  SettingsStore? _boundSettings;
  VoidCallback? _settingsListener;

  DohConfig get config => resolver.config;

  /// 更新全局 DoH 配置并立即刷新解析器缓存。
  void applyConfig(DohConfig config) {
    resolver.updateConfig(config);
  }

  /// 将全局 DoH 拦截器安装到 `HttpOverrides.global`。
  ///
  /// 默认不覆盖测试环境已安装的自定义 `HttpOverrides`（如 Flutter widget test 的拦截器）；
  /// 传入 `force: true` 时强制覆盖。
  void install({bool force = false}) {
    final current = HttpOverrides.current;
    if (force || current == null || current is DohHttpOverrides) {
      HttpOverrides.global = DohHttpOverrides(resolver: resolver);
    }
  }

  /// 绑定到 [SettingsStore]：立即应用当前配置，并在后续每次设置变更时实时同步。
  void bindSettings(SettingsStore settings, {bool forceInstall = false}) {
    if (!identical(_boundSettings, settings)) {
      if (_boundSettings != null && _settingsListener != null) {
        _boundSettings!.removeListener(_settingsListener!);
      }
      _boundSettings = settings;
      _settingsListener = () => applyConfig(settings.dohConfig);
      settings.addListener(_settingsListener!);
    }
    applyConfig(settings.dohConfig);
    install(force: forceInstall);
  }

  /// 解绑指定设置存储（供测试清理用）。
  void unbindSettings(SettingsStore settings) {
    if (identical(_boundSettings, settings) && _settingsListener != null) {
      settings.removeListener(_settingsListener!);
      _boundSettings = null;
      _settingsListener = null;
    }
  }
}

typedef VoidCallback = void Function();
