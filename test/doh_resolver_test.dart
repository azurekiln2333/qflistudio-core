import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/network/doh_config.dart';
import 'package:qfli_studio_core/network/doh_dns_codec.dart';
import 'package:qfli_studio_core/network/doh_resolver.dart';

/// Helper to build a synthetic RFC 1035 / RFC 8484 DNS wire response packet.
Uint8List _buildWireResponse({
  required String host,
  required int recordType,
  required List<InternetAddress> addresses,
  int ttlSeconds = 120,
  int rcode = 0,
}) {
  final query = DohDnsCodec.buildWireQuery(
    host,
    recordType: recordType,
    transactionId: 0x1234,
  );
  final builder = BytesBuilder(copy: false);

  // Copy header and set QR=1, RD=1, RA=1, RCODE, ANCOUNT.
  final header = ByteData(12)
    ..setUint16(0, 0x1234, Endian.big)
    ..setUint16(2, 0x8180 | (rcode & 0x0F), Endian.big)
    ..setUint16(4, 1, Endian.big) // QDCOUNT
    ..setUint16(6, addresses.length, Endian.big) // ANCOUNT
    ..setUint16(8, 0, Endian.big)
    ..setUint16(10, 0, Endian.big);
  builder.add(header.buffer.asUint8List());

  // Question section verbatim from query[12..].
  builder.add(query.sublist(12));

  // Answer records using compression pointer 0xC00C pointing to QNAME at offset 12.
  for (final address in addresses) {
    final raw = address.rawAddress;
    final rr = ByteData(12)
      ..setUint16(0, 0xC00C, Endian.big) // NAME pointer -> offset 12
      ..setUint16(2, recordType, Endian.big) // TYPE
      ..setUint16(4, 1, Endian.big) // CLASS IN
      ..setUint32(6, ttlSeconds, Endian.big) // TTL
      ..setUint16(10, raw.length, Endian.big); // RDLENGTH
    builder.add(rr.buffer.asUint8List());
    builder.add(raw);
  }
  return builder.takeBytes();
}

