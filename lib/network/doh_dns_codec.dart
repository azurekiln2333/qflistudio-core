import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// DoH 解析结果：包含 IP 列表与缓存 TTL。
class DohDnsAnswer {
  const DohDnsAnswer({required this.addresses, required this.ttl});

  final List<InternetAddress> addresses;
  final Duration ttl;
}

/// DNS 记录类型常量（RFC 1035 / RFC 3596）。
class DnsRecordType {
  DnsRecordType._();

  static const int a = 1;
  static const int aaaa = 28;
}

/// RFC 8484 DNS wire format (`application/dns-message`) 与
/// DoH JSON (`application/dns-json`) 编解码器。
class DohDnsCodec {
  DohDnsCodec._();

  static const Duration minTtl = Duration(seconds: 30);
  static const Duration maxTtl = Duration(seconds: 3600);
  static const Duration defaultTtl = Duration(seconds: 300);

  /// 构造标准 DNS 查询报文（RD=1，单问题）。
  static Uint8List buildWireQuery(
    String host, {
    required int recordType,
    int transactionId = 0,
  }) {
    final normalized = host.trim().toLowerCase().replaceFirst(
      RegExp(r'\.+$'),
      '',
    );
    if (normalized.isEmpty) {
      throw ArgumentError.value(host, 'host', '域名不能为空');
    }
    final labels = normalized.split('.');
    final builder = BytesBuilder(copy: false);

    // 12-byte DNS Header
    final header = ByteData(12)
      ..setUint16(0, transactionId & 0xFFFF, Endian.big)
      ..setUint16(2, 0x0100, Endian.big) // Standard query, RD=1
      ..setUint16(4, 1, Endian.big) // QDCOUNT=1
      ..setUint16(6, 0, Endian.big) // ANCOUNT=0
      ..setUint16(8, 0, Endian.big) // NSCOUNT=0
      ..setUint16(10, 0, Endian.big); // ARCOUNT=0
    builder.add(header.buffer.asUint8List());

    // QNAME
    for (final label in labels) {
      final bytes = utf8.encode(label);
      if (bytes.isEmpty || bytes.length > 63) {
        throw ArgumentError.value(host, 'host', '无效的域名标签：$label');
      }
      builder.addByte(bytes.length);
      builder.add(bytes);
    }
    builder.addByte(0); // root terminator

    // QTYPE + QCLASS (IN = 1)
    final tail = ByteData(4)
      ..setUint16(0, recordType, Endian.big)
      ..setUint16(2, 1, Endian.big);
    builder.add(tail.buffer.asUint8List());

    return builder.takeBytes();
  }

  /// 解析 RFC 8484 DNS wire 响应报文，提取指定记录类型（A / AAAA）的 IP 与 TTL。
  static DohDnsAnswer parseWireResponse(
    Uint8List bytes, {
    required int expectedType,
  }) {
    if (bytes.length < 12) {
      throw const FormatException('DNS 响应报文长度不足');
    }
    final data = ByteData.sublistView(bytes);
    final flags = data.getUint16(2, Endian.big);
    final rcode = flags & 0x0F;
    if (rcode != 0) {
      return const DohDnsAnswer(
        addresses: <InternetAddress>[],
        ttl: defaultTtl,
      );
    }
    final qdCount = data.getUint16(4, Endian.big);
    final anCount = data.getUint16(6, Endian.big);

    var offset = 12;
    // Skip Question section
    for (var i = 0; i < qdCount; i++) {
      offset = _skipName(bytes, offset);
      if (offset + 4 > bytes.length) {
        throw const FormatException('DNS 问题段截断');
      }
      offset += 4; // QTYPE + QCLASS
    }

    final addresses = <InternetAddress>[];
    final seen = <String>{};
    int? minTtlSeconds;

    for (var i = 0; i < anCount; i++) {
      offset = _skipName(bytes, offset);
      if (offset + 10 > bytes.length) {
        throw const FormatException('DNS 应答段截断');
      }
      final type = data.getUint16(offset, Endian.big);
      final rrClass = data.getUint16(offset + 2, Endian.big);
      final ttl = data.getUint32(offset + 4, Endian.big);
      final rdLength = data.getUint16(offset + 8, Endian.big);
      offset += 10;

      if (offset + rdLength > bytes.length) {
        throw const FormatException('DNS RDATA 长度越界');
      }

      if (rrClass == 1 && type == expectedType) {
        InternetAddress? address;
        if (type == DnsRecordType.a && rdLength == 4) {
          address = InternetAddress.fromRawAddress(
            Uint8List.sublistView(bytes, offset, offset + 4),
            type: InternetAddressType.IPv4,
          );
        } else if (type == DnsRecordType.aaaa && rdLength == 16) {
          address = InternetAddress.fromRawAddress(
            Uint8List.sublistView(bytes, offset, offset + 16),
            type: InternetAddressType.IPv6,
          );
        }
        if (address != null && seen.add(address.address)) {
          addresses.add(address);
          if (minTtlSeconds == null || ttl < minTtlSeconds) {
            minTtlSeconds = ttl;
          }
        }
      }

      offset += rdLength;
    }

    return DohDnsAnswer(
      addresses: List<InternetAddress>.unmodifiable(addresses),
      ttl: _clampTtl(minTtlSeconds),
    );
  }

