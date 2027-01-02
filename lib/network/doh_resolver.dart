import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'doh_config.dart';
import 'doh_dns_codec.dart';

/// 可注入的 DoH 传输回调，便于单元测试隔离真实网络。
typedef DohQueryTransport =
    Future<DohDnsAnswer?> Function(
      DohEndpoint endpoint,
      String host,
      int recordType,
      Duration timeout,
    );

class _DohCacheEntry {
  const _DohCacheEntry({required this.addresses, required this.expiresAt});

  final List<InternetAddress> addresses;
  final DateTime expiresAt;
}

/// 全局 DoH 解析器：支持多节点自动回退、TTL 内存缓存、并发去重、
/// 本地/IP 地址跳过以及 bootstrap IP 防递归直连。
class DohResolver {
  DohResolver({
    DohConfig? config,
    DohQueryTransport? transport,
    DateTime Function()? clock,
    this.queryTimeout = const Duration(seconds: 4),
    this.maxCacheEntries = 256,
  }) : _config = config ?? DohConfig.defaults(),
       _transport = transport,
       _clock = clock ?? DateTime.now;

  final Duration queryTimeout;
  final int maxCacheEntries;
  final DohQueryTransport? _transport;
  final DateTime Function() _clock;

  DohConfig _config;
  final Map<String, _DohCacheEntry> _cache = <String, _DohCacheEntry>{};
  final Map<String, Future<List<InternetAddress>>> _inFlight =
      <String, Future<List<InternetAddress>>>{};
  HttpClient? _dohHttpClient;
  int _configGeneration = 0;

  DohConfig get config => _config;

  /// 更新配置并立即清空缓存，确保切换开关或节点后无需重启即刻生效。
  void updateConfig(DohConfig nextConfig) {
    if (_config == nextConfig) return;
    _config = nextConfig;
    _configGeneration++;
    clearCache();
  }

  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  void close() {
    clearCache();
    _dohHttpClient?.close(force: true);
    _dohHttpClient = null;
  }

  /// 判断主机是否应跳过 DoH 直接走系统连接（localhost、纯 IP、局域网/单标签主机）。
  static bool shouldBypassHost(String host) {
    var normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    if (normalized.startsWith('[') && normalized.endsWith(']')) {
      normalized = normalized.substring(1, normalized.length - 1);
    }
    normalized = normalized.replaceFirst(RegExp(r'\.+$'), '');
    if (normalized.isEmpty) return true;
    if (normalized == 'localhost' ||
        normalized.endsWith('.localhost') ||
        normalized.endsWith('.local') ||
        normalized.endsWith('.lan') ||
        normalized.endsWith('.internal')) {
      return true;
    }
    // 纯 IPv4 / IPv6 地址（包括 127.0.0.1、::1 及局域网 IP）直接跳过 DoH。
    if (InternetAddress.tryParse(normalized) != null) {
      return true;
    }
    // 无点号的单标签局域网主机名无法由公网 DoH 解析。
    if (!normalized.contains('.')) {
      return true;
    }
    return false;
  }

