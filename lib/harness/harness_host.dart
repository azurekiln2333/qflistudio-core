// Harness Hub contract. Every host (this computer, a paired computer,
// Studio's built-in agent) implements these types; the Agents UI depends
// only on this file. Changes go through the harness-hub task root.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../agent_ui/models/agent_conversation_event.dart';
import '../agent_ui/models/agent_session_identity.dart';

@immutable
class HarnessSessionSource {
  const HarnessSessionSource({
    required this.agent,
    required this.kind,
    required this.source,
    required this.value,
  });

  /// Provider/agent name as supplied by the source (for example `pi`).
  final String agent;

  /// Opaque source kind. Herdr preserves its `agent_session.kind` verbatim.
  final String kind;

  /// Opaque source identity. Herdr preserves `agent_session.source` verbatim.
  final String source;

  /// Opaque source value. For local JSONL this is the exact file path.
  final String value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HarnessSessionSource &&
          agent == other.agent &&
          kind == other.kind &&
          source == other.source &&
          value == other.value;

  @override
  int get hashCode => Object.hash(agent, kind, source, value);
}

/// Additive capability for a host whose view owns an independent lease.
abstract class HarnessSessionViewHost {
  Future<HarnessSessionHandle> openView(String sessionId);
}

/// Exact binding exposed by a leased or structured transcript handle.
abstract class HarnessBoundSessionHandle {
  AgentSessionIdentity get sessionIdentity;
}

/// Lets retained views tell a host whether visible work is needed.
abstract class HarnessSessionActivityHandle {
  void setViewActive(bool active);
}

@immutable
class HarnessTranscriptPage {
  const HarnessTranscriptPage({
    required this.events,
    this.beforeCursor,
    this.hasEarlier = false,
  });

  /// Events are source-ordered, oldest to newest, and retain raw approvals.
  final List<TranscriptEvent> events;

  /// Opaque exclusive cursor scoped to the exact session identity.
  final String? beforeCursor;

  /// True only when another bounded page is available before this page.
  final bool hasEarlier;
}

/// Additive bounded transcript API used by the standalone local view.
abstract class HarnessPagedTranscriptHandle {
  bool get hasEarlier;
  String? get beforeCursor;

  /// Reads the recent tail when [beforeCursor] is null, or one earlier page.
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  });

  /// Loads exactly the page before the current exclusive cursor.
  Future<HarnessTranscriptPage> loadEarlier();
}

/// Public exact local transcript handle returned by exact-source adapters.
abstract class LocalTranscriptSessionHandle
    implements
        HarnessSessionHandle,
        HarnessPagedTranscriptHandle,
        HarnessBoundSessionHandle,
        HarnessSessionActivityHandle {}

enum HarnessHostKind { local, remote, studio }

enum HarnessHostState { offline, connecting, online, unsupported }

enum HarnessSessionStatus { working, idle, done, blocked, exited, unknown }

enum HarnessCapability { transcript, terminal, prompt, approve, stop }

/// A harness that a host can launch (claude, codex, pi, shell, ...).
@immutable
class HarnessProviderInfo {
  const HarnessProviderInfo({
    required this.id,
    required this.label,
    required this.available,
    this.executable,
    this.builtIn = true,
  });

  final String id;
  final String label;
  final bool available;
  final String? executable;
  final bool builtIn;
}

@immutable
class HarnessSessionInfo {
  const HarnessSessionInfo({
    required this.id,
    required this.hostId,
    required this.providerId,
    required this.title,
    required this.status,
    required this.capabilities,
    this.cwd,
    this.updatedAt,
    this.sourceRef,
    this.source,
  });

  final String id;
  final String hostId;
  final String providerId;
  final String title;
  final HarnessSessionStatus status;
  final Set<HarnessCapability> capabilities;
  final String? cwd;
  final DateTime? updatedAt;

  /// Host-private reference: Herdr pane id, log file path, PTY id, ...
  final String? sourceRef;

  /// Exact opaque source tuple when the host can provide one.
  final HarnessSessionSource? source;
}

@immutable
class HarnessLaunchRequest {
  const HarnessLaunchRequest({
    required this.providerId,
    required this.cwd,
    this.args = const [],
    this.title,
  });

  final String providerId;
  final String cwd;
  final List<String> args;
  final String? title;
}

enum TranscriptRole { user, assistant, tool, system }

