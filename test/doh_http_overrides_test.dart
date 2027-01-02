import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:qfli_studio_core/network/doh_config.dart';
import 'package:qfli_studio_core/network/doh_dns_codec.dart';
import 'package:qfli_studio_core/network/doh_http_overrides.dart';
import 'package:qfli_studio_core/network/doh_resolver.dart';

void main() {
  group('DohHttpOverrides integration', () {
    late HttpServer server;
    late List<String?> seenHosts;

    setUp(() async {
      seenHosts = <String?>[];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest request) async {
        seenHosts.add(request.headers.value(HttpHeaders.hostHeader));
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(<String, Object?>{
              'path': request.uri.path,
              'host': request.headers.value(HttpHeaders.hostHeader),
            }),
          );
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test(
      'routes dart:io HttpClient and package:http requests via DoH and preserves Host header',
      () async {
        final queriedHosts = <String>[];
        final queriedEndpoints = <String>[];

        final resolver = DohResolver(
          config: DohConfig.defaults(),
          transport: (endpoint, host, recordType, timeout) async {
            if (recordType != DnsRecordType.a) return null;
            queriedHosts.add(host);
            queriedEndpoints.add(endpoint.id);
            if (host == 'api.github.test') {
              return DohDnsAnswer(
                addresses: <InternetAddress>[InternetAddress.loopbackIPv4],
                ttl: const Duration(seconds: 120),
              );
            }
            return null;
          },
        );

        final overrides = DohHttpOverrides(resolver: resolver);

        await HttpOverrides.runZoned(() async {
          // 1. dart:io HttpClient (e.g. AiService / NetworkImage)
          final ioClient = HttpClient();
          try {
            final request = await ioClient.getUrl(
              Uri.parse('http://api.github.test:${server.port}/user'),
            );
            final response = await request.close();
            final body = await utf8.decoder.bind(response).join();
            final decoded = jsonDecode(body) as Map<String, Object?>;
            expect(response.statusCode, HttpStatus.ok);
            expect(decoded['path'], '/user');
            expect(decoded['host'], 'api.github.test:${server.port}');
          } finally {
            ioClient.close(force: true);
          }

          // 2. package:http Client (used by GitHubApi, ApiClient, AvatarCache, etc.)
          final httpClient = http.Client();
          try {
            final response = await httpClient.get(
              Uri.parse('http://api.github.test:${server.port}/user/repos'),
            );
            expect(response.statusCode, HttpStatus.ok);
            final decoded = jsonDecode(response.body) as Map<String, Object?>;
            expect(decoded['path'], '/user/repos');
            expect(decoded['host'], 'api.github.test:${server.port}');
          } finally {
            httpClient.close();
          }

          // Cached after first lookup, so transport was called once so far.
          expect(queriedHosts, <String>['api.github.test']);
          expect(queriedEndpoints, <String>[DohConfig.alidnsId]);

          // 3. Switching active DoH node clears cache and takes effect immediately.
          resolver.updateConfig(
            DohConfig.defaults().copyWith(selectedId: DohConfig.cloudflareId),
          );
          final httpClient2 = http.Client();
          try {
            final response = await httpClient2.get(
              Uri.parse(
                'http://api.github.test:${server.port}/login/device/code',
              ),
            );
            expect(response.statusCode, HttpStatus.ok);
          } finally {
            httpClient2.close();
          }
          expect(queriedEndpoints, <String>[
            DohConfig.alidnsId,
            DohConfig.cloudflareId,
          ]);

          // 4. Loopback IP bypasses DoH completely.
          final directClient = http.Client();
          try {
            final response = await directClient.get(
              Uri.parse('http://127.0.0.1:${server.port}/health'),
            );
            expect(response.statusCode, HttpStatus.ok);
          } finally {
            directClient.close();
          }
          expect(queriedHosts.length, 2);
        }, createHttpClient: overrides.createHttpClient);

        expect(seenHosts.length, 4);
        resolver.close();
      },
    );
  });
}
