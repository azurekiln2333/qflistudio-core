import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_capabilities.dart';
import 'package:qfli_studio_core/interop/toolchain_commands.dart';
import 'package:qfli_studio_core/interop/toolchain_protocol.dart';

void main() {
  group('ToolchainCommandRegistry', () {
    late ToolchainCommandRegistry registry;

    setUp(() {
      registry = ToolchainCommandRegistry(
        builtinCommands: const <String>{'cd', 'ls', 'clear'},
      );
    });

    test('builtins take precedence over advertised external names', () {
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[
        _snapshot('com.azurekiln.qfli.dart.toolchain', {
          'ls': _pie('libqfli_ls.so'),
        }),
      ]);

      final result = registry.resolve(const <String>['ls', '-la']);

      expect(result.kind, ToolchainCommandResolutionKind.builtin);
      expect(result.argv, <String>['ls', '-la']);
      expect(result.executablePath, isNull);
      expect(result.lease, isNull);
    });

    test('resolves a declared selected-ABI PIE with the same lease', () {
      final snapshot = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart': _pie('libqfli_dart.so'),
      });
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[snapshot]);

      final result = registry.resolve(const <String>[
        'dart',
        'run',
        'a file.dart',
      ]);

      expect(result.kind, ToolchainCommandResolutionKind.external);
      expect(result.executablePath, '/data/app/lib/arm64-v8a/libqfli_dart.so');
      expect(result.lease, snapshot.lease);
      expect(result.argv, <String>['dart', 'run', 'a file.dart']);
    });

    test('passes arguments literally without shell expansion', () {
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[
        _snapshot('com.azurekiln.qfli.dart.toolchain', {
          'dart': _pie('libqfli_dart.so'),
        }),
      ]);
      final original = <String>[
        'dart',
        r'$HOME/*',
        'two words',
        'a;b',
        r'$(id)',
      ];

      final result = registry.resolve(original);
      original[1] = 'mutated';

      expect(result.argv, <String>[
        'dart',
        r'$HOME/*',
        'two words',
        'a;b',
        r'$(id)',
      ]);
      expect(result.argv, isNot(same(original)));
    });

    test('reports unsupported for absent and invalid public names', () {
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[]);

      expect(
        registry.resolve(const <String>['python']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
      expect(
        registry.resolve(const <String>['../python']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
      expect(
        registry.resolve(const <String>['dart run a.dart']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
    });

    test('aliases share a PIE without replacing the public argv0', () {
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[
        _snapshot(
          'com.azurekiln.qfli.cpp.toolchain',
          {'cc': _pie('libqfli_cc.so'), 'c++': _pie('libqfli_cc.so')},
          nativeFiles: const <ToolchainCommandNativeFile>[
            ToolchainCommandNativeFile(
              file: 'libqfli_cc.so',
              abi: 'arm64-v8a',
              kind: 'pie',
            ),
          ],
        ),
      ]);

      final c = registry.resolve(const <String>['cc', 'a.c']);
      final cpp = registry.resolve(const <String>['c++', 'a.cpp']);
      expect(c.executablePath, cpp.executablePath);
      expect(c.argv.first, 'cc');
      expect(cpp.argv.first, 'c++');
    });

    test('duplicate public names conflict without first-found resolution', () {
      final first = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'shared': _pie('libqfli_one.so'),
      });
      final second = _snapshot('com.azurekiln.qfli.go.toolchain', {
        'shared': _pie('libqfli_two.so'),
      });
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[first, second]);

      final result = registry.resolve(const <String>['shared', 'arg']);

      expect(result.kind, ToolchainCommandResolutionKind.conflict);
      expect(result.executablePath, isNull);
      expect(result.lease, isNull);
      expect(result.conflictingPackages, <String>[
        'com.azurekiln.qfli.dart.toolchain',
        'com.azurekiln.qfli.go.toolchain',
      ]);
      expect(registry.conflictingNames, contains('shared'));
    });

    test('removing one conflicted snapshot restores the remaining command', () {
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[
        _snapshot('com.azurekiln.qfli.dart.toolchain', {
          'shared': _pie('libqfli_one.so'),
        }),
        _snapshot('com.azurekiln.qfli.go.toolchain', {
          'shared': _pie('libqfli_two.so'),
        }),
      ]);

      registry.removeSnapshot('com.azurekiln.qfli.go.toolchain');

      final result = registry.resolve(const <String>['shared']);
      expect(result.kind, ToolchainCommandResolutionKind.external);
      expect(result.executablePath, '/data/app/lib/arm64-v8a/libqfli_one.so');
      expect(registry.conflictingNames, isEmpty);
    });

    test('update atomically replaces old mappings and lease', () {
      final old = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart': _pie('libqfli_old.so'),
      }, version: '1');
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[old]);
      final updated = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart2': _pie('libqfli_new.so'),
      }, version: '2');

      registry.updateSnapshot(updated);

      expect(
        registry.resolve(const <String>['dart']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
      final result = registry.resolve(const <String>['dart2']);
      expect(result.kind, ToolchainCommandResolutionKind.external);
      expect(result.executablePath, '/data/app/lib/arm64-v8a/libqfli_new.so');
      expect(result.lease, updated.lease);
    });

    test('invalid replacement leaves the previous snapshot intact', () {
      final current = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart': _pie('libqfli_dart.so'),
      });
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[current]);
      final invalid = _snapshot(
        'com.azurekiln.qfli.go.toolchain',
        {'go': _pie('libqfli_missing.so')},
        nativeFiles: const <ToolchainCommandNativeFile>[],
      );

      expect(
        () => registry.replaceSnapshots(<ToolchainCommandSnapshot>[invalid]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
      final result = registry.resolve(const <String>['dart']);
      expect(result.kind, ToolchainCommandResolutionKind.external);
      expect(result.lease, current.lease);
    });

    test(
      'invalid package update cannot partially change the current state',
      () {
        final current = _snapshot('com.azurekiln.qfli.dart.toolchain', {
          'dart': _pie('libqfli_dart.so'),
        });
        registry.replaceSnapshots(<ToolchainCommandSnapshot>[current]);
        final invalid = _snapshot(
          current.lease.packageName,
          {'replacement': _pie('libqfli_new.so')},
          version: '2',
          nativeKind: 'data',
        );

        expect(
          () => registry.updateSnapshot(invalid),
          throwsA(isA<ToolchainCommandSnapshotException>()),
        );
        expect(registry.resolve(const <String>['dart']).lease, current.lease);
        expect(
          registry.resolve(const <String>['replacement']).kind,
          ToolchainCommandResolutionKind.unsupported,
        );
      },
    );

    test('full replacement and final removal leave no stale commands', () {
      registry.replaceSnapshots(<ToolchainCommandSnapshot>[
        _snapshot('com.azurekiln.qfli.dart.toolchain', {
          'dart': _pie('libqfli_dart.so'),
        }),
      ]);
      final replacement = _snapshot('com.azurekiln.qfli.go.toolchain', {
        'go': _pie('libqfli_go.so'),
      });

      registry.replaceSnapshots(<ToolchainCommandSnapshot>[replacement]);
      expect(
        registry.resolve(const <String>['dart']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
      expect(registry.resolve(const <String>['go']).lease, replacement.lease);
      registry.removeSnapshot(replacement.lease.packageName);
      expect(
        registry.resolve(const <String>['go']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
      registry.removeSnapshot(replacement.lease.packageName);
      expect(registry.conflictingNames, isEmpty);
    });

    test('accepts an empty command map for an installed profile', () {
      final snapshot = _snapshot('com.azurekiln.qfli.dart.toolchain', const {});

      registry.replaceSnapshots(<ToolchainCommandSnapshot>[snapshot]);

      expect(registry.conflictingNames, isEmpty);
      expect(
        registry.resolve(const <String>['dart']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
    });

    test('rejects command mappings without a selected-ABI PIE', () {
      final wrongKind = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart': _pie('libqfli_dart.so'),
      }, nativeKind: 'shared');
      final wrongAbi = _snapshot('com.azurekiln.qfli.go.toolchain', {
        'go': _pie('libqfli_go.so'),
      }, inventoryAbi: 'x86_64');

      expect(
        () => registry.replaceSnapshots(<ToolchainCommandSnapshot>[wrongKind]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
      expect(
        () => registry.replaceSnapshots(<ToolchainCommandSnapshot>[wrongAbi]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
      expect(
        registry.resolve(const <String>['dart']).kind,
        ToolchainCommandResolutionKind.unsupported,
      );
    });

    test('rejects invalid command names and path-like native files', () {
      final invalidName = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        '../dart': _pie('libqfli_dart.so'),
      });
      final invalidFile = _snapshot('com.azurekiln.qfli.go.toolchain', {
        'go': _pie('../libqfli_go.so'),
      });

      expect(
        () =>
            registry.replaceSnapshots(<ToolchainCommandSnapshot>[invalidName]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
      expect(
        () =>
            registry.replaceSnapshots(<ToolchainCommandSnapshot>[invalidFile]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
    });

    test('rejects malformed native roots and duplicate package snapshots', () {
      final malformedRoot = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart': _pie('libqfli_dart.so'),
      }, nativeDirectory: '/data/app/../lib');
      final valid = _snapshot('com.azurekiln.qfli.dart.toolchain', {
        'dart': _pie('libqfli_dart.so'),
      });

      expect(
        () => registry.replaceSnapshots(<ToolchainCommandSnapshot>[
          malformedRoot,
        ]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
      expect(
        () =>
            registry.replaceSnapshots(<ToolchainCommandSnapshot>[valid, valid]),
        throwsA(isA<ToolchainCommandSnapshotException>()),
      );
    });

    test(
      'rejects empty argv and NUL-bearing arguments without launch data',
      () {
        registry.replaceSnapshots(<ToolchainCommandSnapshot>[
          _snapshot('com.azurekiln.qfli.dart.toolchain', {
            'dart': _pie('libqfli_dart.so'),
          }),
        ]);

        expect(
          registry.resolve(const <String>[]).kind,
          ToolchainCommandResolutionKind.invalidInvocation,
        );
        expect(
          registry.resolve(const <String>['dart', 'a\u0000b']).kind,
          ToolchainCommandResolutionKind.invalidInvocation,
        );
      },
    );
  });
}

ToolchainCommand _pie(String file) =>
    ToolchainCommand(file: file, kind: ToolchainCommandKind.pie);

ToolchainCommandSnapshot _snapshot(
  String packageName,
  Map<String, ToolchainCommand> commands, {
  String version = '1',
  String abi = 'arm64-v8a',
  String nativeDirectory = '/data/app/lib/arm64-v8a',
  String nativeKind = 'pie',
  String? inventoryAbi,
  List<ToolchainCommandNativeFile>? nativeFiles,
}) {
  return ToolchainCommandSnapshot(
    lease: ToolchainLease(
      packageName: packageName,
      longVersionCode: version,
      abi: abi,
      manifestSha256: 'a' * 64,
    ),
    nativeLibraryDirectory: nativeDirectory,
    commands: commands,
    nativeFiles:
        nativeFiles ??
        <ToolchainCommandNativeFile>[
          for (final command in commands.values)
            ToolchainCommandNativeFile(
              file: command.file,
              abi: inventoryAbi ?? abi,
              kind: nativeKind,
            ),
        ],
  );
}