void main() {
  group('DohDnsCodec', () {
    test('encodes and decodes RFC 8484 wire format A and AAAA records', () {
      final query = DohDnsCodec.buildWireQuery(
        'api.github.com',
        recordType: DnsRecordType.a,
        transactionId: 0x4242,
      );
      expect(query.length, greaterThan(12));
      final header = ByteData.sublistView(query, 0, 12);
      expect(header.getUint16(0, Endian.big), 0x4242);
      expect(header.getUint16(4, Endian.big), 1); // QDCOUNT

      final wireA = _buildWireResponse(
        host: 'api.github.com',
        recordType: DnsRecordType.a,
        addresses: <InternetAddress>[
          InternetAddress('140.82.114.6'),
          InternetAddress('140.82.114.5'),
        ],
        ttlSeconds: 60,
      );
      final parsedA = DohDnsCodec.parseWireResponse(
        wireA,
        expectedType: DnsRecordType.a,
      );
      expect(parsedA.addresses.map((a) => a.address).toList(), <String>[
        '140.82.114.6',
        '140.82.114.5',
      ]);
      expect(parsedA.ttl, const Duration(seconds: 60));

      // AAAA wire response
      final wireAaaa = _buildWireResponse(
        host: 'example.com',
        recordType: DnsRecordType.aaaa,
        addresses: <InternetAddress>[
          InternetAddress('2606:2800:220:1:248:1893:25c8:1946'),
        ],
        ttlSeconds: 5, // Clamped to minTtl (30s)
      );
      final parsedAaaa = DohDnsCodec.parseWireResponse(
        wireAaaa,
        expectedType: DnsRecordType.aaaa,
      );
      expect(
        parsedAaaa.addresses.single.address,
        '2606:2800:220:1:248:1893:25c8:1946',
      );
      expect(parsedAaaa.ttl, DohDnsCodec.minTtl);

      // Non-zero RCODE (NXDOMAIN = 3) returns empty list.
      final nxdomain = _buildWireResponse(
        host: 'missing.invalid',
        recordType: DnsRecordType.a,
        addresses: const <InternetAddress>[],
        rcode: 3,
      );
      final parsedNx = DohDnsCodec.parseWireResponse(
        nxdomain,
        expectedType: DnsRecordType.a,
      );
      expect(parsedNx.addresses, isEmpty);
    });

    test('parses DoH JSON responses and clamps TTL', () {
      const jsonBody = '''
      {
        "Status": 0,
        "Answer": [
          {"name": "api.github.com.", "type": 5, "TTL": 300, "data": "github.map.fastly.net."},
          {"name": "api.github.com.", "type": 1, "TTL": 9000, "data": "140.82.114.6"},
          {"name": "api.github.com.", "type": 1, "TTL": 90, "data": "140.82.114.5"}
        ]
      }
      ''';
      final parsed = DohDnsCodec.parseJsonResponse(
        jsonBody,
        expectedType: DnsRecordType.a,
      );
      expect(parsed.addresses.map((a) => a.address).toList(), <String>[
        '140.82.114.6',
        '140.82.114.5',
      ]);
      expect(parsed.ttl, const Duration(seconds: 90));

      const failedJson = '{"Status": 3, "Answer": []}';
      expect(
        DohDnsCodec.parseJsonResponse(
          failedJson,
          expectedType: DnsRecordType.a,
        ).addresses,
        isEmpty,
      );
    });
  });

  group('DohResolver', () {
    test('bypasses localhost, IP literals, and LAN single-label hosts', () {
      expect(DohResolver.shouldBypassHost('localhost'), isTrue);
      expect(DohResolver.shouldBypassHost('sub.localhost'), isTrue);
      expect(DohResolver.shouldBypassHost('device.local'), isTrue);
      expect(DohResolver.shouldBypassHost('127.0.0.1'), isTrue);
      expect(DohResolver.shouldBypassHost('::1'), isTrue);
      expect(DohResolver.shouldBypassHost('[::1]'), isTrue);
      expect(DohResolver.shouldBypassHost('192.168.1.10'), isTrue);
      expect(DohResolver.shouldBypassHost('10.0.0.2'), isTrue);
      expect(DohResolver.shouldBypassHost('my-nas'), isTrue);
      expect(DohResolver.shouldBypassHost(''), isTrue);

      expect(DohResolver.shouldBypassHost('api.github.com'), isFalse);
      expect(DohResolver.shouldBypassHost('github.com'), isFalse);

      expect(
        DohResolver.isPrivateOrLoopbackIp(InternetAddress('127.0.0.1')),
        isTrue,
      );
      expect(
        DohResolver.isPrivateOrLoopbackIp(InternetAddress('192.168.0.1')),
        isTrue,
      );
      expect(
        DohResolver.isPrivateOrLoopbackIp(InternetAddress('10.1.2.3')),
        isTrue,
      );
      expect(
        DohResolver.isPrivateOrLoopbackIp(InternetAddress('172.16.0.1')),
        isTrue,
      );
      expect(DohResolver.isPrivateOrLoopbackIp(InternetAddress('::1')), isTrue);
      expect(
        DohResolver.isPrivateOrLoopbackIp(InternetAddress('140.82.114.6')),
        isFalse,
      );
    });

    test(
      'caches results with TTL, expires properly, and invalidates on config update',
      () async {
        var currentTime = DateTime(2027, 1, 1, 12, 0, 0);
        var callCount = 0;

        final resolver = DohResolver(
          clock: () => currentTime,
          transport: (endpoint, host, recordType, timeout) async {
            callCount++;
            if (recordType != DnsRecordType.a) return null;
            return DohDnsAnswer(
              addresses: <InternetAddress>[InternetAddress('140.82.114.6')],
              ttl: const Duration(seconds: 60),
            );
          },
        );

        final first = await resolver.resolve('api.github.com');
        expect(first.single.address, '140.82.114.6');
        expect(callCount, 1);

        // Within TTL: cache hit.
        currentTime = currentTime.add(const Duration(seconds: 30));
        final second = await resolver.resolve('api.github.com');
        expect(second.single.address, '140.82.114.6');
        expect(callCount, 1);

        // Past TTL: re-queries.
        currentTime = currentTime.add(const Duration(seconds: 31));
        final third = await resolver.resolve('api.github.com');
        expect(third.single.address, '140.82.114.6');
        expect(callCount, 2);

        // Updating config immediately invalidates cache.
        resolver.updateConfig(
          DohConfig.defaults().copyWith(selectedId: DohConfig.dnspodId),
        );
        final fourth = await resolver.resolve('api.github.com');
        expect(fourth.single.address, '140.82.114.6');
        expect(callCount, 3);

        resolver.close();
      },
    );

    test(
      'falls back to secondary preset node on primary failure and returns empty if all fail',
      () async {
        final triedEndpoints = <String>[];
        final resolver = DohResolver(
          config: DohConfig.defaults(),
          transport: (endpoint, host, recordType, timeout) async {
            if (recordType == DnsRecordType.a) {
              triedEndpoints.add(endpoint.id);
            }
            if (endpoint.id == DohConfig.alidnsId) {
              throw const SocketException('Primary DoH unreachable');
            }
            if (endpoint.id == DohConfig.dnspodId &&
                recordType == DnsRecordType.a) {
              return DohDnsAnswer(
                addresses: <InternetAddress>[InternetAddress('140.82.114.4')],
                ttl: const Duration(seconds: 120),
              );
            }
            return null;
          },
        );

        final result = await resolver.resolve('github.com');
        expect(result.single.address, '140.82.114.4');
        expect(triedEndpoints, <String>[
          DohConfig.alidnsId,
          DohConfig.dnspodId,
        ]);

        // When all endpoints fail, returns empty so caller falls back to system DNS.
        final allFailResolver = DohResolver(
          config: DohConfig.defaults(),
          transport: (endpoint, host, recordType, timeout) async {
            throw const SocketException('Offline');
          },
        );
        expect(await allFailResolver.resolve('github.com'), isEmpty);

        // When disabled, skips transport entirely.
        var disabledCalls = 0;
        final disabledResolver = DohResolver(
          config: DohConfig.defaults().copyWith(enabled: false),
          transport: (endpoint, host, recordType, timeout) async {
            disabledCalls++;
            return null;
          },
        );
        expect(await disabledResolver.resolve('github.com'), isEmpty);
        expect(disabledCalls, 0);

        resolver.close();
        allFailResolver.close();
        disabledResolver.close();
      },
    );
  });
}
