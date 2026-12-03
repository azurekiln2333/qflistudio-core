import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_jsonl.dart';
import 'package:qfli_studio_core/interop/toolchain_catalog.dart';
import 'package:qfli_studio_core/interop/toolchain_protocol.dart';

const _session = '0123456789abcdef0123456789abcdef';
const _digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

ToolchainLease _lease(String packageName) => ToolchainLease(
  packageName: packageName,
  longVersionCode: '1',
  abi: 'arm64-v8a',
  manifestSha256: _digest,
);

Map<String, Object?> _leaseJson(Object? packageName) => {
  'packageName': packageName,
  'longVersionCode': '1',
  'abi': 'arm64-v8a',
  'manifestSha256': _digest,
};

Map<String, Object?> _request(Object? packageName) => {
  'protocol': kToolchainProtocol,
  'sessionId': _session,
  'action': 'run',
  'language': 'dart',
  'projectRoot': '/owned/project',
  'entry': 'src/main.dart',
  'outputDir': '/owned/output',
  'assetsRoot': '/owned/assets',
  'timeoutMs': 1000,
  'stdinPresent': false,
  'argv': <String>[],
  'lease': _leaseJson(packageName),
};

ToolchainRequestEnvelope _decodeRequest(String source) =>
    ToolchainRequestEnvelope.decode(
      utf8.encode(source),
      compiledAbi: 'arm64-v8a',
    );

ToolchainJsonlDecoder _decoder(ToolchainLease lease) => ToolchainJsonlDecoder(
  sessionId: _session,
  lease: lease,
  limits: ToolchainProtocolLimits(),
);

String _eventSource(
  int seq,
  String event,
  Map<String, Object?> fields,
) {
  final envelope = {
    'protocol': kToolchainProtocol,
    'sessionId': _session,
    'seq': seq,
    'event': event,
    ...fields,
  };
  return '${jsonEncode(envelope)}\n';
}

List<int> _accepted(Object? lease) =>
    utf8.encode(_eventSource(1, 'accepted', {'lease': lease}));

String _packageWithBytes(int length) =>
    'a.${List.filled(length - 2, 'a').join()}';

String _unicodeJsonString(String value) {
  final escaped = value.codeUnits
      .map((unit) => '\\u${unit.toRadixString(16).padLeft(4, '0')}')
      .join();
  return '"$escaped"';
}

String _replacePackage(String source, String encodedPackage) =>
    source.replaceFirst(
      '"packageName":"a.b"',
      '"packageName":$encodedPackage',
    );

Matcher _failure([String code = ToolchainErrorCode.protocolError]) => throwsA(
  isA<ToolchainProtocolException>().having((error) => error.code, 'code', code),
);

