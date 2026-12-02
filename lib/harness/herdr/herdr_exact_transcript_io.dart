import '../harness_host.dart';
import '../local/exact_local_transcript.dart' as local;

/// Forwards Herdr's exact-source request to the frozen local reader factory.
///
/// The adapter keeps the local reader out of the Herdr host's public surface:
/// unsupported source tuples return null, while supported-source read failures
/// remain the reader's errors.
Future<LocalTranscriptSessionHandle?> openExactLocalTranscript({
  required HarnessSessionSource source,
  required HarnessSessionInfo info,
}) => local.openExactLocalTranscript(source: source, info: info);
