// HTTP client for QFLI Server Relay grant & introspection endpoints.
//
// Contract aligned with `azurekiln-qfli-server/src/routes/relay.js` and
// `azurekiln-qfli-server/src/relay-grants.js`:
// - `POST /api/relay/grants`
//   Authorization: Bearer <QFLI JWT>
//   Body: {"audience": "cloudterminal-relay", "scope": "relay.connect"}
//   Response: {"grant": "qrg_...", "expires_at": "<ISO-8601>", "audience": "cloudterminal-relay"}
// - `POST /api/relay/introspect`
//   Authorization: Basic base64(clientId:clientSecret)
//   Body: {"grant": "qrg_..."}
//   Response: {"active": true, "iss": "...", "sub": "...", "aud": [...], "scope": "...", "exp": <sec>, "name": "..."}
//   or {"active": false}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../config/api_config.dart';

/// Standard audience and scope constants expected by `/api/relay/grants`.
abstract final class RelayGrantContract {
  static const String audience = 'cloudterminal-relay';
  static const String scope = 'relay.connect';
  static const String grantsPath = '/api/relay/grants';
  static const String introspectPath = '/api/relay/introspect';
}

/// Basic authentication credentials for `/api/relay/introspect`.
@immutable
class RelayBasicCredentials {
  const RelayBasicCredentials({
    required this.clientId,
    required this.clientSecret,
  });

  final String clientId;
  final String clientSecret;

  String toAuthorizationHeader() {
    final encoded = base64Encode(utf8.encode('$clientId:$clientSecret'));
    return 'Basic $encoded';
  }

  /// Never renders [clientSecret].
  @override
  String toString() => 'RelayBasicCredentials(clientId: $clientId)';
}

/// Short-lived, single-use Relay grant issued by `POST /api/relay/grants`.
@immutable
class RelayGrantToken {
  const RelayGrantToken({
    required this.grant,
    required this.expiresAt,
    required this.audience,
    this.scope = RelayGrantContract.scope,
  });

  factory RelayGrantToken.fromJson(Map<String, dynamic> json) {
    final grant = json['grant'];
    final expiresAtRaw = json['expires_at'];
    final audience = json['audience'];
    if (grant is! String ||
        grant.isEmpty ||
        expiresAtRaw is! String ||
        audience is! String ||
        audience.isEmpty) {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.invalidResponse,
        message: '中继授权响应缺少必要字段',
      );
    }
    final expiresAt = DateTime.tryParse(expiresAtRaw)?.toUtc();
    if (expiresAt == null) {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.invalidResponse,
        message: '中继授权过期时间格式无效',
      );
    }
    return RelayGrantToken(
      grant: grant,
      expiresAt: expiresAt,
      audience: audience,
      scope: json['scope'] as String? ?? RelayGrantContract.scope,
    );
  }

  final String grant;
  final DateTime expiresAt;
  final String audience;
  final String scope;

  bool isExpired([DateTime? now]) {
    final current = (now ?? DateTime.now()).toUtc();
    return !expiresAt.toUtc().isAfter(current);
  }

  /// Never renders [grant].
  @override
  String toString() =>
      'RelayGrantToken(audience: $audience, expiresAt: ${expiresAt.toIso8601String()})';
}

/// Result returned by `POST /api/relay/introspect`.
@immutable
class RelayIntrospectionResult {
  const RelayIntrospectionResult({
    required this.active,
    this.issuer,
    this.subject,
    this.audience = const <String>[],
    this.scope,
    this.expiresAt,
    this.name,
  });

  factory RelayIntrospectionResult.fromJson(Map<String, dynamic> json) {
    final active = json['active'];
    if (active is! bool) {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.invalidResponse,
        message: '中继校验响应缺少 active 字段',
      );
    }
    if (!active) {
      return const RelayIntrospectionResult(active: false);
    }
    final rawAud = json['aud'];
    final audience = <String>[];
    if (rawAud is List) {
      for (final item in rawAud) {
        if (item is String && item.isNotEmpty) audience.add(item);
      }
    } else if (rawAud is String && rawAud.isNotEmpty) {
      audience.add(rawAud);
    }
    final expRaw = json['exp'];
    final expiresAt = expRaw is num
        ? DateTime.fromMillisecondsSinceEpoch(
            expRaw.toInt() * 1000,
            isUtc: true,
          )
        : null;
    return RelayIntrospectionResult(
      active: true,
      issuer: json['iss'] as String?,
      subject: json['sub'] as String?,
      audience: audience,
      scope: json['scope'] as String?,
      expiresAt: expiresAt,
      name: json['name'] as String?,
    );
  }

  final bool active;
  final String? issuer;
  final String? subject;
  final List<String> audience;
  final String? scope;
  final DateTime? expiresAt;
  final String? name;
}

/// Structured error categories for Relay grant and introspection calls.
enum RelayGrantErrorCode {
  unauthorized,
  forbidden,
  rateLimited,
  invalidRequest,
  serviceUnavailable,
  networkError,
  invalidResponse,
}

/// Exception thrown when `/api/relay/grants` or `/api/relay/introspect` fails.
class RelayGrantError implements Exception {
  const RelayGrantError({
    required this.code,
    required this.message,
    this.statusCode,
    this.errorKey,
    this.retryAfterSeconds,
  });