void main() {
  group('A46 decoded lease packageName grammar', () {
    test('accepts 3, 222 and 223 ASCII bytes without per-segment caps', () {
      for (final length in [3, 222, 223]) {
        final packageName = length == 3 ? 'a.b' : _packageWithBytes(length);
        final lease = _lease(packageName);
        final envelope = _decodeRequest(jsonEncode(_request(packageName)));
        expect(utf8.encode(packageName), hasLength(length));
        expect(lease.packageName, packageName);
        expect(envelope.sessionId, _session);
        expect(envelope.lease, lease);
        envelope.validateSemantics(
          limits: ToolchainProtocolLimits(),
          stdinLength: 0,
        );
        final decoder = _decoder(lease);
        final event = decoder.add(_accepted(envelope.lease.toJson())).single;
        expect((event as ToolchainAcceptedEvent).lease, lease);
        decoder.add(
          utf8.encode(
            _eventSource(2, 'done', {
              'exitCode': 0,
              'outputTruncated': false,
            }),
          ),
        );
        decoder.finish(processExitCode: 0, supervisorConfirmedStop: true);
      }
    });

    test('rejects 224 and 256 bytes in constructors, requests and echoes', () {
      for (final length in [224, 256]) {
        final packageName = _packageWithBytes(length);
        expect(utf8.encode(packageName), hasLength(length));
        expect(() => _lease(packageName), _failure());
        expect(
          () => _decodeRequest(jsonEncode(_request(packageName))),
          _failure(),
        );
        final decoder = _decoder(_lease('a.b'));
        expect(
          () => decoder.add(_accepted(_leaseJson(packageName))),
          _failure(),
        );
        expect(decoder.accepted, isFalse);
        expect(decoder.terminal, isNull);
      }
    });

    test('preserves case, digits, underscores and keyword segments', () {
      for (final packageName in ['A.B0_', 'com.Example_tool.V2', 'a.class']) {
        final lease = _lease(packageName);
        expect(lease.packageName, packageName);
        expect(_decodeRequest(jsonEncode(_request(packageName))).lease, lease);
      }
      final upper = _lease('a.B');
      final lower = _lease('a.b');
      expect(upper, isNot(lower));
      expect({upper, lower}, hasLength(2));
      expect(upper.toJson()['packageName'], 'a.B');
      expect(lower.toJson()['packageName'], 'a.b');
    });

    test('accepts all eleven exact frozen extension IDs', () {
      final packages = [
        for (final suffix in [
          'cpp',
          'dart',
          'go',
          'java',
          'json',
          'script',
          'note',
          'pyflow',
          'rust',
          'sql',
          'web',
        ])
          'com.azurekiln.qfli.$suffix.toolchain',
      ];
      expect(
        ToolchainProducts.all.map((product) => product.androidExtensionId),
        packages,
      );
      for (final packageName in packages) {
        final lease = _lease(packageName);
        final envelope = _decodeRequest(jsonEncode(_request(packageName)));
        final event = _decoder(lease)
            .add(_accepted(envelope.lease.toJson()))
            .single;
        expect(
          (event as ToolchainAcceptedEvent).lease.packageName,
          packageName,
        );
      }
    });

    test('JSON escape spelling preserves identity and decoded byte bounds', () {
      final maximum = _packageWithBytes(223);
      final spellings = {
        '"a.b"': 'a.b',
        r'"\u0061\u002eb"': 'a.b',
        _unicodeJsonString('a.b'): 'a.b',
        _unicodeJsonString(maximum): maximum,
      };
      for (final entry in spellings.entries) {
        final source = _replacePackage(jsonEncode(_request('a.b')), entry.key);
        final envelope = _decodeRequest(source);
        final lease = _lease(entry.value);
        expect(envelope.lease, lease);
        expect(envelope.lease.hashCode, lease.hashCode);
        expect(envelope.lease.toJson()['packageName'], entry.value);
        final accepted = _replacePackage(
          _eventSource(1, 'accepted', {'lease': _leaseJson('a.b')}),
          entry.key,
        );
        final event = _decoder(lease).add(utf8.encode(accepted)).single;
        expect((event as ToolchainAcceptedEvent).lease, lease);
      }
      final oversized = _unicodeJsonString(_packageWithBytes(224));
      expect(
        () => _decodeRequest(
          _replacePackage(jsonEncode(_request('a.b')), oversized),
        ),
        _failure(),
      );
      expect(
        () => _decoder(_lease('a.b')).add(
          utf8.encode(
            _replacePackage(
              _eventSource(1, 'accepted', {'lease': _leaseJson('a.b')}),
              oversized,
            ),
          ),
        ),
        _failure(),
      );
    });

    test('rejects malformed segments and non-package punctuation', () {
      for (final packageName in [
        '',
        'a',
        'ab',
        'android',
        '.a',
        'a.',
        'a..b',
        '.',
        '..',
        '1a.b',
        '_a.b',
        'a.1b',
        'a._b',
        r'a.$b',
        'a.b-c',
        'a.b+c',
        'a/b',
        r'a\b',
        'a:b',
        'a."b',
        'a.%62',
      ]) {
        expect(() => _lease(packageName), _failure(), reason: packageName);
        expect(
          () => _decodeRequest(jsonEncode(_request(packageName))),
          _failure(),
          reason: packageName,
        );
      }
    });

    test('rejects whitespace, controls and non-ASCII anywhere', () {
      for (final packageName in [
        for (final unit in [
          for (var unit = 0; unit <= 0x20; unit++) unit,
          0x7f,
        ]) ...[
          '${String.fromCharCode(unit)}a.b',
          'a.${String.fromCharCode(unit)}b',
          'a.b${String.fromCharCode(unit)}',
        ],
        'a.b\r\n',
        'é.b',
        'a.中',
        'Ａ.b',
        'a.ｂ',
        'a．b',
        'a.\u0080',
        'a.b\u2028',
        'a.b\u2029',
        'a.😀',
      ]) {
        expect(
          () => _lease(packageName),
          _failure(),
          reason: jsonEncode(packageName),
        );
        expect(
          () => _decodeRequest(jsonEncode(_request(packageName))),
          _failure(),
          reason: jsonEncode(packageName),
        );
      }
    });

    test('escaped controls and Unicode cannot bypass the grammar', () {
      for (final encodedPackage in [
        r'"a.b\u0000"',
        r'"\u0020a.b"',
        r'"a.\u0020b"',
        r'"a.b\t"',
        r'"a.b\r"',
        r'"a.b\n"',
        r'"a.b\r\n"',
        r'"a\/b"',
        r'"a\\b"',
        r'"a\u002fb"',
        r'"a\u005cb"',
        r'"a.b\u007f"',
        r'"a.\u00e9"',
        r'"a.\u4e2d"',
        r'"a.\ud83d\ude00"',
      ]) {
        expect(
          () => _decodeRequest(
            _replacePackage(jsonEncode(_request('a.b')), encodedPackage),
          ),
          _failure(),
          reason: encodedPackage,
        );
        final decoder = _decoder(_lease('a.b'));
        expect(
          () => decoder.add(
            utf8.encode(
              _replacePackage(
                _eventSource(1, 'accepted', {'lease': _leaseJson('a.b')}),
                encodedPackage,
              ),
            ),
          ),
          _failure(),
          reason: encodedPackage,
        );
        expect(decoder.accepted, isFalse);
      }
    });

    test('wrong-type or missing packageName and unknown lease keys reject', () {
      final leases = <Map<String, Object?>>[
        for (final value in <Object?>[
          null,
          1,
          1.5,
          true,
          false,
          <Object?>[],
          <String, Object?>{},
        ])
          _leaseJson(value),
        _leaseJson('a.b')..remove('packageName'),
        {..._leaseJson('a.b'), 'extra': 1},
      ];
      for (final lease in leases) {
        final request = _request('a.b')..['lease'] = lease;
        expect(() => _decodeRequest(jsonEncode(request)), _failure());
        final decoder = _decoder(_lease('a.b'));
        expect(() => decoder.add(_accepted(lease)), _failure());
        expect(decoder.accepted, isFalse);
      }
    });

    test('duplicate decoded lease keys reject before request correlation', () {
      for (final key in ['"packageName"', r'"\u0070ackageName"']) {
        final member = '"packageName":"a.b",$key:"a.b"';
        final request = jsonEncode(_request('a.b')).replaceFirst(
          '"packageName":"a.b"',
          member,
        );
        expect(() => _decodeRequest(request), throwsFormatException);
        final accepted = _eventSource(1, 'accepted', {
          'lease': _leaseJson('a.b'),
        }).replaceFirst('"packageName":"a.b"', member);
        final decoder = _decoder(_lease('a.b'));
        expect(() => decoder.add(utf8.encode(accepted)), _failure());
        expect(decoder.accepted, isFalse);
      }
    });

    test('invalid JSON escapes and surrogates are syntax errors', () {
      for (final encodedPackage in [
        r'"a.\ud800"',
        r'"a.\udc00"',
        r'"a.\uZZZZ"',
        r'"a.\x62"',
        '"a.b\n"',
      ]) {
        expect(
          () => _decodeRequest(
            _replacePackage(jsonEncode(_request('a.b')), encodedPackage),
          ),
          throwsFormatException,
          reason: encodedPackage,
        );
      }
    });
  });

  group('A46 package syntax stays separate from identity and correlation', () {
    test('catalog and host identity checks are not package syntax', () {
      for (final packageName in [
        'com.example.toolchain',
        'com.azurekiln.qflistudio',
      ]) {
        expect(ToolchainProducts.byAndroidExtensionId(packageName), isNull);
        final envelope = _decodeRequest(jsonEncode(_request(packageName)));
        expect(envelope.lease.packageName, packageName);
        envelope.validateSemantics(
          limits: ToolchainProtocolLimits(),
          stdinLength: 0,
        );
      }
      // The lease grammar does not inherit the release test-record's 200 cap.
      for (var length = 201; length <= 223; length++) {
        expect(
          _lease(_packageWithBytes(length)).packageName,
          hasLength(length),
        );
      }
    });

    test('generic Web requests echo a different valid package', () {
      const packageName = 'com.azurekiln.qfli.sql.toolchain';
      final request = _request(packageName)
        ..['action'] = 'preview'
        ..['language'] = 'web'
        ..['entry'] = 'index.html';
      final envelope = _decodeRequest(jsonEncode(request));
      envelope.validateSemantics(
        limits: ToolchainProtocolLimits(),
        stdinLength: 0,
      );
      final event = _decoder(envelope.lease)
          .add(_accepted(envelope.lease.toJson()))
          .single;
      expect((event as ToolchainAcceptedEvent).lease, _lease(packageName));
      // Installed identity and capability checks authorize work, not syntax.
    });

    test('a different first accepted lease fails exact host correlation', () {
      for (final packageName in [
        'a.B',
        'com.azurekiln.qfli.sql.toolchain',
        _packageWithBytes(223),
      ]) {
        final envelope = _decodeRequest(jsonEncode(_request(packageName)));
        final decoder = _decoder(_lease('a.b'));
        expect(
          () => decoder.add(_accepted(envelope.lease.toJson())),
          _failure(),
        );
        expect(decoder.accepted, isFalse);
        expect(decoder.terminal, isNull);
        expect(
          () => decoder.finish(
            processExitCode: 0,
            supervisorConfirmedStop: true,
          ),
          _failure(),
        );
      }
    });

    test('semantic failures follow accepted with existing codes', () {
      final base = _request(_packageWithBytes(223));
      final requests = [
        ({...base}..remove('action'), ToolchainErrorCode.badRequest),
        ({...base, 'action': true}, ToolchainErrorCode.badRequest),
        ({...base, 'action': 'invented'}, ToolchainErrorCode.unsupportedAction),
        ({...base, 'entry': 'src/a\u0000.dart'}, ToolchainErrorCode.badRequest),
        ({...base, 'timeoutMs': 1000.5}, ToolchainErrorCode.badRequest),
      ];
      for (final (request, code) in requests) {
        final envelope = _decodeRequest(jsonEncode(request));
        final decoder = _decoder(envelope.lease);
        decoder.add(_accepted(envelope.lease.toJson()));
        expect(decoder.accepted, isTrue);
        expect(
          () => envelope.validateSemantics(
            limits: ToolchainProtocolLimits(),
            stdinLength: 0,
          ),
          _failure(code),
        );
        final event = decoder.add(
          utf8.encode(
            _eventSource(2, 'error', {
              'code': code,
              'text': 'Invalid request semantics',
              'exitCode': 1,
              'outputTruncated': false,
            }),
          ),
        ).single;
        expect((event as ToolchainTerminalEvent).code, code);
        decoder.finish(processExitCode: 1, supervisorConfirmedStop: true);
      }
    });
  });
}
