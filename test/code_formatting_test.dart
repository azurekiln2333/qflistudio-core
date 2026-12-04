import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';

void main() {
  test('existing profile constructors leave the formatter absent', () {
    const profile = StudioProfile(
      id: 'default',
      appTitle: 'Default',
      templates: [],
    );
    expect(profile.codeFormatter, isNull);
  });

  test(
    'profile exports snapshot formatting with an immediate stop handle',
    () async {
      final formatter = _Formatter();
      final profile = StudioProfile(
        id: 'formatter',
        appTitle: 'Formatter',
        templates: const [],
        codeFormatter: formatter,
      );
      const snapshot = CodeDocumentSnapshot(
        path: '/project/data.json',
        text: '{"unsaved":"😀"}\r\n',
        revision: 7,
      );
      const request = CodeFormatRequest(
        projectPath: '/project',
        document: snapshot,
        timeout: Duration(seconds: 120),
      );
      final operation = profile.codeFormatter!.start(request);
      expect(operation, same(formatter.operation));
      expect(formatter.request, same(request));
      expect(formatter.request!.document, same(snapshot));
      expect(formatter.request!.document.text, '{"unsaved":"😀"}\r\n');
      expect(formatter.request!.document.revision, 7);
      expect(formatter.request!.timeout, const Duration(seconds: 120));

      var cleaned = false;
      unawaited(operation.done.then((_) => cleaned = true));
      final stop = await operation.cancel();
      expect(stop.confirmedStop, isFalse);
      expect(cleaned, isFalse, reason: 'a stop request is not a cleanup fence');
      formatter.operation.outcome.complete(
        const CodeFormatFailure(
          kind: CodeFormatFailureKind.cancelled,
          message: 'Cancellation requested',
        ),
      );
      final result = await operation.result;
      expect(result, isA<CodeFormatFailure>());
      expect(
        cleaned,
        isFalse,
        reason: 'a terminal result is not a cleanup fence',
      );
      formatter.operation.cleanup.complete();
      await operation.done;
      expect(cleaned, isTrue);
    },
  );
}

class _Formatter implements ProductCodeFormatter {
  final operation = _Operation();
  CodeFormatRequest? request;

  @override
  bool supportsFile(String path) => path.endsWith('.json');

  @override
  CodeFormatOperation start(CodeFormatRequest request) {
    this.request = request;
    return operation;
  }
}

class _Operation implements CodeFormatOperation {
  final outcome = Completer<CodeFormatResult>();
  final cleanup = Completer<void>();

  @override
  Future<CodeFormatResult> get result => outcome.future;

  @override
  Future<void> get done => cleanup.future;

  @override
  Future<CodeFormatStop> cancel() async => const CodeFormatStop(
    confirmedStop: false,
    message: 'Cancellation requested',
  );
}
