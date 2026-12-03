import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_capabilities.dart';
import 'package:qfli_studio_core/interop/src/capability_canonical_json.dart';
import 'package:qfli_studio_core/interop/src/strict_json.dart';

import '../tool/interop/canonicalize_capabilities.dart' as generator;

const _hosted = <String, String>{
  'GITHUB_ACTIONS': 'true',
  'RUNNER_ENVIRONMENT': 'github-hosted',
};
const _source = '''
{
  "schema": 1, "revision": 1, "protocol": "qfli-toolchain/1",
  "language": "cpp", "languages": ["cpp"],
  "platforms": {
    "ohos": {
      "presentation": "receiver", "delivery": "none", "nestedPath": false,
      "commands": {}, "actions": []
    },
    "android": {
      "presentation": "caller", "delivery": "none", "nestedPath": false,
      "commands": {}, "actions": []
    }
  }
}
''';
const _canonical =
    '{"language":"cpp","languages":["cpp"],"platforms":{'
    '"android":{"actions":[],"commands":{},"delivery":"none",'
    '"nestedPath":false,"presentation":"caller"},'
    '"ohos":{"actions":[],"commands":{},"delivery":"none",'
    '"nestedPath":false,"presentation":"receiver"}},'
    '"protocol":"qfli-toolchain/1","revision":1,"schema":1}';
const _digest =
    'd60132b4ff80b71f4962ae28e61095deb91a82a5078e9229638329ad3322325b';

