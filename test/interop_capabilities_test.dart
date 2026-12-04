import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_capabilities.dart';
import 'package:qfli_studio_core/interop/src/capability_canonical_json.dart';
import 'package:qfli_studio_core/interop/src/strict_json.dart';

void main() {
  group('strict reusable JSON parser', () {
    test(
      'preserves decoded member keys, order, and lexical number metadata',
      () {
        final parsed =
            parseStrictJson(
                  r'{"n":1e0,"small":-0,"text":"a\u0062","array":[true,null]}',
                )
                as StrictJsonObject;

        expect(parsed.members.map((member) => member.key), <String>[
          'n',
          'small',
          'text',
          'array',
        ]);
        final exponent = parsed['n']! as StrictJsonNumber;
        expect(exponent.lexeme, '1e0');
        expect(exponent.isIntegerToken, isFalse);
        final negativeZero = parsed['small']! as StrictJsonNumber;
        expect(negativeZero.lexeme, '-0');
        expect(negativeZero.isIntegerToken, isTrue);
        expect(negativeZero.integerValue, BigInt.zero);
        expect((parsed['text']! as StrictJsonString).value, 'ab');
        expect((parsed['array']! as StrictJsonArray).items, hasLength(2));
      },
    );

    test('rejects duplicate decoded keys, including escaped equivalents', () {
      expect(
        () => parseStrictJson(r'{"a":1,"\u0061":2}'),
        throwsFormatException,
      );
      expect(
        () => parseStrictJson(r'{"\\":1,"\u005c":2}'),
        throwsFormatException,
      );
      final backslashValue = parseStrictJson(r'{"s":"\\"}') as StrictJsonObject;
      expect((backslashValue['s']! as StrictJsonString).value.codeUnits, <int>[
        0x5c,
      ]);
    });

    test('accepts only JSON whitespace', () {
      expect(parseStrictJson(' \t\r\n [1, 2] '), isA<StrictJsonArray>());
      expect(() => parseStrictJson('\u000bnull'), throwsFormatException);
      expect(() => parseStrictJson('\u00a0null'), throwsFormatException);
    });

    test('rejects unpaired raw and escaped surrogates', () {
      expect(() => parseStrictJson(r'{"s":"\ud800"}'), throwsFormatException);
      expect(() => parseStrictJson(r'{"s":"\udc00"}'), throwsFormatException);
      expect(() => parseStrictJson('{"s":"\uD800"}'), throwsFormatException);
    });

    test('enforces nesting depth and complete JSON number grammar', () {
      expect(
        () => parseStrictJson('[[0]]', maxDepth: 1),
        throwsFormatException,
      );
      expect(parseStrictJson('[[0]]', maxDepth: 2), isA<StrictJsonArray>());
      for (final invalid in <String>[
        '01',
        '-01',
        '+1',
        '.1',
        '1.',
        '1e',
        '1e+',
        '--1',
      ]) {
        expect(
          () => parseStrictJson(invalid),
          throwsFormatException,
          reason: invalid,
        );
      }
      expect(
        (parseStrictJson('1.0') as StrictJsonNumber).isIntegerToken,
        isFalse,
      );
      expect(
        (parseStrictJson('1e0') as StrictJsonNumber).isIntegerToken,
        isFalse,
      );
    });

    test('rejects nested equivalent keys after escape decoding', () {
      for (final source in <String>[
        r'{"nested":{"a":1,"\u0061":2}}',
        r'{"nested":[{"\\":1,"\u005c":2}]}',
      ]) {
        expect(() => parseStrictJson(source), throwsFormatException);
      }
    });

    test('retains escaped NUL for request semantic validation', () {
      final parsed =
          parseStrictJson(r'{"entry":"a\u0000b"}') as StrictJsonObject;
      expect((parsed['entry']! as StrictJsonString).value.codeUnits, <int>[
        0x61,
        0,
        0x62,
      ]);
      expect(() => canonicalCapabilityJson(parsed), throwsFormatException);
    });

    test('strict byte entry rejects malformed UTF-8 and BOM', () {
      expect(
        () => parseStrictJsonBytes(<int>[0xC3, 0x28]),
        throwsFormatException,
      );
      expect(
        () => parseStrictJsonBytes(<int>[0xEF, 0xBB, 0xBF, 0x7B, 0x7D]),
        throwsFormatException,
      );
      expect(() => parseStrictJsonBytes(<int>[256]), throwsFormatException);
    });
  });

  group('amendment-3 canonical capability JSON', () {
    final vectors = <({String input, String canonical, int byteLength, String utf8Hex, String sha256})>[
      (
        input: r'{"s":"\"\\\/\b\t\n\f\r\u0001\u001f"}',
        canonical: r'{"s":"\"\\/\b\t\n\f\r\u0001\u001f"}',
        byteLength: 35,
        utf8Hex:
            '7b2273223a225c225c5c2f5c625c745c6e5c665c725c75303030315c7530303166227d',
        sha256:
            '56b4b7ebd1f5728c1b15db55fc5817aea601450711bb434a11a57c60af0f17d6',
      ),
      (
        input:
            r'{"s":"\u00e9\u4e2d\u0065\u0301\u2028\u2029\ud83d\ude00\u007f"}',
        canonical: '{"s":"é中é  😀\u007f"}',
        byteLength: 27,
        utf8Hex: '7b2273223a22c3a9e4b8ad65cc81e280a8e280a9f09f98807f227d',
        sha256:
            'ee5ca9709ee6f94566ac103a2c469f1223458cb9463d027e4a5ea39ba78ec106',
      ),
      (
        input: r'{"\ud800\udc00":"supplementary","\ue000":"bmp","a":"ascii"}',
        canonical: '{"a":"ascii","":"bmp","𐀀":"supplementary"}',
        byteLength: 48,
        utf8Hex:
            '7b2261223a226173636969222c22ee8080223a22626d70222c22f0908080223a22737570706c656d656e74617279227d',
        sha256:
            '144a1806534e5d25e81ad0b41219da80b94a75a737eb6b43658f489a26861d24',
      ),
      (
        input: r'{"z":[{"b":2,"a":1},"e\u0301","\u00e9"],"a":true}',
        canonical: '{"a":true,"z":[{"a":1,"b":2},"é","é"]}',
        byteLength: 41,
        utf8Hex:
            '7b2261223a747275652c227a223a5b7b2261223a312c2262223a327d2c2265cc81222c22c3a9225d7d',
        sha256:
            '37a073eae0b076a8b80773178f658e64709ce6d9bdf5c18bfef2d85889386ad8',
      ),
    ];

    for (final vector in vectors) {
      test(
        'matches ${vector.sha256.substring(0, 8)} vector bytes and digest',
        () {
          final parsed = parseStrictJson(vector.input);
          final actual = canonicalCapabilityJson(parsed);
          expect(actual, vector.canonical);
          final bytes = utf8.encode(actual);
          expect(bytes, hasLength(vector.byteLength));
          expect(
            bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
            vector.utf8Hex,
          );
          expect(crypto.sha256.convert(bytes).toString(), vector.sha256);
        },
      );
    }

    test('sorts supplementary keys by scalar value and preserves arrays', () {
      final parsed = parseStrictJson(
        r'{"\ue000":[2,1],"\ud800\udc00":[4,3],"a":[6,5]}',
      );
      expect(
        canonicalCapabilityJson(parsed),
        '{"a":[6,5],"":[2,1],"𐀀":[4,3]}',
      );
    });

    test('rejects NUL and decimal/exponent number spellings', () {
      for (final invalid in <String>[
        r'{"s":"\u0000"}',
        r'{"\u0000":"x"}',
        r'{"n":1.0}',
        r'{"n":1e0}',
      ]) {
        final parsed = parseStrictJson(invalid);
        expect(() => canonicalCapabilityJson(parsed), throwsFormatException);
      }
    });
  });

  group('ToolchainCapabilities', () {
    test('decodes a closed capability document with isolated profiles', () {
      final caps = ToolchainCapabilities.decode(utf8.encode(_validDocument()));
      expect(caps.schema, 1);
      expect(caps.protocol, 'qfli-toolchain/1');
      expect(caps.language, 'cpp');
      expect(caps.profile('android').delivery, 'none');
      expect(caps.profile('ohos').actions, isEmpty);
      expect(() => caps.profile('linux'), throwsArgumentError);
      expect(caps.sha256, crypto.sha256.convert(caps.canonicalUtf8).toString());
      final exposed = caps.canonicalUtf8;
      exposed[0] = 0;
      expect(caps.canonicalUtf8.first, 0x7b);
    });

    test('accepts every visible ASCII engine scalar', () {
      for (var scalar = 0x21; scalar <= 0x7e; scalar++) {
        final engine = String.fromCharCode(scalar);
        final decoded = ToolchainCapabilities.decode(
          utf8.encode(_documentWithEncodedEngine(jsonEncode(engine))),
        );
        expect(
          decoded.profile('android').actions.single.engine,
          engine,
          reason: 'U+${scalar.toRadixString(16).padLeft(4, '0')}',
        );
      }
    });

    test('counts decoded engine characters, not JSON escape spelling', () {
      final slash = String.fromCharCode(0x5c);
      for (final engine in <String>[
        List<String>.filled(64, '"').join(),
        List<String>.filled(64, slash).join(),
      ]) {
        final decoded = ToolchainCapabilities.decode(
          utf8.encode(_documentWithEncodedEngine(jsonEncode(engine))),
        );
        expect(decoded.profile('android').actions.single.engine, engine);
        expect(decoded.profile('android').actions.single.engine, hasLength(64));
      }

      final escapedBang = List<String>.filled(64, r'\u0021').join();
      final decoded = ToolchainCapabilities.decode(
        utf8.encode(_documentWithEncodedEngine('"$escapedBang"')),
      );
      expect(decoded.profile('android').actions.single.engine, '!' * 64);
      final literal = ToolchainCapabilities.decode(
        utf8.encode(_documentWithEngine('!' * 64)),
      );
      expect(decoded.canonicalUtf8, literal.canonicalUtf8);
    });

    test(
      'compares decoded engine identities and preserves canonical escaping',
      () {
        final escapedBang = ToolchainCapabilities.decode(
          utf8.encode(_documentWithEncodedEngine(r'"\u0021"')),
        );
        final literalBang = ToolchainCapabilities.decode(
          utf8.encode(_documentWithEngine('!')),
        );
        expect(escapedBang.profile('android').actions.single.engine, '!');
        expect(escapedBang.canonicalUtf8, literalBang.canonicalUtf8);

        final slashForms = <String>[
          _documentWithEncodedEngine('"/"'),
          _documentWithEncodedEngine(r'"\/"'),
          _documentWithEncodedEngine(r'"\u002f"'),
        ];
        final canonicalSlash = ToolchainCapabilities.decode(
          utf8.encode(slashForms.first),
        ).canonicalUtf8;
        for (final source in slashForms.skip(1)) {
          final decoded = ToolchainCapabilities.decode(utf8.encode(source));
          expect(decoded.profile('android').actions.single.engine, '/');
          expect(decoded.canonicalUtf8, canonicalSlash);
        }

        final punctuation = String.fromCharCodes(<int>[0x2f, 0x22, 0x5c]);
        final canonical = utf8.decode(
          ToolchainCapabilities.decode(
            utf8.encode(_documentWithEngine(punctuation)),
          ).canonicalUtf8,
        );
        expect(canonical, contains(r'"engine":"/\"\\",'));
      },
    );

    test(
      'rejects the whole engine token for controls, newline, non-ASCII and wrong types',
      () {
        final invalidTokens = <String>[
          '',
          ' ',
          ' sqlite',
          'sqlite ',
          'sqlite\n',
          'sqlite\r',
          'sqlite\u007f',
          'é',
          '中',
          '!' * 65,
          for (var control = 0; control <= 0x1f; control++)
            'ok${String.fromCharCode(control)}',
        ];
        for (final engine in invalidTokens) {
          expect(
            () => ToolchainCapabilities.decode(
              utf8.encode(_documentWithEngine(engine)),
            ),
            throwsFormatException,
            reason: 'engine code units ${engine.codeUnits}',
          );
        }
        for (final invalidEncodedEngine in <String>[
          r'"sqlite\n"',
          r'"sqlite\r"',
          r'"sqlite\t"',
          r'"sqlite\u007f"',
        ]) {
          expect(
            () => ToolchainCapabilities.decode(
              utf8.encode(_documentWithEncodedEngine(invalidEncodedEngine)),
            ),
            throwsFormatException,
            reason: invalidEncodedEngine,
          );
        }
        for (final nonString in <String>['null', '1', 'true', '[]', '{}']) {
          expect(
            () => ToolchainCapabilities.decode(
              utf8.encode(_documentWithEncodedEngine(nonString)),
            ),
            throwsFormatException,
            reason: nonString,
          );
        }
      },
    );

    test('rejects duplicate nested keys and unknown fields wholesale', () {
      final duplicate = _validDocument().replaceFirst(
        '"nestedPath":false',
        '"nestedPath":false,"nestedPath":false',
      );
      expect(
        () => ToolchainCapabilities.decode(utf8.encode(duplicate)),
        throwsFormatException,
      );
      final unknown = _validDocument().replaceFirst(
        '"nestedPath":false',
        '"nestedPath":false,"support":true',
      );
      expect(
        () => ToolchainCapabilities.decode(utf8.encode(unknown)),
        throwsFormatException,
      );
    });

    test('requires lexical integer tokens for schema and revision', () {
      for (final replacement in <String>['1.0', '1e0']) {
        final invalid = _validDocument().replaceFirst(
          '"revision":1',
          '"revision":$replacement',
        );
        expect(
          () => ToolchainCapabilities.decode(utf8.encode(invalid)),
          throwsFormatException,
        );
      }
    });

    test('rejects a non-canonical platform set and float in nested values', () {
      final missingPlatform = _validDocument().replaceFirst(
        ',"ohos":{"actions":[],"commands":{},"delivery":"none","presentation":"receiver","nestedPath":false}',
        '',
      );
      expect(
        () => ToolchainCapabilities.decode(utf8.encode(missingPlatform)),
        throwsFormatException,
      );
      final floatNested = _validDocument().replaceFirst(
        '"actions":[]',
        '"actions":[{"action":"run","languages":["cpp"],"engine":"e","mode":"vm","inputs":["source"],"outputs":[],"nested":1.0}]',
      );
      expect(
        () => ToolchainCapabilities.decode(utf8.encode(floatNested)),
        throwsFormatException,
      );
    });

    test('validates action schema, queryModes, commands, and platform delivery', () {
      final validQuery = _documentWithAndroidActions('''
        {"action":"query","languages":["cpp"],"engine":"sqlite","mode":"project-engine","inputs":["source"],"outputs":["query-result"],"queryModes":["statement","script"]}
      ''', androidDelivery: 'jsonl');
      final query = ToolchainCapabilities.decode(
        utf8.encode(validQuery),
      ).profile('android').actions.single;
      expect(query.queryModes, <String>['statement', 'script']);
      final queryModes = query.queryModes!;
      expect(() => queryModes.add('other'), throwsUnsupportedError);
      final reversedQuery = validQuery.replaceFirst(
        '["statement","script"]',
        '["script","statement"]',
      );
      expect(
        ToolchainCapabilities.decode(
          utf8.encode(reversedQuery),
        ).profile('android').actions.single.queryModes,
        <String>['script', 'statement'],
      );

      for (final invalidAction in <String>[
        '''{"action":"query","languages":["cpp"],"engine":"sqlite","mode":"project-engine","inputs":["source"],"outputs":[]}''',
        '''{"action":"query","languages":["cpp"],"engine":"sqlite","mode":"project-engine","inputs":["source"],"outputs":[],"queryModes":[]}''',
        '''{"action":"query","languages":["cpp"],"engine":"sqlite","mode":"project-engine","inputs":["source"],"outputs":[],"queryModes":["statement","statement"]}''',
        '''{"action":"query","languages":["cpp"],"engine":"sqlite","mode":"project-engine","inputs":["source"],"outputs":[],"queryModes":["unknown"]}''',
        '''{"action":"query","languages":["cpp"],"engine":"sqlite","mode":"project-engine","inputs":["source"],"outputs":[],"queryModes":"statement"}''',
        '''{"action":"run","languages":["cpp"],"engine":"runtime","mode":"vm","inputs":["source"],"outputs":[],"queryModes":["statement"]}''',
        '''{"action":"analyze","languages":["cpp"],"engine":"runtime","mode":"diagnostics","inputs":["source"],"outputs":[]}''',
      ]) {
        expect(
          () => ToolchainCapabilities.decode(
            utf8.encode(
              _documentWithAndroidActions(
                invalidAction,
                androidDelivery: 'jsonl',
              ),
            ),
          ),
          throwsFormatException,
        );
      }

      final validCommandDocument = _documentWithAndroidActions(
        '''{"action":"run","languages":["cpp"],"engine":"runtime","mode":"vm","inputs":["source"],"outputs":[],"commands":["cpp"]}''',
        androidCommands: '"cpp":{"file":"libqfli_cpp.so","kind":"pie"}',
        androidDelivery: 'jsonl',
      );
      final profile = ToolchainCapabilities.decode(
        utf8.encode(validCommandDocument),
      ).profile('android');
      expect(profile.commands['cpp']!.file, 'libqfli_cpp.so');
      expect(profile.commands['cpp']!.kind, ToolchainCommandKind.pie);
      expect(() => profile.commands.clear(), throwsUnsupportedError);
    });

    test(
      'enforces canonical UTF-8 size at exactly 16 KiB and one byte over',
      () {
        final exact = _documentAtCanonicalLength(16 * 1024);
        expect(
          ToolchainCapabilities.decode(utf8.encode(exact)).canonicalUtf8,
          hasLength(16 * 1024),
        );
        final over = _documentAtCanonicalLength(16 * 1024 + 1);
        expect(
          () => ToolchainCapabilities.decode(utf8.encode(over)),
          throwsFormatException,
        );
      },
    );

    test(
      'rejects malformed UTF-8, BOM, NUL and invalid Unicode as whole docs',
      () {
        expect(
          () => ToolchainCapabilities.decode(<int>[0xC3, 0x28]),
          throwsFormatException,
        );
        expect(
          () => ToolchainCapabilities.decode(<int>[
            0xEF,
            0xBB,
            0xBF,
            ...utf8.encode(_validDocument()),
          ]),
          throwsFormatException,
        );
        for (final invalid in <String>[
          _validDocument().replaceFirst(
            '"language":"cpp"',
            r'"language":"c\u0000pp"',
          ),
          _validDocument().replaceFirst(
            '"language":"cpp"',
            r'"language":"c\ud800"',
          ),
        ]) {
          expect(
            () => ToolchainCapabilities.decode(utf8.encode(invalid)),
            throwsFormatException,
          );
        }
      },
    );
  });
}

