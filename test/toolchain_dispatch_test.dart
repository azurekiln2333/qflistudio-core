import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_jsonl.dart';
import 'package:qfli_studio_core/interop/src/strict_json.dart';
import 'package:qfli_studio_core/interop/toolchain_protocol.dart';

const _session = '0123456789abcdef0123456789abcdef';
const _digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

ToolchainLease _lease({String version = '1', String abi = 'arm64-v8a'}) =>
    ToolchainLease(
      packageName: 'com.azurekiln.qfli.dart.toolchain',
      longVersionCode: version,
      abi: abi,
      manifestSha256: _digest,
    );

Map<String, Object> _request() => {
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
  'lease': _lease().toJson(),
};

Map<String, Object> _artifact({
  String id = 'document',
  String path = 'out/document.json',
}) => {
  'id': id,
  'path': path,
  'type': 'formatted-document',
  'size': 8,
  'sha256': _digest,
  'abi': 'none',
  'runMode': 'none',
};

ToolchainArtifact _decodeArtifact(String source) =>
    ToolchainArtifact.fromJson(parseStrictJsonBytes(utf8.encode(source)));

List<int> _eventBytes(
  int seq,
  String event,
  Map<String, Object> fields,
) => utf8.encode(
  '${jsonEncode({'protocol': kToolchainProtocol, 'sessionId': _session, 'seq': seq, 'event': event, ...fields})}\n',
);

