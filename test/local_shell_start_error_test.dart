import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';
import 'package:qfli_studio_core/terminal/shell/local_shell_io.dart';
import 'package:qfli_studio_core/terminal/shell/shell_backend.dart';

void main() {
  test(
    'shell start errors keep the executable and use the current locale',
    () async {
      var locale = const Locale('zh', 'CN');
      late String attemptedShell;
      final supervisor = ProcessSupervisor(
        processStarter:
            (
              executable,
              arguments, {
              workingDirectory,
              environment,
              includeParentEnvironment = true,
              runInShell = false,
              mode = ProcessStartMode.normal,
            }) async {
              attemptedShell = executable;
              throw ProcessException(executable, arguments, 'access denied');
            },
      );
      final backend = LocalShellBackend(
        workingDirectory: Directory.current.path,
        processSupervisor: supervisor,
        localeProvider: () => locale,
      );
      final output = <ShellChunk>[];
      final subscription = backend.output.listen(output.add);
      addTearDown(backend.shutdown);
      addTearDown(subscription.cancel);

      for (final (language, hint) in const [
        (Locale('zh', 'CN'), '可改用「沙盒终端」。'),
        (Locale('zh', 'TW'), '可改用「沙盒終端機」。'),
        (Locale('en'), 'Use the sandbox terminal instead.'),
      ]) {
        locale = language;
        output.clear();
        await backend.execute('external-tool');
        final reason = output.singleWhere(
          (row) => row.kind == OutputKind.stderr,
        );
        expect(reason.text, contains(attemptedShell));
        expect(reason.text, contains('access denied'));
        expect(
          output
              .where((row) => row.kind == OutputKind.system)
              .map((row) => row.text.trim()),
          contains(hint),
        );
      }
    },
  );
}
