import 'dart:async';

import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

/// No process, filesystem, installation or inherited environment is accessed.
class AdapterFakeResolver implements CliToolResolver {
  String version = '2.1.332 (Claude Code)';
  bool launchSupported = true;
  int resolutions = 0;
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => CliToolResult(
    id: tool.id,
    status: CliDiscoveryStatus.available,
    resolvedPath: '/fresh/${tool.id.id}',
    version: version,
  );

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    final invocation = CliToolInvocation(
      id: tool.id,
      executable: '/fresh/${++resolutions}/${tool.id.id}',
      arguments: List<String>.of(arguments),
      workingDirectory: workingDirectory,
      environment: <String, String>{'PATH': '/runtime/$resolutions'},
      runInShell: false,
      support: launchSupported
          ? CliInvocationSupport.supported
          : CliInvocationSupport.unsupportedShellShim,
    );
    invocations.add(invocation);
    return invocation;
  }
}

class AdapterFakeFactory implements ProtocolTransportFactory {
  AdapterFakeFactory(this.create);
  final AdapterFakeTransport Function(int index) create;
  final List<AdapterFakeTransport> transports = <AdapterFakeTransport>[];
  @override
  Future<ProtocolTransport> start({
    required CliToolInvocation invocation,
  }) async {
    final transport = create(transports.length);
    transports.add(transport);
    return transport;
  }
}

class AdapterFakeCall {
  const AdapterFakeCall(this.method, this.params);
  final String method;
  final Object? params;
}

class AdapterFakeTransport
    implements ProtocolTransport, ProtocolTransportRequestIds {
  final StreamController<Object?> _messages =
      StreamController<Object?>.broadcast(sync: true);
  final Completer<int> _exit = Completer<int>();
  final List<Object> sent = <Object>[];
  final List<AdapterFakeCall> calls = <AdapterFakeCall>[];
  FutureOr<Object?> Function(String method, Object? params)? onRequest;
  FutureOr<void> Function(Object frame)? onSend;
  int closeCount = 0;
  bool _ended = false;
  @override
  final RpcRequestIdMap requestIds = InMemoryRpcRequestIdMap();
  @override
  Stream<Object?> get messages => _messages.stream;
  @override
  Stream<String> get stderr => const Stream<String>.empty();
  @override
  Future<int> get exitCode => _exit.future;
  void emit(Object? frame) => _messages.add(frame);
  void fail(Object error) => _messages.addError(error, StackTrace.current);
  Future<void> end() async {
    if (_ended) return;
    _ended = true;
    if (!_exit.isCompleted) _exit.complete(0);
    await _messages.close();
  }

  @override
  Future<void> send(Object jsonValue) async {
    sent.add(jsonValue);
    await onSend?.call(jsonValue);
  }

  @override
  Future<Object?> request(String method, {Object? params}) async {
    calls.add(AdapterFakeCall(method, params));
    final handler = onRequest;
    if (handler == null)
      throw StateError('Unexpected protocol request $method');
    return handler(method, params);
  }

  @override
  Future<void> close() async {
    closeCount++;
    requestIds.clear();
    await end();
  }
}