void main() {
  group('installed lease and Android limits', () {
    test(
      'lease has value equality and canonical positive int64 string version',
      () {
        expect(_lease(), _lease());
        expect(_lease().hashCode, _lease().hashCode);
        expect(
          _lease(version: '9223372036854775807').longVersionCode,
          '9223372036854775807',
        );
        expect(_lease(), isNot(_lease(abi: 'x86_64')));
        for (final version in [
          '0',
          '01',
          '+1',
          '-1',
          ' 1',
          '1 ',
          '1.0',
          '1e0',
          '9223372036854775808',
          '99999999999999999999',
        ]) {
          expect(
            () => _lease(version: version),
            throwsA(isA<ToolchainProtocolException>()),
          );
        }
        expect(
          () => _lease(abi: 'none'),
          throwsA(isA<ToolchainProtocolException>()),
        );
      },
    );

    test(
      'effective limits cannot be silently enlarged or increased to minima',
      () {
        expect(
          ToolchainProtocolLimits(eventLineBytes: 1024).eventLineBytes,
          1024,
        );
        expect(ToolchainProtocolLimits(artifactBytes: 0).artifactBytes, 0);
        for (final size in [1023, 65537]) {
          expect(
            () => ToolchainProtocolLimits(eventLineBytes: size),
            throwsArgumentError,
          );
        }
        expect(
          () => ToolchainProtocolLimits(retainedOutputBytes: 131073),
          throwsArgumentError,
        );
        expect(
          () => ToolchainProtocolLimits(timeoutMs: 999),
          throwsArgumentError,
        );
        expect(
          () => ToolchainProtocolLimits(artifactFiles: 65),
          throwsArgumentError,
        );
      },
    );

    test(
      'relative paths use UTF-8 byte bounds and reject every escape form',
      () {
        expect(isToolchainRelativePath('src/文件.dart'), isTrue);
        for (final path in [
          '',
          '/a',
          'C:a',
          r'a\b',
          'a//b',
          'a/../b',
          './a',
          'a/',
          'a\u0000b',
          'a\u007fb',
        ]) {
          expect(isToolchainRelativePath(path), isFalse, reason: path);
        }
        expect(
          isToolchainRelativePath('${List.filled(120, 'é').join()}'),
          isTrue,
        );
        expect(
          isToolchainRelativePath('${List.filled(121, 'é').join()}'),
          isFalse,
        );
      },
    );

    test('Lua bytecode is program output while document results are not', () {
      for (final type in [
        'lua-bytecode',
        'diagnostics',
        'query-result',
        'formatted-document',
      ]) {
        final artifact = ToolchainArtifact.fromJson(
          parseStrictJsonBytes(
            utf8.encode(
              jsonEncode({
                'id': 'compiled',
                'path': 'output/main.luac',
                'type': type,
                'size': 8,
                'sha256': _digest,
                'abi': 'none',
                'runMode': 'vm',
              }),
            ),
          ),
        );
        expect(artifact.isProgram, type == 'lua-bytecode', reason: type);
      }
    });
  });

  group('A45 artifact IDs are decoded opaque visible ASCII', () {
    test('accepts every visible character and preserves exact ID values', () {
      for (var unit = 0x21; unit <= 0x7e; unit++) {
        final id = String.fromCharCode(unit);
        expect(_decodeArtifact(jsonEncode(_artifact(id: id))).id, id);
      }
      for (final id in [
        '../x',
        r'$(command);|&<>*?[]{}',
        '%2f',
        'MiXeD',
        for (final character in ['!', '~', '"', '\\'])
          List.filled(64, character).join(),
      ]) {
        final artifact = _decodeArtifact(jsonEncode(_artifact(id: id)));
        expect(artifact.id, id);
        expect(artifact.path, 'out/document.json');
      }
    });

    test('JSON escape spelling does not change identity or decoded length', () {
      final spellings = <String, String>{
        r'"!"': '!',
        r'"\u0021"': '!',
        r'"/"': '/',
        r'"\/"': '/',
        r'"\u002f"': '/',
        for (final entry in {
          r'\u0021': '!',
          r'\u0022': '"',
          r'\u005c': '\\',
        }.entries)
          '"${List.filled(64, entry.key).join()}"': List.filled(
            64,
            entry.value,
          ).join(),
      };
      for (final entry in spellings.entries) {
        final source = jsonEncode(
          _artifact(),
        ).replaceFirst('"id":"document"', '"id":${entry.key}');
        expect(_decodeArtifact(source).id, entry.value);
      }
    });

    test(
      'rejects empty, whitespace, controls, non-ASCII and 65 characters',
      () {
        for (final id in [
          '',
          ' ',
          ' id',
          'id ',
          'i d',
          for (var unit = 0; unit <= 0x1f; unit++) ...[
            String.fromCharCode(unit),
            'id${String.fromCharCode(unit)}',
          ],
          '\u007f',
          '\u0080',
          'é',
          '中',
          '😀',
          List.filled(65, '!').join(),
          List.filled(65, '"').join(),
          List.filled(65, '\\').join(),
        ]) {
          expect(
            () => _decodeArtifact(jsonEncode(_artifact(id: id))),
            throwsA(isA<ToolchainProtocolException>()),
            reason: jsonEncode(id),
          );
        }
      },
    );

    test('rejects non-string IDs and 65 Unicode-escaped characters', () {
      final escapedId = List.filled(65, r'\u0021').join();
      for (final encodedId in [
        '"$escapedId"',
        'null',
        '1',
        'true',
        '[]',
        '{}',
      ]) {
        final source = jsonEncode(
          _artifact(),
        ).replaceFirst('"id":"document"', '"id":$encodedId');
        expect(
          () => _decodeArtifact(source),
          throwsA(isA<ToolchainProtocolException>()),
          reason: encodedId,
        );
      }
    });

    test('opaque IDs do not relax independent path or descriptor rules', () {
      for (final id in ['../x', '/', '\\', ':', r'a\b', 'a:b']) {
        expect(_decodeArtifact(jsonEncode(_artifact(id: id))).id, id);
        expect(
          () => _decodeArtifact(jsonEncode(_artifact(id: id, path: id))),
          throwsA(isA<ToolchainProtocolException>()),
        );
      }
      for (final descriptor in [
        {..._artifact(id: '/'), 'extra': 1},
        {..._artifact(id: '/'), 'type': 'Formatted-Document'},
        {..._artifact(id: '/'), 'type': '../document'},
      ]) {
        expect(
          () => _decodeArtifact(jsonEncode(descriptor)),
          throwsA(isA<ToolchainProtocolException>()),
        );
      }
    });

    test('duplicate IDs reject after decoding alternate escape spellings', () {
      final spellings = {
        r'"\u0021"': '!',
        r'"\/"': '/',
        r'"\u002f"': '/',
        r'"\u0022"': '"',
        r'"\u005c"': '\\',
      };
      for (final entry in spellings.entries) {
        final decoder = ToolchainJsonlDecoder(
          sessionId: _session,
          lease: _lease(),
          limits: ToolchainProtocolLimits(),
        );
        decoder.add(_eventBytes(1, 'accepted', {'lease': _lease().toJson()}));
        decoder.add(
          _eventBytes(2, 'artifact', {'artifact': _artifact(id: entry.value)}),
        );
        final duplicate = utf8
            .decode(
              _eventBytes(3, 'artifact', {
                'artifact': _artifact(path: 'out/other.json'),
              }),
            )
            .replaceFirst('"id":"document"', '"id":${entry.key}');
        expect(
          () => decoder.add(utf8.encode(duplicate)),
          throwsA(isA<ToolchainProtocolException>()),
        );
        expect(decoder.artifacts.single.id, entry.value);
      }
    });

    test('case and percent spelling remain distinct exact identities', () {
      final decoder = ToolchainJsonlDecoder(
        sessionId: _session,
        lease: _lease(),
        limits: ToolchainProtocolLimits(),
      );
      decoder.add(_eventBytes(1, 'accepted', {'lease': _lease().toJson()}));
      final ids = ['A', 'a', '/', '%2f'];
      for (var index = 0; index < ids.length; index++) {
        decoder.add(
          _eventBytes(index + 2, 'artifact', {
            'artifact': _artifact(id: ids[index], path: 'out/$index.json'),
          }),
        );
      }
      expect(decoder.artifacts.map((artifact) => artifact.id), ids);
      decoder.add(
        _eventBytes(6, 'done', {'exitCode': 0, 'outputTruncated': false}),
      );
      decoder.finish(processExitCode: 0, supervisorConfirmedStop: true);
    });
  });

  group('request syntax and semantic validation are separate', () {
    test('fraction/exponent tokens correlate but fail integer semantics', () {
      for (final token in ['1000.0', '1000.5', '1e3']) {
        final source = jsonEncode(
          _request(),
        ).replaceFirst('"timeoutMs":1000', '"timeoutMs":$token');
        final envelope = ToolchainRequestEnvelope.decode(
          utf8.encode(source),
          compiledAbi: 'arm64-v8a',
        );
        expect(envelope.sessionId, _session);
        expect(
          () => envelope.validateSemantics(
            limits: ToolchainProtocolLimits(),
            stdinLength: 0,
          ),
          throwsA(
            isA<ToolchainProtocolException>().having(
              (e) => e.code,
              'code',
              'bad_request',
            ),
          ),
        );
      }
    });

    test(
      'escaped NUL is semantic bad_request, not an uncorrelatable envelope',
      () {
        for (final key in ['entry', 'argv']) {
          final request = _request();
          request[key] = key == 'entry' ? 'src/a\u0000.dart' : ['a\u0000b'];
          final envelope = ToolchainRequestEnvelope.decode(
            utf8.encode(jsonEncode(request)),
            compiledAbi: 'arm64-v8a',
          );
          expect(envelope.lease, _lease());
          expect(
            () => envelope.validateSemantics(
              limits: ToolchainProtocolLimits(),
              stdinLength: 0,
            ),
            throwsA(
              isA<ToolchainProtocolException>().having(
                (e) => e.code,
                'code',
                'bad_request',
              ),
            ),
          );
        }
      },
    );

    test(
      'missing semantic field correlates; wrong ABI and unknown envelope keys do not',
      () {
        final request = _request()..remove('action');
        final envelope = ToolchainRequestEnvelope.decode(
          utf8.encode(jsonEncode(request)),
          compiledAbi: 'arm64-v8a',
        );
        expect(
          () => envelope.validateSemantics(
            limits: ToolchainProtocolLimits(),
            stdinLength: 0,
          ),
          throwsA(
            isA<ToolchainProtocolException>().having(
              (e) => e.code,
              'code',
              'bad_request',
            ),
          ),
        );
        expect(
          () => ToolchainRequestEnvelope.decode(
            utf8.encode(jsonEncode(_request())),
            compiledAbi: 'x86_64',
          ),
          throwsA(isA<ToolchainProtocolException>()),
        );
        expect(
          () => ToolchainRequestEnvelope.decode(
            utf8.encode(jsonEncode({..._request(), 'extra': 1})),
            compiledAbi: 'arm64-v8a',
          ),
          throwsA(isA<ToolchainProtocolException>()),
        );
        final leaseExtra = _request()
          ..['lease'] = {..._lease().toJson(), 'extra': 1};
        expect(
          () => ToolchainRequestEnvelope.decode(
            utf8.encode(jsonEncode(leaseExtra)),
            compiledAbi: 'arm64-v8a',
          ),
          throwsA(isA<ToolchainProtocolException>()),
        );
      },
    );

    test(
      'duplicate decoded nested option keys and invalid syntax fail before correlation',
      () {
        final source = jsonEncode(_request());
        for (final suffix in [
          ',"options":{"a":1,"\\u0061":2}}',
          ',"options":{"a":NaN}}',
          ',"options":{"a":"\\ud800"}}',
        ]) {
          expect(
            () => ToolchainRequestEnvelope.decode(
              utf8.encode(source.substring(0, source.length - 1) + suffix),
              compiledAbi: 'arm64-v8a',
            ),
            throwsA(
              anyOf(isA<FormatException>(), isA<ToolchainProtocolException>()),
            ),
          );
        }
      },
    );

    test(
      'false requires empty input and true preserves explicit empty input',
      () {
        final request = _request();
        final envelope = ToolchainRequestEnvelope.decode(
          utf8.encode(jsonEncode(request)),
          compiledAbi: 'arm64-v8a',
        );
        expect(
          () => envelope.validateSemantics(
            limits: ToolchainProtocolLimits(),
            stdinLength: 1,
          ),
          throwsA(isA<ToolchainProtocolException>()),
        );
        request['stdinPresent'] = true;
        final explicit = ToolchainRequestEnvelope.decode(
          utf8.encode(jsonEncode(request)),
          compiledAbi: 'arm64-v8a',
        );
        explicit.validateSemantics(
          limits: ToolchainProtocolLimits(),
          stdinLength: 0,
        );
        expect(explicit.object['stdinPresent'], isNotNull);
      },
    );
  });
}
