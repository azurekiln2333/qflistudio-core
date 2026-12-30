// Typed mirror of the `herdr-core ls --json` payload that HerdrAppHost reads.
//
// Field names are the ones the Herdr App CLI actually prints (snake_case) so a
// rename on the Herdr App side breaks a parsing test instead of shipping as an
// empty label. One terminal row looks like:
//
//   {
//     "address": "qflistudio-next/2",
//     "agent": "pi",
//     "cwd": "D:\\work",
//     "state": "live",
//     "status": "working",
//     "turn": 3,
//     "where": "qflistudio-next / 2"
//   }

import 'package:flutter/foundation.dart';

import '../harness_host.dart';

/// Lifecycle of one Herdr App terminal. `live` accepts input; `finished`
/// terminals are retained by the server for inspection but no longer run.
enum HerdrAppTerminalState { live, finished, unknown }

/// Activity as the Herdr App reports it. Mirrors Herdr TUI's agent status so
/// both hosts project onto the same harness statuses.
enum HerdrAppTerminalStatus { working, idle, done, blocked, unknown }

/// Unknown values degrade instead of throwing: a newer Herdr App must never
/// make an older Studio lose the whole list.
HerdrAppTerminalState parseHerdrAppTerminalState(Object? value) {
  for (final state in HerdrAppTerminalState.values) {
    if (state.name == value) return state;
  }
  return HerdrAppTerminalState.unknown;
}

HerdrAppTerminalStatus parseHerdrAppTerminalStatus(Object? value) {
  for (final status in HerdrAppTerminalStatus.values) {
    if (status.name == value) return status;
  }
  return HerdrAppTerminalStatus.unknown;
}

/// Herdr App state + status → harness status.
///
/// A `finished` terminal is exited regardless of its last activity. A `live`
/// terminal maps its activity one to one, matching the TUI projection.
HarnessSessionStatus harnessStatusForHerdrApp(
  HerdrAppTerminalState state,
  HerdrAppTerminalStatus status,
) {
  switch (state) {
    case HerdrAppTerminalState.finished:
      return HarnessSessionStatus.exited;
    case HerdrAppTerminalState.live:
    case HerdrAppTerminalState.unknown:
      switch (status) {
        case HerdrAppTerminalStatus.working:
          return HarnessSessionStatus.working;
        case HerdrAppTerminalStatus.idle:
          return HarnessSessionStatus.idle;
        case HerdrAppTerminalStatus.done:
          return HarnessSessionStatus.done;
        case HerdrAppTerminalStatus.blocked:
          return HarnessSessionStatus.blocked;
        case HerdrAppTerminalStatus.unknown:
          return HarnessSessionStatus.unknown;
      }
  }
}

/// One terminal as returned by `herdr-core ls --json`.
@immutable
class HerdrAppTerminalInfo {
  const HerdrAppTerminalInfo({
    required this.address,
    required this.agent,
    required this.state,
    required this.status,
    this.cwd,
    this.turn,
    this.where,
  });

  factory HerdrAppTerminalInfo.fromJson(Map<String, dynamic> json) =>
      HerdrAppTerminalInfo(
        address: _str(json['address']) ?? '',
        agent: _str(json['agent']) ?? '',
        state: parseHerdrAppTerminalState(json['state']),
        status: parseHerdrAppTerminalStatus(json['status']),
        cwd: _str(json['cwd']),
        turn: _int(json['turn']),
        where: _str(json['where']),
      );

  /// Stable CLI target, e.g. `qflistudio-next/2`. Also the harness session id.
  final String address;

  /// Detected agent kind (`pi`, `claude`, ...), empty for a bare terminal.
  final String agent;
  final HerdrAppTerminalState state;
  final HerdrAppTerminalStatus status;
  final String? cwd;

  /// Turn counter the server reports; retained verbatim for debugging.
  final int? turn;

  /// Server-rendered location, e.g. `qflistudio-next / 2`.
  final String? where;

  /// Harness provider id used for grouping: the detected agent kind, or the
  /// host's shell when the terminal runs no agent.
  String get providerId => agent.isEmpty ? 'shell' : agent;

  /// Session title: the server's readable location plus the agent kind, then
  /// the raw address as a fallback. Never an empty string.
  String get displayTitle {
    final location = where?.trim() ?? '';
    if (location.isNotEmpty && agent.isNotEmpty) return '$agent · $location';
    if (location.isNotEmpty) return location;
    return agent.isEmpty ? address : '$agent · $address';
  }

  /// A Herdr App terminal can be typed into, prompted, and killed. There is no
  /// structured transcript and no approval API: approvals happen on screen.
  static const Set<HarnessCapability> capabilities = <HarnessCapability>{
    HarnessCapability.terminal,
    HarnessCapability.prompt,
    HarnessCapability.stop,
  };

  HarnessSessionInfo toSessionInfo({required String hostId}) =>
      HarnessSessionInfo(
        id: address,
        hostId: hostId,
        providerId: providerId,
        title: displayTitle,
        status: harnessStatusForHerdrApp(state, status),
        capabilities: capabilities,
        cwd: cwd,
        sourceRef: address,
      );
}

/// Result of `herdr-core ls --json`: the terminal list plus how many finished
/// terminals the server hides from it.
@immutable
class HerdrAppTerminalList {
  const HerdrAppTerminalList({
    required this.terminals,
    this.hiddenFinished = 0,
  });

  factory HerdrAppTerminalList.fromJson(Map<String, dynamic> json) =>
      HerdrAppTerminalList(
        hiddenFinished: _int(json['hidden_finished']) ?? 0,
        terminals: <HerdrAppTerminalInfo>[
          if (json['terminals'] is List)
            for (final entry in json['terminals'] as List)
              if (entry is Map<String, dynamic>)
                HerdrAppTerminalInfo.fromJson(entry),
        ],
      );

  final List<HerdrAppTerminalInfo> terminals;
  final int hiddenFinished;
}

/// Nullable-safe string field: the CLI prints `null` for absent texts.
String? _str(Object? value) => value is String ? value : null;

int? _int(Object? value) => value is num ? value.toInt() : null;
