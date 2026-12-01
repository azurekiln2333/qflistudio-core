import '../harness_host.dart';

/// Structured local transcripts are unavailable without local file access.
Future<LocalTranscriptSessionHandle?> openExactLocalTranscript({
  required HarnessSessionSource source,
  required HarnessSessionInfo info,
}) async => null;
