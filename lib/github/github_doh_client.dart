import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Creates an IO [http.Client] with DNS-over-HTTPS fallback for GitHub hosts.
http.Client createGitHubResilientHttpClient({
  Duration timeout = const Duration(seconds: 12),
}) => GitHubDohHttpClient(timeout: timeout);

/// Resolves A records for GitHub hosts via DoH (`application/dns-json`) when
/// system DNS fails or stalls during mobile/desktop network transitions.
class GitHubDohResolver {
  GitHubDohResolver({
    http.Client? client,
    this.timeout = const Duration(seconds: 5),
    this.cacheTtl = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _client = client,
       _clock = clock ?? DateTime.now;

  static const List<({String host, String path})> defaultEndpoints =
      <({String host, String path})>[
        (host: 'cloudflare-dns.com', path: '/dns-query'),
        (host: 'dns.google', path: '/resolve'),
        (host: 'dns.alidns.com', path: '/resolve'),
      ];

  final http.Client? _client;
  final Duration timeout;
  final Duration cacheTtl;
  final DateTime Function() _clock;

  final Map<String, ({List<InternetAddress> addresses, DateTime expiresAt})>
  _cache = <String, ({List<InternetAddress> addresses, DateTime expiresAt})>{};

  Future<List<InternetAddress>> resolve(String host) async {
    final normalized = host.trim().toLowerCase();
    final now = _clock();
    final cached = _cache[normalized];
    if (cached != null && now.isBefore(cached.expiresAt)) {
      return cached.addresses;
    }
    final client = _client ?? http.Client();
    final ownsClient = _client == null;
    try {
      for (final endpoint in defaultEndpoints) {
        try {
          final uri = Uri.https(endpoint.host, endpoint.path, <String, String>{
            'name': normalized,
            'type': 'A',
          });
          final response = await client
              .get(
                uri,
                headers: const <String, String>{
                  'accept': 'application/dns-json',
                  'user-agent': 'QFLIStudio',
                },
              )
              .timeout(timeout);
          if (response.statusCode != 200) continue;
          final addresses = parseDnsJsonAddresses(response.body);
          if (addresses.isNotEmpty) {
            _cache[normalized] = (
              addresses: addresses,
              expiresAt: now.add(cacheTtl),
            );
            return addresses;
          }
        } on Object {
          // Try next DoH endpoint.
        }
      }
      return const <InternetAddress>[];
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Extracts valid IPv4/IPv6 [InternetAddress] records from a DoH JSON body.
  @visibleForTesting
  static List<InternetAddress> parseDnsJsonAddresses(String body) {
    if (body.length > 256 * 1024) return const <InternetAddress>[];
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return const <InternetAddress>[];
    }
    if (decoded is! Map<String, dynamic>) return const <InternetAddress>[];
    final answers = decoded['Answer'];
    if (answers is! List) return const <InternetAddress>[];
    final results = <InternetAddress>[];
    final seen = <String>{};
    for (final item in answers) {
      if (item is! Map) continue;
      final type = item['type'];
      final data = item['data'];
      // Record type 1 = A, 28 = AAAA.
      if ((type != 1 && type != 28) || data is! String) continue;
      final parsed = InternetAddress.tryParse(data.trim());
      if (parsed != null && seen.add(parsed.address)) {
        results.add(parsed);
      }
    }
    return results;
  }
}

/// Resilient [http.BaseClient] that retries failed GitHub connections using
/// DoH-resolved IP addresses while preserving full TLS SNI & cert validation.
class GitHubDohHttpClient extends http.BaseClient {
  GitHubDohHttpClient({
    GitHubDohResolver? resolver,
    Duration timeout = const Duration(seconds: 12),
  }) : _resolver = resolver ?? GitHubDohResolver(),
       _timeout = timeout,
       _primary = IOClient(_createPrimaryClient(timeout));

  static const Set<String> _githubHosts = <String>{
    'github.com',
    'api.github.com',
  };

  final GitHubDohResolver _resolver;
  final Duration _timeout;
  final IOClient _primary;
  bool _closed = false;

  static HttpClient _createPrimaryClient(Duration timeout) =>
      HttpClient()..connectionTimeout = timeout;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) {
      throw http.ClientException('GitHub HTTP client is closed', request.url);
    }
    final host = request.url.host.toLowerCase();
    // Snapshot bytes if we might need to retry via DoH on a SocketException.
    final canRetryWithDoh =
        request.url.scheme == 'https' &&
        _githubHosts.contains(host) &&
        request is http.Request;
    final Uint8List? bufferedBody = canRetryWithDoh
        ? Uint8List.fromList(request.bodyBytes)
        : null;
    try {
      return await _primary.send(request);
    } on SocketException {
      if (!canRetryWithDoh) rethrow;
      return _sendViaDoh(request, bufferedBody!);
    } on http.ClientException {
      if (!canRetryWithDoh) rethrow;
      return _sendViaDoh(request, bufferedBody!);
    }
  }

  Future<http.StreamedResponse> _sendViaDoh(
    http.Request original,
    Uint8List bodyBytes,
  ) async {
    final host = original.url.host.toLowerCase();
    final addresses = await _resolver.resolve(host);
    if (addresses.isEmpty) {
      throw SocketException('DoH resolution failed for $host');
    }
    final dohHttpClient = HttpClient()
      ..connectionTimeout = _timeout
      ..connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
        final targetHost = uri.host.toLowerCase();
        final port = uri.hasPort
            ? uri.port
            : (uri.scheme == 'https' ? 443 : 80);
        if (targetHost != host || uri.scheme != 'https') {
          return Socket.startConnect(uri.host, port);
        }
        // HttpClient upgrades the returned TCP socket to TLS using `uri.host`
        // for SNI and certificate verification.
        return Socket.startConnect(addresses.first, port);
      };

    final retryClient = IOClient(dohHttpClient);
    final retryRequest = http.Request(original.method, original.url)
      ..followRedirects = original.followRedirects
      ..maxRedirects = original.maxRedirects
      ..persistentConnection = original.persistentConnection
      ..headers.addAll(original.headers)
      ..bodyBytes = bodyBytes;
    try {
      final streamed = await retryClient.send(retryRequest);
      final bytes = await streamed.stream.toBytes();
      return http.StreamedResponse(
        Stream<List<int>>.value(bytes),
        streamed.statusCode,
        contentLength: bytes.length,
        request: original,
        headers: streamed.headers,
        isRedirect: streamed.isRedirect,
        persistentConnection: streamed.persistentConnection,
        reasonPhrase: streamed.reasonPhrase,
      );
    } finally {
      retryClient.close();
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _primary.close();
    super.close();
  }
}
