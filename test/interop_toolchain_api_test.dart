import 'package:flutter_test/flutter_test.dart';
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
      ], hasLength(29));
    },
  );
}
