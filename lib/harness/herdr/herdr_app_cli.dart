// Typed wrapper over the Herdr App command line (`herdr-core`, alias `hc`).
//
// Same rules as herdr_cli.dart: every argument is one argv element (no shell),
// captured output is bounded, and a missing binary surfaces as
// [HerdrFailure.unavailable] instead of a raw spawn error. The Herdr App's
// contract differs from the TUI's: terminals are addressed by `address`
// (`qflistudio-next/2`), the list is `ls --json`, input is `send` / `keys`,
// and a terminal ends through `kill`.

import 'dart:async';
import 'dart:convert';

import 'herdr_app_models.dart';
import 'herdr_cli.dart';

/// Herdr App counterpart of [HerdrCli]. Reuses [HerdrProcessResult],
/// [HerdrException] and [HerdrFailure] so the host layer handles both engines
/// with one error vocabulary.
class HerdrAppCli {
  HerdrAppCli({
    required this.executable,
    required HerdrProcessRunner runner,
    this.timeout = const Duration(seconds: 30),
  }) : _runner = runner;

  /// Absolute path, or the bare name when PATH resolution is intended.
  final String executable;
  final Duration timeout;
  final HerdrProcessRunner _runner;

  // -------------------------------------------------------------------------
  // Discovery and health
  // -------------------------------------------------------------------------

  /// `herdr-core --version` → the printed version, or throws
  /// [HerdrFailure.unavailable]. Accepts `herdr-core 1.2.3` and bare `1.2.3`.
  Future<String> version() async {
    final result = await _invoke(const <String>['--version']);
    if (result.timedOut) {
      throw const HerdrException(HerdrFailure.timeout, '检查 Herdr App 版本超时');
    }
    final match = RegExp(
      r'^(?:herdr-core|hc)\s+(\S+)\s*$|^(\d+\.\d+\.\d+\S*)\s*$',
      multiLine: true,
    ).firstMatch(result.stdout.trim());
    if (!result.succeeded || match == null) {
      throw HerdrException(
        HerdrFailure.unavailable,
        _firstLine(result.stderr).isEmpty
            ? '无法运行 Herdr App（退出码 ${result.exitCode}）'
            : '无法运行 Herdr App：${_firstLine(result.stderr)}',
      );
    }
    return match.group(1) ?? match.group(2)!;
  }

  /// `herdr-core server status --json`. A non-zero exit means the server is
  /// not running; the body, when present, is a JSON object we only require to
  /// be an object — the running signal is the exit code.
  Future<bool> serverRunning() async {
    final result = await _invoke(const <String>[
      'server',
      'status',
      '--json',
    ]);
    if (result.timedOut) {
      throw const HerdrException(HerdrFailure.timeout, '检查 Herdr App 服务超时');
    }
    return result.succeeded;
  }

  // -------------------------------------------------------------------------
  // Reads
  // -------------------------------------------------------------------------

  /// `herdr-core ls --json` → the full terminal list (live and finished).
  Future<HerdrAppTerminalList> terminals() async {
    final result = await _invoke(const <String>['ls', '--json']);
    if (result.timedOut) {
      throw const HerdrException(HerdrFailure.timeout, 'herdr-core ls 超时');
    }
    if (!result.succeeded) {
      throw HerdrException(
        _failureForExit(result),
        'Herdr App 终端列表读取失败（${_firstLine(result.stderr).ifEmpty('退出码 ${result.exitCode}')}）',
      );
    }
    final decoded = _tryDecode(result.stdout.trim());
    if (decoded == null) {
      throw HerdrException(
        HerdrFailure.failed,
        'Herdr App 返回了无法解析的内容：${_firstLine(result.stdout)}',
      );
    }
    return HerdrAppTerminalList.fromJson(decoded);
  }