  /// 判断 IP 是否属于回环或局域网私有地址段。
  static bool isPrivateOrLoopbackIp(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal) return true;
    final raw = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
      final a = raw[0];
      final b = raw[1];
      if (a == 10) return true; // 10.0.0.0/8
      if (a == 127) return true; // 127.0.0.0/8
      if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
      if (a == 192 && b == 168) return true; // 192.168.0.0/16
      if (a == 169 && b == 254) return true; // 169.254.0.0/16
      if (a == 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 CGNAT
      return false;
    }
    if (address.type == InternetAddressType.IPv6 && raw.length == 16) {
      // fc00::/7 unique local addresses
      if ((raw[0] & 0xFE) == 0xFC) return true;
      // fe80::/10 link-local
      if (raw[0] == 0xFE && (raw[1] & 0xC0) == 0x80) return true;
    }
    return false;
  }

  /// 解析域名。返回空列表时调用方自动回退到系统 DNS。
  Future<List<InternetAddress>> resolve(String host) async {
    final currentConfig = _config;
    if (!currentConfig.enabled) return const <InternetAddress>[];
    if (shouldBypassHost(host)) return const <InternetAddress>[];

    final key = host.trim().toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    final now = _clock();
    final cached = _cache[key];
    if (cached != null) {
      if (now.isBefore(cached.expiresAt)) {
        return cached.addresses;
      }
      _cache.remove(key);
    }

    final existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    final generation = _configGeneration;
    final future = _resolveUncached(key, currentConfig, generation);
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    }
  }

  Future<List<InternetAddress>> _resolveUncached(
    String host,
    DohConfig snapshotConfig,
    int generation,
  ) async {
    final endpoints = snapshotConfig.orderedActiveEndpoints;
    if (endpoints.isEmpty) return const <InternetAddress>[];

    for (final endpoint in endpoints) {
      final answer = await _queryEndpoint(endpoint, host);
      if (answer != null && answer.addresses.isNotEmpty) {
        if (generation == _configGeneration) {
          _putCache(host, answer);
        }
        return answer.addresses;
      }
    }
    return const <InternetAddress>[];
  }

  Future<DohDnsAnswer?> _queryEndpoint(
    DohEndpoint endpoint,
    String host,
  ) async {
    // 优先查询 IPv4 (A)，无结果时再尝试 IPv6 (AAAA)。
    final aResult = await _executeQuery(endpoint, host, DnsRecordType.a);
    if (aResult != null && aResult.addresses.isNotEmpty) {
      return aResult;
    }
    final aaaaResult = await _executeQuery(endpoint, host, DnsRecordType.aaaa);
    if (aaaaResult != null && aaaaResult.addresses.isNotEmpty) {
      return aaaaResult;
    }
    return null;
  }

  Future<DohDnsAnswer?> _executeQuery(
    DohEndpoint endpoint,
    String host,
    int recordType,
  ) async {
    try {
      if (_transport != null) {
        return await _transport(endpoint, host, recordType, queryTimeout);
      }
      return await _defaultHttpTransport(endpoint, host, recordType);
    } catch (_) {
      return null;
    }
  }

  void _putCache(String host, DohDnsAnswer answer) {
    if (_cache.length >= maxCacheEntries) {
      final now = _clock();
      _cache.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
      if (_cache.length >= maxCacheEntries && _cache.isNotEmpty) {
        _cache.remove(_cache.keys.first);
      }
    }
    _cache[host] = _DohCacheEntry(
      addresses: answer.addresses,
      expiresAt: _clock().add(answer.ttl),
    );
  }

  /// 创建不经过全局 HttpOverrides 的直连 HttpClient，防止 DoH 递归解析，
  /// 并支持对预置/自定义节点使用 bootstrap IP 直连（同时保留 TLS SNI）。
  HttpClient _ensureDirectHttpClient() {
    final existing = _dohHttpClient;
    if (existing != null) return existing;

    final client = HttpOverrides.runWithHttpOverrides(
      () => HttpClient()
        ..connectionTimeout = queryTimeout
        ..idleTimeout = const Duration(seconds: 15),
      _DirectHttpOverrides(),
    );
    client.connectionFactory =
        (Uri uri, String? proxyHost, int? proxyPort) async {
          if (proxyHost != null) {
            return Socket.startConnect(
              proxyHost,
              proxyPort ?? (uri.scheme == 'https' ? 443 : 80),
            );
          }
          final port = uri.hasPort
              ? uri.port
              : (uri.scheme == 'https' ? 443 : 80);
          final bootstrapIps = _bootstrapIpsForHost(uri.host);
          if (bootstrapIps.isEmpty) {
            if (uri.scheme == 'https') {
              return SecureSocket.startConnect(uri.host, port);
            }
            return Socket.startConnect(uri.host, port);
          }
          return connectWithResolvedIps(
            uri: uri,
            port: port,
            addresses: bootstrapIps,
            connectTimeout: queryTimeout,
          );
        };
    _dohHttpClient = client;
    return client;
  }

  List<InternetAddress> _bootstrapIpsForHost(String host) {
    final normalized = host.trim().toLowerCase();
    final ips = <InternetAddress>[];
    final seen = <String>{};
    for (final endpoint in _config.endpoints) {
      final uri = endpoint.parsedUri;
      if (uri == null || uri.host.toLowerCase() != normalized) continue;
      for (final rawIp in endpoint.bootstrapIps) {
        final parsed = InternetAddress.tryParse(rawIp);
        if (parsed != null && seen.add(parsed.address)) {
          ips.add(parsed);
        }
      }
    }
    return ips;
  }

  Future<DohDnsAnswer?> _defaultHttpTransport(
    DohEndpoint endpoint,
    String host,
    int recordType,
  ) async {
    final endpointUri = endpoint.parsedUri;
    if (endpointUri == null || endpointUri.scheme.toLowerCase() != 'https') {
      return null;
    }

    // 1. 优先使用 RFC 8484 POST application/dns-message
    final wireResult = await _queryWire(endpointUri, host, recordType);
    if (wireResult != null) {
      return wireResult;
    }

    // 2. 兼容仅支持 JSON API (application/dns-json) 的 DoH 节点
    return _queryJson(endpointUri, host, recordType);
  }

  Future<DohDnsAnswer?> _queryWire(
    Uri endpointUri,
    String host,
    int recordType,
  ) async {
    final client = _ensureDirectHttpClient();
    final payload = DohDnsCodec.buildWireQuery(host, recordType: recordType);
    try {
      final request = await client.postUrl(endpointUri).timeout(queryTimeout);
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/dns-message')
        ..set(HttpHeaders.acceptHeader, 'application/dns-message')
        ..contentLength = payload.length;
      request.add(payload);
      final response = await request.close().timeout(queryTimeout);
      final bytes = await _readResponseBytes(response, queryTimeout);
      if (response.statusCode != HttpStatus.ok) {
        return null;
      }
      final contentType = (response.headers.contentType?.mimeType ?? '')
          .toLowerCase();
      if (contentType.contains('json')) {
        return DohDnsCodec.parseJsonResponse(
          utf8.decode(bytes),
          expectedType: recordType,
        );
      }
      return DohDnsCodec.parseWireResponse(bytes, expectedType: recordType);
    } catch (_) {
      return null;
    }
  }

  Future<DohDnsAnswer?> _queryJson(
    Uri endpointUri,
    String host,
    int recordType,
  ) async {
    final client = _ensureDirectHttpClient();
    final typeName = recordType == DnsRecordType.aaaa ? 'AAAA' : 'A';
    final queryUri = endpointUri.replace(
      queryParameters: <String, String>{
        ...endpointUri.queryParameters,
        'name': host,
        'type': typeName,
      },
    );
    try {
      final request = await client.getUrl(queryUri).timeout(queryTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
      final response = await request.close().timeout(queryTimeout);
      final bytes = await _readResponseBytes(response, queryTimeout);
      if (response.statusCode != HttpStatus.ok) {
        return null;
      }
      return DohDnsCodec.parseJsonResponse(
        utf8.decode(bytes),
        expectedType: recordType,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List> _readResponseBytes(
    HttpClientResponse response,
    Duration timeout,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
      if (builder.length > 64 * 1024) {
        throw const FormatException('DoH 响应过大');
      }
    }
    return builder.takeBytes();
  }
}

/// 使用已解析的 IP 列表建立 TCP/TLS 连接，并在全部 IP 失败时回退到系统 DNS。
///
/// 对 HTTPS 请求，先连到目标 IP，再使用原始域名 `uri.host` 作为 TLS SNI 与证书校验主机名
/// 调用 `SecureSocket.secure`，确保证书校验与 `Host` 请求头正常通过。
ConnectionTask<Socket> connectWithResolvedIps({
  required Uri uri,
  required int port,
  required List<InternetAddress> addresses,
  SecurityContext? securityContext,
  Duration connectTimeout = const Duration(seconds: 10),
  bool fallbackToSystemDns = true,
}) {
  var cancelled = false;
  Socket? activeRawSocket;

  Future<Socket> connect() async {
    final isSecure = uri.scheme.toLowerCase() == 'https';
    Object? lastError;

    for (final address in addresses) {
      if (cancelled) {
        throw const SocketException('Connection cancelled');
      }
      Socket? raw;
      try {
        raw = await Socket.connect(address, port, timeout: connectTimeout);
        activeRawSocket = raw;
        if (cancelled) {
          raw.destroy();
          throw const SocketException('Connection cancelled');
        }
        if (!isSecure) {
          activeRawSocket = null;
          return raw;
        }
        final secure = await SecureSocket.secure(
          raw,
          host: uri.host,
          context: securityContext,
        );
        activeRawSocket = null;
        if (cancelled) {
          secure.destroy();
          throw const SocketException('Connection cancelled');
        }
        return secure;
      } catch (error) {
        raw?.destroy();
        activeRawSocket = null;
        lastError = error;
        if (cancelled) rethrow;
      }
    }

    if (fallbackToSystemDns && !cancelled) {
      if (isSecure) {
        return SecureSocket.connect(
          uri.host,
          port,
          context: securityContext,
          timeout: connectTimeout,
        );
      }
      return Socket.connect(uri.host, port, timeout: connectTimeout);
    }

    if (lastError != null) {
      Error.throwWithStackTrace(lastError, StackTrace.current);
    }
    throw SocketException('Unable to connect to ${uri.host}:$port');
  }

  return ConnectionTask.fromSocket(connect(), () {
    cancelled = true;
    activeRawSocket?.destroy();
    activeRawSocket = null;
  });
}

class _DirectHttpOverrides extends HttpOverrides {
  _DirectHttpOverrides();
}