/// One structured transcript entry. [requestId] is set when the entry asks
/// the user for an approval or an answer.
@immutable
class TranscriptEvent {
  const TranscriptEvent({
    required this.id,
    required this.role,
    required this.text,
    this.at,
    this.requestId,
    this.options = const [],
    this.conversationEvent,
  });

  final String id;
  final TranscriptRole role;
  final String text;
  final DateTime? at;
  final String? requestId;
  final List<String> options;

  /// Rich provider-neutral projection. Null keeps legacy transcript behavior.
  final AgentConversationEvent? conversationEvent;
}

@immutable
class HarnessReply {
  const HarnessReply({
    required this.requestId,
    required this.choice,
    this.text,
  });

  final String requestId;
  final String choice;
  final String? text;
}

/// Raw PTY channel. Bytes are terminal output, never line-split.
abstract class HarnessTerminalChannel {
  Stream<Uint8List> get output;
  void write(Uint8List data);
  void resize(int columns, int rows);
}

abstract class HarnessSessionHandle {
  HarnessSessionInfo get info;
  ValueListenable<HarnessSessionStatus> get status;

  /// Null when the session has no structured transcript.
  Stream<TranscriptEvent>? get transcript;

  /// Null when the session has no raw terminal.
  HarnessTerminalChannel? get terminal;

  Future<void> sendPrompt(String text);
  Future<void> reply(HarnessReply reply);

  /// Releases this view only. The session keeps running.
  Future<void> detach();

  /// Ends the session. Callers must get explicit user confirmation first.
  Future<void> stop();
}

abstract class HarnessHost {
  String get id;
  String get label;
  HarnessHostKind get kind;
  ValueListenable<HarnessHostState> get state;

  Stream<List<HarnessSessionInfo>> watchSessions();
  Future<List<HarnessProviderInfo>> providers();
  Future<HarnessSessionHandle> open(String sessionId);
  Future<HarnessSessionHandle> launch(HarnessLaunchRequest request);
  Future<void> dispose();
}

/// Optional capability: a host whose session-list subscription can be gated.
///
/// 订阅会话列表的代价不小：本机会起日志轮询定时器，Herdr 与已绑定电脑各起
/// 一个后台循环。把订阅整个退掉会让共享 hub 的其他界面（右栏「在跑/在哪跑」
/// 卡片）空掉，所以只做「显示时才要」的聚合面板（首页/工作台 Agents 页）
/// 用这个开关在不退订阅的前提下停轮询，隐藏时停、回前台再开。
abstract class HarnessSessionSubscriptionHost {
  void setSessionsEnabled(bool enabled);
}

/// The operating system of the device a host runs on.
///
/// `unknown` means the host could not tell. The details view prints
/// `unknown` instead of guessing.
enum HarnessDeviceOs { android, ios, ohos, macos, windows, linux, unknown }

/// Where a host runs: its device name, system and system version.
///
/// Field names match the wire fields `hostName`, `os` and `osVersion`, so a
/// host that forwards a frame never renames a field. Every field may be
/// missing; the details view prints `unknown` for a missing one.
@immutable
class HarnessDeviceInfo {
  const HarnessDeviceInfo({
    this.hostName,
    this.os = HarnessDeviceOs.unknown,
    this.osVersion,
  });

  /// Display name of the device: the user's device name on a phone, the
  /// hostname on a computer.
  final String? hostName;

  /// Operating system. [HarnessDeviceOs.unknown] when the host cannot tell.
  final HarnessDeviceOs os;

  /// Human-readable version, kept verbatim. Never parsed or rewritten.
  final String? osVersion;

  /// Whether every field is absent. An empty value carries no information.
  bool get isEmpty =>
      (hostName?.trim().isEmpty ?? true) &&
      os == HarnessDeviceOs.unknown &&
      (osVersion?.trim().isEmpty ?? true);
}

/// Optional capability: a host that can report its device information.
///
/// [HarnessHost] deliberately gains no required member: four host
/// implementations and every test fake already implement it. A host that can
/// tell its device information implements this interface instead.
abstract class HarnessDeviceHost {
  ValueListenable<HarnessDeviceInfo> get device;
}

/// Device information of [host], or null when it does not report any.
HarnessDeviceInfo? harnessDeviceOf(HarnessHost host) {
  // The two types are unrelated, so Dart does not promote the variable;
  // a pattern binds a non-null copy.
  if (host case final HarnessDeviceHost deviceHost) {
    return deviceHost.device.value;
  }
  return null;
}