  final RelayGrantErrorCode code;
  final String message;
  final int? statusCode;
  final String? errorKey;
  final int? retryAfterSeconds;

  @override
  String toString() => message;
}

/// Abstract client for `/api/relay/grants` and `/api/relay/introspect`.
abstract interface class RelayGrantClient {
  Future<RelayGrantToken> mintGrant({
    required String bearerToken,
    String audience = RelayGrantContract.audience,
    String scope = RelayGrantContract.scope,
  });

  Future<RelayIntrospectionResult> introspectGrant({
    required String grant,
    required RelayBasicCredentials credentials,
  });
}

/// Default HTTP implementation backed by `package:http`.
class HttpRelayGrantClient implements RelayGrantClient {
  HttpRelayGrantClient({
    String? baseUrl,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUrl = _normalizeBaseUrl(baseUrl ?? ApiConfig.origin),
       _httpClient = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  final String _baseUrl;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration timeout;

  @override
  Future<RelayGrantToken> mintGrant({
    required String bearerToken,
    String audience = RelayGrantContract.audience,
    String scope = RelayGrantContract.scope,
  }) async {
    final trimmed = bearerToken.trim();
    if (trimmed.isEmpty) {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.unauthorized,
        message: '未登录，请先登录后再获取中继授权',
        statusCode: 401,
      );
    }
    final payload = await _postJson(
      path: RelayGrantContract.grantsPath,
      headers: <String, String>{
        'Authorization': 'Bearer $trimmed',
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: <String, dynamic>{'audience': audience, 'scope': scope},
    );
    return RelayGrantToken.fromJson(payload);
  }

  @override
  Future<RelayIntrospectionResult> introspectGrant({
    required String grant,
    required RelayBasicCredentials credentials,
  }) async {
    final payload = await _postJson(
      path: RelayGrantContract.introspectPath,
      headers: <String, String>{
        'Authorization': credentials.toAuthorizationHeader(),
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: <String, dynamic>{'grant': grant},
    );
    return RelayIntrospectionResult.fromJson(payload);
  }

  Future<Map<String, dynamic>> _postJson({
    required String path,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
  }) async {
    final uri = Uri.parse('$_baseUrl$path');
    final http.Response response;
    try {
      response = await _httpClient
          .post(uri, headers: headers, body: jsonEncode(body))
          .timeout(timeout);
    } on TimeoutException {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.networkError,
        message: '连接授权服务超时，请稍后重试',
      );
    } on SocketException {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.networkError,
        message: '无法连接授权服务，请检查网络连接',
      );
    } on http.ClientException catch (error) {
      throw RelayGrantError(
        code: RelayGrantErrorCode.networkError,
        message: '授权请求发送失败：${error.message}',
      );
    }

    final decoded = _tryDecodeObject(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded == null) {
        throw RelayGrantError(
          code: RelayGrantErrorCode.invalidResponse,
          message: '授权服务返回的数据格式无效',
          statusCode: response.statusCode,
        );
      }
      return decoded;
    }

    throw _mapError(response.statusCode, decoded);
  }

  RelayGrantError _mapError(int statusCode, Map<String, dynamic>? body) {
    final errorKey = body?['errorKey'] as String?;
    final serverMessage = body?['error'] as String?;
    final retryAfterRaw = body?['retryAfter'];
    final retryAfter = retryAfterRaw is num ? retryAfterRaw.toInt() : null;

    switch (statusCode) {
      case 400:
        return RelayGrantError(
          code: RelayGrantErrorCode.invalidRequest,
          message: serverMessage ?? '中继授权参数无效',
          statusCode: statusCode,
          errorKey: errorKey,
        );
      case 401:
        return RelayGrantError(
          code: RelayGrantErrorCode.unauthorized,
          message: serverMessage ?? '身份验证已失效，请重新登录',
          statusCode: statusCode,
          errorKey: errorKey,
        );
      case 403:
        return RelayGrantError(
          code: RelayGrantErrorCode.forbidden,
          message: serverMessage ?? '当前账号尚未完成所需验证，暂时无法获取中继授权',
          statusCode: statusCode,
          errorKey: errorKey,
        );
      case 429:
        return RelayGrantError(
          code: RelayGrantErrorCode.rateLimited,
          message: serverMessage ?? '中继授权请求过于频繁，请稍后再试',
          statusCode: statusCode,
          errorKey: errorKey,
          retryAfterSeconds: retryAfter,
        );
      case 503:
        return RelayGrantError(
          code: RelayGrantErrorCode.serviceUnavailable,
          message: serverMessage ?? '中继授权服务暂不可用，请稍后再试',
          statusCode: statusCode,
          errorKey: errorKey,
        );
      default:
        return RelayGrantError(
          code: RelayGrantErrorCode.invalidResponse,
          message: serverMessage ?? '授权服务返回异常状态（HTTP $statusCode）',
          statusCode: statusCode,
          errorKey: errorKey,
        );
    }
  }

  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }
}

String _normalizeBaseUrl(String raw) {
  final trimmed = raw.trim();
  return trimmed.endsWith('/')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
}

Map<String, dynamic>? _tryDecodeObject(String raw) {
  if (raw.trim().isEmpty) return null;
  try {
    final value = jsonDecode(raw);
    return value is Map<String, dynamic> ? value : null;
  } on FormatException {
    return null;
  }
}