  /// `herdr-core read <address> --lines 200` → the screen as plain text.
  Future<String> readTerminal(String address, {int lines = 200}) async {
    final result = await _invoke(<String>[
      'read',
      _requireAddress(address),
      '--lines',
      '$lines',
    ]);
    if (result.timedOut) {
      throw const HerdrException(HerdrFailure.timeout, 'herdr-core read 超时');
    }
    if (!result.succeeded) {
      throw HerdrException(
        _failureForExit(result),
        'Herdr App 终端读取失败（${_firstLine(result.stderr).ifEmpty('退出码 ${result.exitCode}')}）',
      );
    }
    return result.stdout;
  }

  /// `herdr-core wait <address>` blocks until the terminal changes (or the
  /// timeout fires). Returns true when the command reports a change; a
  /// timeout or a vanished terminal both return false so the caller can
  /// refresh and wait again instead of spinning.
  Future<bool> waitTerminal(String address, {Duration? budget}) async {
    final result = await _invoke(
      <String>['wait', _requireAddress(address)],
      timeout: budget,
    );
    if (result.timedOut || !result.succeeded) return false;
    return true;
  }

  // -------------------------------------------------------------------------
  // Mutations
  // -------------------------------------------------------------------------

  /// `herdr-core send <address> <text>` types a prompt into the terminal.
  Future<void> sendText(String address, String text) async {
    if (text.trim().isEmpty) {
      throw ArgumentError.value(text, 'text', 'must not be empty');
    }
    await _mutate(<String>['send', _requireAddress(address), text]);
  }

  /// `herdr-core keys <address> <keys...>` presses logical keys in order.
  Future<void> sendKeys(String address, List<String> keys) async {
    if (keys.isEmpty) {
      throw ArgumentError.value(keys, 'keys', 'must not be empty');
    }
    for (final key in keys) {
      if (!HerdrCli.keyNames.contains(key)) {
        throw ArgumentError.value(key, 'keys', 'unknown key name');
      }
    }
    await _mutate(<String>['keys', _requireAddress(address), ...keys]);
  }

  /// `herdr-core kill <address>` ends the terminal. Callers confirm first.
  Future<void> killTerminal(String address) async {
    await _mutate(<String>['kill', _requireAddress(address)]);
  }

  Future<void> _mutate(List<String> argv) async {
    final result = await _invoke(argv);
    if (result.timedOut) {
      throw HerdrException(HerdrFailure.timeout, 'herdr-core ${argv.first} 超时');
    }
    if (!result.succeeded) {
      throw HerdrException(
        _failureForExit(result),
        'Herdr App 操作失败（${_firstLine(result.stderr).ifEmpty('退出码 ${result.exitCode}')}）',
      );
    }
  }

  // -------------------------------------------------------------------------
  // Plumbing
  // -------------------------------------------------------------------------

  Future<HerdrProcessResult> _invoke(
    List<String> argv, {
    Duration? timeout,
    String? workingDirectory,
  }) async {
    final result = await _runner(
      argv,
      workingDirectory: workingDirectory,
      timeout: timeout ?? this.timeout,
    );
    if (result.spawnError != null) {
      throw HerdrException(
        HerdrFailure.unavailable,
        result.spawnError == 'ENOENT'
            ? '找不到 Herdr App（herdr-core），请先安装或设置 Herdr App 路径'
            : '无法启动 Herdr App：${result.spawnError}',
      );
    }
    return result;
  }

  /// An address is one path-like token (`qflistudio-next/2`); spaces or
  /// flags are never legal and would smuggle extra arguments.
  static final RegExp _address = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/-]*$');

  static String _requireAddress(String address) {
    if (!_address.hasMatch(address)) {
      throw ArgumentError.value(address, 'address', 'invalid terminal address');
    }
    return address;
  }

  static HerdrFailure _failureForExit(HerdrProcessResult result) {
    final text = '${result.stderr}\n${result.stdout}'.toLowerCase();
    if (text.contains('not found') || text.contains('no such terminal')) {
      return HerdrFailure.notFound;
    }
    if (text.contains('server') &&
        (text.contains('not running') || text.contains('unreachable'))) {
      return HerdrFailure.serverDown;
    }
    return HerdrFailure.failed;
  }

  static Map<String, dynamic>? _tryDecode(String text) {
    try {
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on Object {
      return null;
    }
  }

  static String _firstLine(String text) {
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