void main() {
  // Even filesystem regression fixtures are executed only in hosted Actions.
  setUpAll(() => generator.requireGitHubHosted(Platform.environment));

  group('production codec packaging bytes', () {
    test('emits exact canonical bytes and lowercase digest without LF', () {
      final result = generator.canonicalizeCapabilities(utf8.encode(_source));
      final decoded = ToolchainCapabilities.decode(utf8.encode(_source));
      expect(result.canonicalUtf8, utf8.encode(_canonical));
      expect(result.canonicalUtf8, decoded.canonicalUtf8);
      expect(result.canonicalUtf8, hasLength(305));
      expect(result.canonicalUtf8.last, 0x7d);
      expect(result.digestAscii, ascii.encode(_digest));
      expect(ascii.decode(result.digestAscii), decoded.sha256);
      expect(
        ascii.decode(result.digestAscii),
        matches(RegExp(r'^[0-9a-f]{64}$')),
      );
      expect(result.digestAscii, hasLength(64));
      expect(result.digestAscii, isNot(contains(0x0a)));
      expect(() => result.canonicalUtf8[0] = 0, throwsUnsupportedError);
      expect(() => result.digestAscii.add(0x0a), throwsUnsupportedError);
    });

    test('repeated production is deterministic and does not mutate source', () {
      final source = utf8.encode(_source);
      final before = List<int>.of(source);
      final first = generator.canonicalizeCapabilities(source);
      final second = generator.canonicalizeCapabilities(first.canonicalUtf8);
      expect(second.canonicalUtf8, first.canonicalUtf8);
      expect(second.digestAscii, first.digestAscii);
      expect(source, before);
    });

    test('keeps codec Unicode and escape bytes in a complete manifest', () {
      final source = _source.replaceFirst(
        '"languages": ["cpp"]',
        r'"languages":["cpp","\u00e9\u4e2d\u0065\u0301\u2028\u2029\ud83d\ude00\u007f"]',
      );
      final expected = utf8.encode(
        _canonical.replaceFirst(
          '"languages":["cpp"]',
          '"languages":["cpp","é中e\u0301\u2028\u2029😀\u007f"]',
        ),
      );
      final result = generator.canonicalizeCapabilities(utf8.encode(source));
      expect(result.canonicalUtf8, expected);
      expect(
        result.digestAscii,
        ascii.encode(crypto.sha256.convert(expected).toString()),
      );
    });

    test('preserves action array order and isolated platform declarations', () {
      final source = _withQueryModes('["script","statement"]');
      final result = generator.canonicalizeCapabilities(utf8.encode(source));
      final decoded = ToolchainCapabilities.decode(result.canonicalUtf8);
      expect(decoded.profile('android').actions.single.queryModes, <String>[
        'script',
        'statement',
      ]);
      expect(decoded.profile('ohos').actions, isEmpty);
      expect(result.digestAscii, ascii.encode(decoded.sha256));
    });

    // These are the frozen amendment-3 primitive vectors. They exercise the
    // production codec's serializer, not a packaging-specific reimplementation.
    final vectors = <({String input, String hex, String digest})>[
      (
        input: r'{"s":"\"\\\/\b\t\n\f\r\u0001\u001f"}',
        hex:
            '7b2273223a225c225c5c2f5c625c745c6e5c665c725c75303030315c7530303166227d',
        digest:
            '56b4b7ebd1f5728c1b15db55fc5817aea601450711bb434a11a57c60af0f17d6',
      ),
      (
        input:
            r'{"s":"\u00e9\u4e2d\u0065\u0301\u2028\u2029\ud83d\ude00\u007f"}',
        hex: '7b2273223a22c3a9e4b8ad65cc81e280a8e280a9f09f98807f227d',
        digest:
            'ee5ca9709ee6f94566ac103a2c469f1223458cb9463d027e4a5ea39ba78ec106',
      ),
      (
        input: r'{"\ud800\udc00":"supplementary","\ue000":"bmp","a":"ascii"}',
        hex:
            '7b2261223a226173636969222c22ee8080223a22626d70222c22f0908080223a22737570706c656d656e74617279227d',
        digest:
            '144a1806534e5d25e81ad0b41219da80b94a75a737eb6b43658f489a26861d24',
      ),
      (
        input: r'{"z":[{"b":2,"a":1},"e\u0301","\u00e9"],"a":true}',
        hex:
            '7b2261223a747275652c227a223a5b7b2261223a312c2262223a327d2c2265cc81222c22c3a9225d7d',
        digest:
            '37a073eae0b076a8b80773178f658e64709ce6d9bdf5c18bfef2d85889386ad8',
      ),
    ];
    for (final vector in vectors) {
      test('matches frozen vector ${vector.digest.substring(0, 8)}', () {
        final bytes = canonicalCapabilityJsonUtf8(
          parseStrictJson(vector.input),
        );
        expect(
          bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
          vector.hex,
        );
        expect(crypto.sha256.convert(bytes).toString(), vector.digest);
        // A serializer vector is not a complete capability manifest.
        expect(
          () => generator.canonicalizeCapabilities(utf8.encode(vector.input)),
          throwsFormatException,
        );
      });
    }

    final invalidDocuments = <String, String>{
      'duplicate decoded root key': _source.replaceFirst(
        '"schema": 1',
        r'"schema":1,"\u0073chema":1',
      ),
      'duplicate nested key': _source.replaceFirst(
        '"nestedPath": false',
        '"nestedPath":false,"nestedPath":false',
      ),
      'unknown schema': _source.replaceFirst('"schema": 1', '"schema": 2'),
      'unknown field': _source.replaceFirst(
        '"schema": 1',
        '"schema":1,"support":true',
      ),
      'fractional revision': _source.replaceFirst(
        '"revision": 1',
        '"revision":1.0',
      ),
      'exponent revision': _source.replaceFirst(
        '"revision": 1',
        '"revision":1e0',
      ),
      'additional platform': _source.replaceFirst(
        '"platforms": {',
        '"platforms":{"linux":{},',
      ),
      'unknown delivery': _source.replaceFirst('"none"', '"stream"'),
      'escaped NUL': _source.replaceFirst('"cpp"', r'"c\u0000pp"'),
      'unpaired surrogate': _source.replaceFirst('"cpp"', r'"\ud800"'),
      'query without modes': _withQueryModes(null),
      'duplicate query modes': _withQueryModes('["statement","statement"]'),
      'unknown query mode': _withQueryModes('["unknown"]'),
      'modes on non-query': _withQueryModes('["statement"]')
          .replaceFirst('"action":"query"', '"action":"run"')
          .replaceFirst('"project-engine"', '"vm"'),
    };
    for (final entry in invalidDocuments.entries) {
      test('delegates strict rejection: ${entry.key}', () {
        expect(
          () => generator.canonicalizeCapabilities(utf8.encode(entry.value)),
          throwsFormatException,
        );
      });
    }

    test('rejects invalid UTF-8 and a BOM before packaging', () {
      for (final source in <List<int>>[
        <int>[0xc3, 0x28],
        <int>[0xef, 0xbb, 0xbf, ...utf8.encode(_source)],
      ]) {
        expect(
          () => generator.canonicalizeCapabilities(source),
          throwsFormatException,
        );
      }
    });

    test('applies the codec canonical-byte ceiling, not source whitespace', () {
      final padded = '${List<String>.filled(20000, ' ').join()}$_source';
      expect(
        generator.canonicalizeCapabilities(utf8.encode(padded)).canonicalUtf8,
        utf8.encode(_canonical),
      );
      final atLimit = _atCanonicalLength(16 * 1024);
      expect(
        generator.canonicalizeCapabilities(utf8.encode(atLimit)).canonicalUtf8,
        hasLength(16 * 1024),
      );
      expect(
        () => generator.canonicalizeCapabilities(
          utf8.encode(_atCanonicalLength(16 * 1024 + 1)),
        ),
        throwsFormatException,
      );
    });
  });

  group('pure drift comparison and argument parsing', () {
    test(
      'detects missing, modified, uppercase and LF outputs independently',
      () {
        final expected = generator.canonicalizeCapabilities(
          utf8.encode(_source),
        );
        List<String> drift(List<int>? canonical, List<int>? digest) =>
            generator.capabilityOutputDrift(
              expected,
              canonicalUtf8: canonical,
              digestAscii: digest,
            );
        expect(drift(utf8.encode(_canonical), ascii.encode(_digest)), isEmpty);
        expect(drift(null, null), <String>[
          'missing: canonical output',
          'missing: SHA-256 output',
        ]);
        expect(
          drift(utf8.encode('$_canonical\n'), ascii.encode(_digest)),
          <String>['modified: canonical output'],
        );
        for (final digest in <String>[
          '$_digest\n',
          _digest.toUpperCase(),
          '0',
        ]) {
          expect(drift(utf8.encode(_canonical), ascii.encode(digest)), <String>[
            'modified: SHA-256 output',
          ]);
        }
      },
    );

    test('accepts required paths with optional check in either order', () {
      final options = generator.parseCapabilityArguments(<String>[
        '--check',
        '--digest-output',
        'sha256',
        '--input',
        'source with spaces.json',
        '--output',
        'canonical.json',
      ]);
      expect(options.input, 'source with spaces.json');
      expect(options.output, 'canonical.json');
      expect(options.digestOutput, 'sha256');
      expect(options.check, isTrue);
      expect(
        generator
            .parseCapabilityArguments(_arguments('in', 'out', 'sha'))
            .check,
        isFalse,
      );
    });

    test('rejects missing paths, duplicates and unapproved switches', () {
      final valid = _arguments('in', 'out', 'sha');
      for (final arguments in <List<String>>[
        <String>[],
        <String>['--check'],
        <String>['--input', '--output', 'out', '--digest-output', 'sha'],
        <String>['--input', '', '--output', 'out', '--digest-output', 'sha'],
        <String>[
          '--input',
          'in\u0000',
          '--output',
          'out',
          '--digest-output',
          'sha',
        ],
        <String>['--input', 'in', '--output', 'out', '--digest-output'],
        <String>[...valid, '--input', 'second'],
        <String>[...valid, '--check', '--check'],
        <String>[...valid, '--help'],
        <String>[...valid, '--repair'],
      ]) {
        expect(
          () => generator.parseCapabilityArguments(arguments),
          throwsFormatException,
          reason: arguments.join(' '),
        );
      }
    });

    test('guard requires both exact hosted environment values', () {
      expect(() => generator.requireGitHubHosted(_hosted), returnsNormally);
      for (final environment in _refusedEnvironments) {
        expect(
          () => generator.requireGitHubHosted(environment),
          throwsFormatException,
        );
      }
    });
  });

  group('hosted CLI filesystem behavior', () {
    late Directory directory;
    late File input;
    late File output;
    late File digest;
    late StringBuffer diagnostics;

    setUp(() async {
      final temporary = await Directory.systemTemp.createTemp(
        'capability-generator-',
      );
      directory = Directory(await temporary.resolveSymbolicLinks());
      input = File('${directory.path}/source.json');
      output = File('${directory.path}/packaged/capabilities.json');
      digest = File('${directory.path}/packaged/capabilities.sha256');
      diagnostics = StringBuffer();
      await input.writeAsBytes(utf8.encode(_source));
    });

    tearDown(() async {
      await directory.delete(recursive: true);
    });

    Future<int> run({
      bool check = false,
      Map<String, String> environment = _hosted,
    }) => generator.runCapabilityGenerator(
      <String>[
        ..._arguments(input.path, output.path, digest.path),
        if (check) '--check',
      ],
      environment: environment,
      diagnostics: diagnostics,
    );

    test(
      'generates exact bytes, checks, and repeats without byte drift',
      () async {
        expect(await run(), 0);
        expect(await output.readAsBytes(), utf8.encode(_canonical));
        expect(await digest.readAsBytes(), ascii.encode(_digest));
        expect(await input.readAsBytes(), utf8.encode(_source));
        expect(await run(check: true), 0);
        expect(await run(), 0);
        expect(await output.readAsBytes(), utf8.encode(_canonical));
        expect(await digest.readAsBytes(), ascii.encode(_digest));
        expect(diagnostics.toString(), isEmpty);
      },
    );

    test(
      'check reports missing outputs without creating their parent',
      () async {
        expect(await run(check: true), 1);
        expect(await output.parent.exists(), isFalse);
        expect(await output.exists(), isFalse);
        expect(await digest.exists(), isFalse);
        expect(diagnostics.toString(), contains('missing: canonical output'));
        expect(diagnostics.toString(), contains('missing: SHA-256 output'));
      },
    );

    test(
      'check does not repair whitespace, casing, or a missing digest',
      () async {
        expect(await run(), 0);
        final changedCanonical = utf8.encode('$_canonical\n');
        final changedDigest = ascii.encode('${_digest.toUpperCase()}\n');
        await output.writeAsBytes(changedCanonical);
        await digest.writeAsBytes(changedDigest);
        expect(await run(check: true), 1);
        expect(await output.readAsBytes(), changedCanonical);
        expect(await digest.readAsBytes(), changedDigest);
        expect(diagnostics.toString(), contains('modified: canonical output'));
        expect(diagnostics.toString(), contains('modified: SHA-256 output'));
        await digest.delete();
        expect(await run(check: true), 1);
        expect(await digest.exists(), isFalse);
        expect(await output.readAsBytes(), changedCanonical);
        expect(await input.readAsBytes(), utf8.encode(_source));
      },
    );

    test('changed source fails check without repairing outputs', () async {
      expect(await run(), 0);
      await input.writeAsString(
        _source.replaceFirst('"revision": 1', '"revision": 2'),
      );
      expect(await run(check: true), 1);
      expect(await output.readAsBytes(), utf8.encode(_canonical));
      expect(await digest.readAsBytes(), ascii.encode(_digest));
    });

    test(
      'invalid schema leaves existing outputs intact in both modes',
      () async {
        expect(await run(), 0);
        await input.writeAsString(
          _source.replaceFirst('"schema": 1', '"schema": 2'),
        );
        for (final check in <bool>[false, true]) {
          expect(await run(check: check), 1);
          expect(await output.readAsBytes(), utf8.encode(_canonical));
          expect(await digest.readAsBytes(), ascii.encode(_digest));
        }
      },
    );

    test(
      'refuses local and self-hosted generation and check before IO',
      () async {
        expect(await run(), 0);
        await input.delete();
        for (final environment in _refusedEnvironments) {
          for (final check in <bool>[false, true]) {
            expect(await run(check: check, environment: environment), 1);
            expect(await output.readAsBytes(), utf8.encode(_canonical));
            expect(await digest.readAsBytes(), ascii.encode(_digest));
          }
        }
        expect(diagnostics.toString(), contains('GitHub-hosted'));
        expect(diagnostics.toString(), isNot(contains('FileSystemException')));
        expect(
          await generator.runCapabilityGenerator(
            <String>[],
            environment: const <String, String>{},
            diagnostics: diagnostics,
          ),
          1,
        );
        expect(diagnostics.toString(), isNot(contains('Required argument')));
      },
    );

    test('missing input returns failure without creating outputs', () async {
      await input.delete();
      expect(await run(), 1);
      expect(await output.parent.exists(), isFalse);
      expect(diagnostics.toString(), contains('Capability generation failed'));
    });

    test(
      'rejects normalized file collisions before overwriting input',
      () async {
        for (final paths in <List<String>>[
          _arguments(input.path, input.path, digest.path),
          _arguments(input.path, output.path, input.path),
          _arguments(
            input.path,
            output.path,
            '${output.parent.path}/./capabilities.json',
          ),
        ]) {
          for (final check in <bool>[false, true]) {
            expect(
              await generator.runCapabilityGenerator(
                <String>[...paths, if (check) '--check'],
                environment: _hosted,
                diagnostics: diagnostics,
              ),
              1,
            );
            expect(await input.readAsBytes(), utf8.encode(_source));
            expect(await output.parent.exists(), isFalse);
          }
        }
        expect(diagnostics.toString(), contains('distinct files'));
      },
    );

    test('preflights both output types before changing either file', () async {
      expect(await run(), 0);
      final changedSource = _source.replaceFirst(
        '"revision": 1',
        '"revision": 2',
      );
      await input.writeAsString(changedSource);
      await digest.delete();
      await Directory(digest.path).create();
      for (final check in <bool>[false, true]) {
        expect(await run(check: check), 1);
        expect(await output.readAsBytes(), utf8.encode(_canonical));
        expect(await Directory(digest.path).exists(), isTrue);
        expect(await input.readAsString(), changedSource);
      }
      expect(diagnostics.toString(), contains('Unsafe capability file path'));
    });

    test('rejects a file parent before creating the other output', () async {
      final blocker = File('${directory.path}/blocker');
      await blocker.writeAsString('preserve');
      for (final check in <bool>[false, true]) {
        expect(
          await generator.runCapabilityGenerator(
            <String>[
              ..._arguments(input.path, output.path, '${blocker.path}/digest'),
              if (check) '--check',
            ],
            environment: _hosted,
            diagnostics: diagnostics,
          ),
          1,
        );
        expect(await output.parent.exists(), isFalse);
        expect(await blocker.readAsString(), 'preserve');
        expect(await input.readAsBytes(), utf8.encode(_source));
      }
    });

    test('rejects ancestor outputs even when neither exists', () async {
      final parent = '${directory.path}/new-output';
      final child = '$parent/capabilities.sha256';
      for (final paths in <List<String>>[
        _arguments(input.path, parent, child),
        _arguments(input.path, child, parent),
      ]) {
        for (final check in <bool>[false, true]) {
          expect(
            await generator.runCapabilityGenerator(
              <String>[...paths, if (check) '--check'],
              environment: _hosted,
              diagnostics: diagnostics,
            ),
            1,
          );
          expect(await Directory(parent).exists(), isFalse);
          expect(await File(parent).exists(), isFalse);
          expect(await input.readAsBytes(), utf8.encode(_source));
        }
      }
      expect(diagnostics.toString(), contains('ancestor relationship'));
    });

    test(
      'rejects symlink leaves and parents without changing targets',
      () async {
        expect(await run(), 0);
        final changedSource = _source.replaceFirst(
          '"revision": 1',
          '"revision": 2',
        );
        await input.writeAsString(changedSource);
        final targetDirectory = await Directory(
          '${directory.path}/target',
        ).create();
        final target = File('${targetDirectory.path}/existing');
        await target.writeAsString('preserve');
        final sourceLink = await Link(
          '${directory.path}/source-link',
        ).create(input.path);
        final targetLink = await Link(
          '${directory.path}/target-link',
        ).create(target.path);
        final danglingLink = await Link(
          '${directory.path}/dangling-link',
        ).create('${targetDirectory.path}/missing');
        final parentLink = await Link(
          '${directory.path}/parent-link',
        ).create(targetDirectory.path);
        for (final paths in <List<String>>[
          _arguments(sourceLink.path, output.path, digest.path),
          _arguments(input.path, targetLink.path, digest.path),
          _arguments(input.path, output.path, targetLink.path),
          _arguments(input.path, output.path, danglingLink.path),
          _arguments(
            input.path,
            output.path,
            '${parentLink.path}/nested/digest',
          ),
          _arguments(
            input.path,
            output.path,
            '${parentLink.path}/./new-digest',
          ),
          _arguments(
            input.path,
            output.path,
            '${parentLink.path}/../new-digest',
          ),
        ]) {
          for (final check in <bool>[false, true]) {
            expect(
              await generator.runCapabilityGenerator(
                <String>[...paths, if (check) '--check'],
                environment: _hosted,
                diagnostics: diagnostics,
              ),
              1,
            );
            expect(await output.readAsBytes(), utf8.encode(_canonical));
            expect(await digest.readAsBytes(), ascii.encode(_digest));
            expect(await target.readAsString(), 'preserve');
            expect(await input.readAsString(), changedSource);
            expect(
              await File('${targetDirectory.path}/missing').exists(),
              isFalse,
            );
            expect(
              await Directory('${targetDirectory.path}/nested').exists(),
              isFalse,
            );
            expect(
              await File('${targetDirectory.path}/new-digest').exists(),
              isFalse,
            );
            expect(
              await File('${directory.path}/new-digest').exists(),
              isFalse,
            );
          }
        }
        expect(diagnostics.toString(), contains('Unsafe capability file path'));
      },
    );
  });
}