String _validDocument() => '''
{"schema":1,"protocol":"qfli-toolchain/1","revision":1,"language":"cpp","languages":["cpp"],"platforms":{"android":{"actions":[],"commands":{},"delivery":"none","presentation":"caller","nestedPath":false},"ohos":{"actions":[],"commands":{},"delivery":"none","presentation":"receiver","nestedPath":false}}}
''';

String _documentWithAndroidActions(
  String actions, {
  String androidCommands = '',
  String androidDelivery = 'none',
}) =>
    '''
{"schema":1,"protocol":"qfli-toolchain/1","revision":1,"language":"cpp","languages":["cpp"],"platforms":{"android":{"actions":[$actions],"commands":{$androidCommands},"delivery":"$androidDelivery","presentation":"caller","nestedPath":false},"ohos":{"actions":[],"commands":{},"delivery":"none","presentation":"receiver","nestedPath":false}}}
''';

String _documentWithEncodedEngine(String encodedEngine) =>
    '''
{"schema":1,"protocol":"qfli-toolchain/1","revision":1,"language":"cpp","languages":["cpp"],"platforms":{"android":{"actions":[{"action":"run","languages":["cpp"],"engine":$encodedEngine,"mode":"vm","inputs":["source"],"outputs":[]}],"commands":{},"delivery":"jsonl","presentation":"caller","nestedPath":false},"ohos":{"actions":[],"commands":{},"delivery":"none","presentation":"receiver","nestedPath":false}}}
''';