  /// 解析 DoH JSON API (`application/dns-json`) 响应。
  static DohDnsAnswer parseJsonResponse(
    String body, {
    required int expectedType,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      throw const FormatException('DoH JSON 响应格式无效');
    }
    final status = decoded['Status'];
    if (status is num && status.toInt() != 0) {
      return const DohDnsAnswer(
        addresses: <InternetAddress>[],
        ttl: defaultTtl,
      );
    }
    final answers = decoded['Answer'];
    if (answers is! List) {
      return const DohDnsAnswer(
        addresses: <InternetAddress>[],
        ttl: defaultTtl,
      );
    }

    final addresses = <InternetAddress>[];
    final seen = <String>{};
    int? minTtlSeconds;

    for (final entry in answers) {
      if (entry is! Map) continue;
      final type = entry['type'];
      if (type is! num || type.toInt() != expectedType) continue;
      final data = entry['data'];
      if (data is! String) continue;
      final address = InternetAddress.tryParse(data.trim());
      if (address == null) continue;
      final matchesType =
          (expectedType == DnsRecordType.a &&
              address.type == InternetAddressType.IPv4) ||
          (expectedType == DnsRecordType.aaaa &&
              address.type == InternetAddressType.IPv6);
      if (!matchesType) continue;

      if (seen.add(address.address)) {
        addresses.add(address);
        final ttl = entry['TTL'];
        if (ttl is num && ttl >= 0) {
          final seconds = ttl.toInt();
          if (minTtlSeconds == null || seconds < minTtlSeconds) {
            minTtlSeconds = seconds;
          }
        }
      }
    }

    return DohDnsAnswer(
      addresses: List<InternetAddress>.unmodifiable(addresses),
      ttl: _clampTtl(minTtlSeconds),
    );
  }

  static Duration _clampTtl(int? seconds) {
    if (seconds == null) return defaultTtl;
    final clamped = seconds.clamp(minTtl.inSeconds, maxTtl.inSeconds);
    return Duration(seconds: clamped);
  }

  /// 跳过 DNS 压缩域名，返回紧随域名之后的偏移量。
  static int _skipName(Uint8List bytes, int startOffset) {
    var offset = startOffset;
    var steps = 0;
    while (offset < bytes.length) {
      if (++steps > 128) {
        throw const FormatException('DNS 域名指针嵌套过深');
      }
      final length = bytes[offset];
      if (length == 0) {
        return offset + 1;
      }
      if ((length & 0xC0) == 0xC0) {
        if (offset + 2 > bytes.length) {
          throw const FormatException('DNS 域名压缩指针截断');
        }
        return offset + 2;
      }
      if ((length & 0xC0) != 0) {
        throw const FormatException('DNS 域名标签标志位无效');
      }
      offset += 1 + length;
    }
    throw const FormatException('DNS 域名缺少终止符');
  }
}
