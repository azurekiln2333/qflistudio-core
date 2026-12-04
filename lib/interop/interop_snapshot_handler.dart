import 'package:flutter/widgets.dart';

import 'interop_project_snapshot.dart';
import 'interop_run_dialog.dart' show InteropRunOutcome;

export 'interop_project_snapshot.dart' show InteropProjectSnapshotInput;
export 'interop_run_dialog.dart' show InteropRunOutcome;

/// Host-owned Android run UI over an immutable capture of open editor buffers.
///
/// The editor calls this only on Android, after synchronously encoding every
/// open buffer owned by the selected project. The snapshot contains overlays,
/// not a complete or verified filesystem snapshot. The host verifies installed
/// capabilities and owns disk capture, execution, cancellation and resource
/// cleanup; registration alone is not evidence that a toolchain is available.
///
/// The returned future describes the UI flow only. Its completion, a null
/// outcome, page disposal or an exception never proves native termination or
/// releases snapshot/SDK leases. The host retains those resources independently
/// until its actual process-tree, stream and cleanup fences are satisfied. The
/// host must check `context.mounted` before using the context after an await.
///
/// Errors do not fall back to the legacy disk collector. A null outcome means
/// that no editor outcome is reported; it does not authorize another run.
typedef InteropSnapshotHandler =
    Future<InteropRunOutcome?> Function({
      required BuildContext context,
      required InteropProjectSnapshotInput snapshot,
      required String language,
    });