String _documentWithEngine(String engine) =>
    _documentWithEncodedEngine(jsonEncode(engine));

String _documentAtCanonicalLength(int targetLength) {
  final root = <String, Object?>{
    'schema': 1,
    'protocol': 'qfli-toolchain/1',
    'revision': 1,
    'language': 'cpp',
    'languages': <String>['cpp', 'x'],
    'platforms': <String, Object?>{
      'android': <String, Object?>{
        'actions': <Object?>[],
        'commands': <String, Object?>{},
        'delivery': 'none',
        'presentation': 'caller',
        'nestedPath': false,
      },
      'ohos': <String, Object?>{
        'actions': <Object?>[],
        'commands': <String, Object?>{},
        'delivery': 'none',
        'presentation': 'receiver',
        'nestedPath': false,
      },
    },
  };
  final extra =
      targetLength -
      canonicalCapabilityJsonUtf8(parseStrictJson(jsonEncode(root))).length;
  if (extra < 0) throw StateError('Target is below fixture base size');
  root['languages'] = <String>[
    'cpp',
    List<String>.filled(1 + extra, 'x').join(),
  ];
  final source = jsonEncode(root);
  final actual = canonicalCapabilityJsonUtf8(parseStrictJson(source)).length;
  if (actual != targetLength)
    throw StateError('Fixture length mismatch: $actual');
  return source;
}
