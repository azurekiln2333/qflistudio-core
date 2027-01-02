import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qfli_studio_core/remote_control/transport/relay_grant_client.dart';

void main() {
  group('HttpRelayGrantClient', () {
    test(
      'POST /api/relay/grants sends Bearer token, audience, and scope',
      () async {
        late http.Request captured;
        final client = HttpRelayGrantClient(
          baseUrl: 'https://qfli.example.test/',
          httpClient: MockClient((request) async {
            captured = request;
            return http.Response(
              jsonEncode(<String, dynamic>{
                'grant': 'qrg_abcdefghijklmnopqrstuvwxyz0123456789ABCDEF',
                'expires_at': '2026-12-31T10:01:00.000Z',
                'audience': 'cloudterminal-relay',
              }),
              200,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }),
        );

        final result = await client.mintGrant(bearerToken: 'jwt-token-123');

        expect(captured.method, 'POST');
        expect(
          captured.url.toString(),
          'https://qfli.example.test/api/relay/grants',
        );
        expect(captured.headers['Authorization'], 'Bearer jwt-token-123');
        expect(jsonDecode(captured.body), <String, dynamic>{
          'audience': 'cloudterminal-relay',
          'scope': 'relay.connect',
        });
        expect(result.grant, startsWith('qrg_'));
        expect(result.audience, 'cloudterminal-relay');
        expect(result.expiresAt, DateTime.utc(2026, 12, 31, 10, 1));
        expect(result.toString(), isNot(contains(result.grant)));
      },
    );

    test(
      'POST /api/relay/introspect sends Basic auth and parses active grant',
      () async {
        late http.Request captured;
        final client = HttpRelayGrantClient(
          baseUrl: 'https://qfli.example.test',
          httpClient: MockClient((request) async {
            captured = request;
            return http.Response(
              jsonEncode(<String, dynamic>{
                'active': true,
                'iss': 'https://qfli.example.test',
                'sub': 'gw-user-42',
                'aud': <String>['cloudterminal-relay'],
                'scope': 'relay.connect',
                'exp': 1798711260,
                'name': 'Alice',
              }),
              200,
            );
          }),
        );

        const creds = RelayBasicCredentials(
          clientId: 'relay-client',
          clientSecret: 'relay-secret',
        );
        expect(creds.toString(), isNot(contains('relay-secret')));

        final result = await client.introspectGrant(
          grant: 'qrg_test_grant',
          credentials: creds,
        );

        expect(captured.method, 'POST');
        expect(
          captured.url.toString(),
          'https://qfli.example.test/api/relay/introspect',
        );
        expect(
          captured.headers['Authorization'],
          'Basic ${base64Encode(utf8.encode('relay-client:relay-secret'))}',
        );
        expect(jsonDecode(captured.body), <String, dynamic>{
          'grant': 'qrg_test_grant',
        });
        expect(result.active, isTrue);
        expect(result.issuer, 'https://qfli.example.test');
        expect(result.subject, 'gw-user-42');
        expect(result.audience, <String>['cloudterminal-relay']);
        expect(result.scope, 'relay.connect');
        expect(result.name, 'Alice');
        expect(
          result.expiresAt,
          DateTime.fromMillisecondsSinceEpoch(1798711260 * 1000, isUtc: true),
        );
      },
    );

    test('POST /api/relay/introspect handles active=false cleanly', () async {
      final client = HttpRelayGrantClient(
        baseUrl: 'https://qfli.example.test',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode(<String, dynamic>{'active': false}),
            200,
          ),
        ),
      );

      final result = await client.introspectGrant(
        grant: 'qrg_used_or_expired',
        credentials: const RelayBasicCredentials(
          clientId: 'relay-client',
          clientSecret: 'relay-secret',
        ),
      );

      expect(result.active, isFalse);
      expect(result.subject, isNull);
    });

    test('maps 429 rate_limited with retryAfter', () async {
      final client = HttpRelayGrantClient(
        baseUrl: 'https://qfli.example.test',
        httpClient: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'error': 'relay 授权请求过于频繁，请稍后再试',
                'errorKey': 'relay.rate_limited',
                'retryAfter': 60,
              }),
            ),
            429,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          ),
        ),
      );

      await expectLater(
        () => client.mintGrant(bearerToken: 'jwt'),
        throwsA(
          isA<RelayGrantError>()
              .having((e) => e.code, 'code', RelayGrantErrorCode.rateLimited)
              .having((e) => e.statusCode, 'statusCode', 429)
              .having((e) => e.errorKey, 'errorKey', 'relay.rate_limited')
              .having((e) => e.retryAfterSeconds, 'retryAfterSeconds', 60),
        ),
      );
    });

    test('maps 401, 403, 400, 503, and socket failures', () async {
      Future<void> expectStatus(
        int status,
        RelayGrantErrorCode expectedCode,
      ) async {
        final client = HttpRelayGrantClient(
          baseUrl: 'https://qfli.example.test',
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode(<String, dynamic>{'error': 'msg-$status'}),
              status,
            ),
          ),
        );
        await expectLater(
          () => client.mintGrant(bearerToken: 'jwt'),
          throwsA(
            isA<RelayGrantError>()
                .having((e) => e.code, 'code', expectedCode)
                .having((e) => e.statusCode, 'statusCode', status),
          ),
        );
      }

      await expectStatus(400, RelayGrantErrorCode.invalidRequest);
      await expectStatus(401, RelayGrantErrorCode.unauthorized);
      await expectStatus(403, RelayGrantErrorCode.forbidden);
      await expectStatus(503, RelayGrantErrorCode.serviceUnavailable);

      final offlineClient = HttpRelayGrantClient(
        baseUrl: 'https://qfli.example.test',
        httpClient: MockClient((_) async {
          throw const SocketException('network down');
        }),
      );
      await expectLater(
        () => offlineClient.mintGrant(bearerToken: 'jwt'),
        throwsA(
          isA<RelayGrantError>().having(
            (e) => e.code,
            'code',
            RelayGrantErrorCode.networkError,
          ),
        ),
      );

      // Empty bearer token fails locally before hitting network.
      await expectLater(
        () => offlineClient.mintGrant(bearerToken: '   '),
        throwsA(
          isA<RelayGrantError>().having(
            (e) => e.code,
            'code',
            RelayGrantErrorCode.unauthorized,
          ),
        ),
      );
    });
  });
}
