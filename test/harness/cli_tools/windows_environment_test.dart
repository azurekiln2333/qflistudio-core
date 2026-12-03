@Timeout(Duration(seconds: 20))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/windows_environment.dart';

void main() {
  group('expandWindowsVariables', () {
    test('expands known variables case-insensitively', () {
      final diagnostics = <String>[];
      final expanded = expandWindowsVariables(
        r'%SystemRoot%\System32;%LOCALAPPDATA%\npm',
        <String, String>{
          'SYSTEMROOT': r'C:\Windows',
          'LOCALAPPDATA': r'C:\Users\dev\AppData\Local',
        },
        diagnostics: diagnostics,
      );
      expect(expanded, r'C:\Windows\System32;C:\Users\dev\AppData\Local\npm');
      expect(diagnostics, isEmpty);
    });

    test('leaves unknown variables untouched', () {
      expect(
        expandWindowsVariables(r'%NOPE%\bin', <String, String>{}),
        r'%NOPE%\bin',
      );
    });

    test('resolves nested definitions within the pass limit', () {
      expect(
        expandWindowsVariables(r'%A%', <String, String>{
          'A': r'%B%\x',
          'B': 'y',
        }),
        r'y\x',
      );
    });

    test('stops on self-referencing definition without looping', () {
      expect(
        expandWindowsVariables(r'%LOOP%', <String, String>{'LOOP': r'%LOOP%'}),
        r'%LOOP%',
      );
    });

    test('truncates absurdly long results and reports it', () {
      final diagnostics = <String>[];
      final expanded = expandWindowsVariables(
        r'%BIG%',
        <String, String>{'BIG': 'x' * 2048},
        diagnostics: diagnostics,
        maxLength: 1000,
      );
      expect(expanded.length, 1000);
      expect(diagnostics, contains('environment_expansion_too_long'));
    });
  });

  group('CliRuntimeEnvironment.fromWindowsRegistry', () {
    test('merges Machine then User PATH and expands per-logon values', () {
      final environment = CliRuntimeEnvironment.fromWindowsRegistry(
        inherited: <String, String>{'PATH': r'C:\stale'},
        machineValues: <String, String>{
          'path': r'%SystemRoot%\System32;C:\Program Files\nodejs',
          'PathExt': '.COM;.EXE;.BAT;.CMD',
        },
        userValues: <String, String>{
          'PATH': r'C:\Users\dev\AppData\Roaming\npm;%JAVA_HOME%\bin',
        },
        volatileValues: <String, String>{
          'SystemRoot': r'C:\Windows',
          'JAVA_HOME': r'C:\Program Files\Java\jdk-21',
        },
      );

      expect(environment.isWindows, isTrue);
      expect(environment.pathDirectories, <String>[
        r'C:\Windows\System32',
        r'C:\Program Files\nodejs',
        r'C:\Users\dev\AppData\Roaming\npm',
        r'C:\Program Files\Java\jdk-21\bin',
      ]);
      expect(environment.pathExtensions, <String>[
        '.COM',
        '.EXE',
        '.BAT',
        '.CMD',
      ]);
      expect(environment.variable('PathExt'), '.COM;.EXE;.BAT;.CMD');
      expect(environment.environment['PATH'], isNot(contains('C:\\stale')));
    });

    test('falls back to inherited PATH when both scopes are unreadable', () {
      final environment = CliRuntimeEnvironment.fromWindowsRegistry(
        inherited: <String, String>{'PATH': r'C:\fallback', 'PATHEXT': '.EXE'},
        machineValues: null,
        userValues: null,
        volatileValues: null,
      );

      expect(environment.pathDirectories, <String>[r'C:\fallback']);
      expect(environment.pathExtensions, <String>['.EXE']);
      expect(environment.diagnostics, contains('registry_path_unavailable'));
      expect(environment.diagnostics, contains('registry_pathext_unavailable'));
    });

    test('falls back per field when only one scope is readable', () {
      final environment = CliRuntimeEnvironment.fromWindowsRegistry(
        inherited: <String, String>{
          'PATH': r'C:\inherited',
          'PATHEXT': '.COM;.EXE',
        },
        machineValues: null,
        userValues: <String, String>{'Path': r'C:\users'},
        volatileValues: null,
      );

      expect(environment.pathDirectories, <String>[r'C:\users']);
      expect(environment.pathExtensions, <String>['.COM', '.EXE']);
    });

    test(
      'hands the child one PATH and one PATHEXT in any inherited casing',
      () {
        final environment = CliRuntimeEnvironment.fromWindowsRegistry(
          inherited: <String, String>{
            'Path': r'C:\stale',
            'PATH': r'C:\staler',
            'PathExt': '.OLD',
            'PATHEXT': '.OLDER',
            'HOME': '/home/dev',
          },
          machineValues: <String, String>{
            'Path': r'C:\merged',
            'PATHEXT': '.EXE',
          },
          userValues: <String, String>{},
          volatileValues: null,
        );

        final pathKeys = <String>[
          for (final key in environment.environment.keys)
            if (key.toUpperCase() == 'PATH') key,
        ];
        final pathExtKeys = <String>[
          for (final key in environment.environment.keys)
            if (key.toUpperCase() == 'PATHEXT') key,
        ];
        expect(pathKeys, <String>['PATH']);
        expect(pathExtKeys, <String>['PATHEXT']);
        expect(environment.environment['PATH'], r'C:\merged');
        expect(environment.environment['PATHEXT'], '.EXE');
        // 其余继承变量原样保留。
        expect(environment.environment['HOME'], '/home/dev');
      },
    );

    test('deduplicates PATH entries case-insensitively and strips quotes', () {
      final environment = CliRuntimeEnvironment.fromWindowsRegistry(
        inherited: <String, String>{},
        machineValues: <String, String>{
          'PATH': r'C:\Tools;"C:\Program Files\x";c:\tools',
        },
        userValues: <String, String>{},
        volatileValues: null,
      );

      expect(environment.pathDirectories, <String>[
        r'C:\Tools',
        r'C:\Program Files\x',
      ]);
    });

    test('keeps PATHEXT declaration order', () {
      final environment = CliRuntimeEnvironment.fromWindowsRegistry(
        inherited: <String, String>{},
        machineValues: <String, String>{'PATHEXT': '.CMD;.EXE;.BAT'},
        userValues: <String, String>{'PATHEXT': '.EXE;.PS1'},
        volatileValues: null,
      );

      expect(environment.pathExtensions, <String>[
        '.CMD',
        '.EXE',
        '.BAT',
        '.PS1',
      ]);
    });
  });

  group('CliRuntimeEnvironment.inherited', () {
    test('POSIX split uses colon', () {
      final environment = CliRuntimeEnvironment.inherited(<String, String>{
        'PATH': '/usr/bin:/opt/bin:/usr/bin',
        'HOME': '/home/dev',
      }, isWindows: false);

      expect(environment.pathDirectories, <String>['/usr/bin', '/opt/bin']);
      expect(environment.pathExtensions, isEmpty);
    });

    test('Windows default PATHEXT applies when unset', () {
      final environment = CliRuntimeEnvironment.inherited(<String, String>{
        'PATH': r'C:\bin',
      }, isWindows: true);

      expect(environment.pathExtensions, <String>[
        '.COM',
        '.EXE',
        '.BAT',
        '.CMD',
      ]);
    });
  });

  group('RegQueryWindowsRegistryReader.parseQueryOutput', () {
    test('parses string values and ignores non-string types', () {
      const output = '''
\r
HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Environment
    Path    REG_EXPAND_SZ    %SystemRoot%\\System32
    PATHEXT    REG_SZ    .COM;.EXE
    Number    REG_DWORD    0x1
    Empty    REG_SZ    
''';

      final values = RegQueryWindowsRegistryReader.parseQueryOutput(output);
      expect(values['Path'], r'%SystemRoot%\System32');
      expect(values['PATHEXT'], '.COM;.EXE');
      expect(values.containsKey('Number'), isFalse);
      expect(values['Empty'], '');
    });

    test('ignores key header lines and garbage', () {
      final values = RegQueryWindowsRegistryReader.parseQueryOutput(
        'HKEY_CURRENT_USER\\Environment\nnot a value line\n',
      );
      expect(values, isEmpty);
    });
  });

  group('ProcessCliEnvironmentSource', () {
    test('falls back to inherited values when registry read throws', () async {
      final source = ProcessCliEnvironmentSource(
        inherited: <String, String>{'PATH': r'C:\inherited', 'PATHEXT': '.EXE'},
        isWindows: true,
        registry: _ThrowingRegistry(),
      );

      final environment = await source.read();
      expect(environment.pathDirectories, <String>[r'C:\inherited']);
      expect(environment.pathExtensions, <String>['.EXE']);
      expect(
        environment.diagnostics,
        contains('machine_environment_unreadable'),
      );
      expect(environment.diagnostics, contains('user_environment_unreadable'));
    });

    test('reads volatile logon values for expansion', () async {
      final source = ProcessCliEnvironmentSource(
        inherited: <String, String>{},
        isWindows: true,
        registry: _FakeRegistry(<String, Map<String, String>>{
          kMachineEnvironmentKey: <String, String>{
            'Path': r'%SystemRoot%\System32',
          },
          kUserEnvironmentKey: <String, String>{'PATH': r'%USERPROFILE%\.bin'},
          kVolatileEnvironmentKey: <String, String>{
            'SystemRoot': r'C:\Windows',
            'USERPROFILE': r'C:\Users\dev',
          },
        }),
      );

      final environment = await source.read();
      expect(environment.pathDirectories, <String>[
        r'C:\Windows\System32',
        r'C:\Users\dev\.bin',
      ]);
    });
  });
}

class _ThrowingRegistry implements WindowsRegistryReader {
  @override
  Future<String?> readValue({
    required String keyPath,
    required String valueName,
  }) async => throw StateError('registry unavailable');

  @override
  Future<Map<String, String>> readValues({required String keyPath}) async =>
      throw StateError('registry unavailable');
}

class _FakeRegistry implements WindowsRegistryReader {
  _FakeRegistry(this.values);

  final Map<String, Map<String, String>> values;

  @override
  Future<String?> readValue({
    required String keyPath,
    required String valueName,
  }) async => values[keyPath]?[valueName];

  @override
  Future<Map<String, String>> readValues({required String keyPath}) async =>
      values[keyPath] ?? const <String, String>{};
}
