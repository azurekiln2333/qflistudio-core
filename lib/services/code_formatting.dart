import 'code_analysis.dart';

/// Product-owned formatting of captured, unsaved source. Providers never write
/// the source file or fall back to running user code or a network service.
abstract interface class ProductCodeFormatter {
  /// Pure applicability check on a normalized absolute path. No I/O or work is
  /// started here; the editor rechecks applicability on explicit invocation.
  bool supportsFile(String path);

  /// Returns a cancellation handle before asynchronous preparation or launch.
  /// A throw must leave no work requiring cancellation or later cleanup.
  CodeFormatOperation start(CodeFormatRequest request);
}

/// Immutable input to one operation. Paths are normalized absolute editor
/// identities, not permission to reread source from disk. Format [document]'s
/// exact UTF-16 text; its on-disk contents may be older.
final class CodeFormatRequest {
  const CodeFormatRequest({
    required this.projectPath,
    required this.document,
    required this.timeout,
  });

  final String projectPath;
  final CodeDocumentSnapshot document;

  /// Includes preparation, execution and cleanup. Providers with a smaller
  /// maximum budget reject explicitly rather than silently changing this one.
  final Duration timeout;
}

abstract interface class CodeFormatOperation {
  /// A complete bounded document or a typed non-application outcome. Providers
  /// enforce their own input/output limits and never return truncated success.
  /// A valid provider settles this future before [done].
  Future<CodeFormatResult> get result;

  /// Idempotent: latch cancellation immediately, including during preparation.
  /// This future alone is not a cleanup fence, even with confirmedStop=true.
  Future<CodeFormatStop> cancel();

  /// Completes successfully only after actual worker and execution-resource
  /// cleanup. Neither a result, a timeout nor a cancellation request proves
  /// cleanup. A faulted future is not cleanup confirmation.
  Future<void> get done;
}

sealed class CodeFormatResult {
  const CodeFormatResult();
}

final class CodeFormatSuccess extends CodeFormatResult {
  const CodeFormatSuccess(this.text);

  final String text;
}

enum CodeFormatFailureKind {
  invalidInput,
  unavailable,
  cancelled,
  timedOut,
  failed,
}

final class CodeFormatFailure extends CodeFormatResult {
  const CodeFormatFailure({required this.kind, required this.message});

  final CodeFormatFailureKind kind;
  final String message;
}

/// Local provider stop report, not a wire result or a release receipt. Actual
/// backend cleanup determines [confirmedStop], never a cancelled Future.
final class CodeFormatStop {
  const CodeFormatStop({required this.confirmedStop, required this.message});

  final bool confirmedStop;
  final String message;
}
