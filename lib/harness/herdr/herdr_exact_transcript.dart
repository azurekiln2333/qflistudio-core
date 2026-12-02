// Conditional export for the exact local transcript bridge.
//
// The process/filesystem implementation is available only on IO platforms.
// Web keeps Herdr's terminal/session surface usable while reporting that a
// structured local transcript is unsupported.
export 'herdr_exact_transcript_stub.dart'
    if (dart.library.io) 'herdr_exact_transcript_io.dart';