const _refusedEnvironments = <Map<String, String>>[
  <String, String>{},
  <String, String>{'CI': 'true'},
  <String, String>{'GITHUB_ACTIONS': 'true'},
  <String, String>{'RUNNER_ENVIRONMENT': 'github-hosted'},
  <String, String>{
    'GITHUB_ACTIONS': 'true',
    'RUNNER_ENVIRONMENT': 'self-hosted',
  },
  <String, String>{
    'GITHUB_ACTIONS': 'false',
    'RUNNER_ENVIRONMENT': 'github-hosted',
  },
  <String, String>{
    'GITHUB_ACTIONS': 'TRUE',
    'RUNNER_ENVIRONMENT': 'github-hosted',
  },
  <String, String>{
    'GITHUB_ACTIONS': 'true',
    'RUNNER_ENVIRONMENT': 'github-hosted ',
  },
];

List<String> _arguments(String input, String output, String digest) => <String>[
  '--input',
  input,
  '--output',
  output,
  '--digest-output',
  digest,
];

String _withQueryModes(String? modes) =>
    '{"schema":1,"protocol":"qfli-toolchain/1","revision":1,'
    '"language":"cpp","languages":["cpp"],"platforms":{'
    '"android":{"actions":[{"action":"query","languages":["cpp"],'
    '"engine":"sqlite","mode":"project-engine","inputs":["source"],'
    '"outputs":["query-result"]${modes == null ? '' : ',"queryModes":$modes'}}],'
    '"commands":{},"delivery":"jsonl","presentation":"caller","nestedPath":false},'
    '"ohos":{"actions":[],"commands":{},"delivery":"none",'
    '"presentation":"receiver","nestedPath":false}}}';

String _atCanonicalLength(int length) {
  final base = _canonical.replaceFirst(
    '"languages":["cpp"]',
    '"languages":["cpp","x"]',
  );
  final extra = length - utf8.encode(base).length;
  if (extra < 0) throw ArgumentError.value(length, 'length');
  return base.replaceFirst(
    '"x"',
    '"${List<String>.filled(extra + 1, 'x').join()}"',
  );
}
