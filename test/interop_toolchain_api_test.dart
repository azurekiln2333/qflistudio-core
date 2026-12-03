import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/editor/open_file.dart' show OpenFile;
import 'package:qfli_studio_core/interop/interop_toolchain.dart';

void main() {
  test(
    'public barrel exposes additive toolchain API without legacy changes',
    () {
      expect(kToolchainProtocol, 'qfli-toolchain/1');
      expect(ToolchainProducts.all, hasLength(11));
      expect(
        ToolchainProducts.byId('qflistudio-note')?.primaryLanguage,
        'note',
      );
      expect(ToolchainCommandKind.values, <ToolchainCommandKind>[
        ToolchainCommandKind.pie,
      ]);
      expect(ToolchainAction.values, contains(ToolchainAction.query));
      expect(ToolchainEventKind.values, contains(ToolchainEventKind.accepted));
      expect(<Type>[
        ToolchainCapabilities,
        ToolchainPlatformProfile,
        ToolchainActionDescriptor,
        ToolchainCommand,
        ToolchainCommandKind,
        ToolchainProduct,
        ToolchainProducts,
        ToolchainLease,
        ToolchainProtocolLimits,
        ToolchainAction,
        ToolchainEventKind,
        ToolchainEvent,
        ToolchainJsonlDecoder,
        ToolchainDispatcher,
        ToolchainOperation,
        ToolchainLaunchContext,
        ToolchainProcess,
        ToolchainProcessExit,
        ToolchainDispatchResult,
        ToolchainDispatchStatus,
        ToolchainStopReason,
        ToolchainPreviewReadiness,
        ToolchainPreviewBindingValidator,
        ToolchainLauncher,
        ToolchainTimerFactory,
        ToolchainCommandRegistry,
        ToolchainCommandSnapshot,
        ToolchainCommandResolution,
        ToolchainCommandResolutionKind,
        InteropProjectSnapshotInput,
        InteropSnapshotHandler,
      ], hasLength(31));
      expect(
        captureInteropProjectSnapshot,
        isA<
          InteropProjectSnapshotInput Function({
            required String projectRoot,
            required String entry,
            required Iterable<OpenFile> openFiles,
          })
        >(),
      );
      final InteropProjectSnapshotInput snapshot =
          captureInteropProjectSnapshot(
            projectRoot: '/workspace/project',
            entry: 'main.dart',
            openFiles: const <OpenFile>[],
          );
      expect(snapshot.projectRoot, '/workspace/project');
      expect(snapshot.entry, 'main.dart');
      expect(snapshot.overlays, isEmpty);
    },
  );
}
