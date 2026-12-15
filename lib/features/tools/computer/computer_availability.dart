// lib/features/tools/computer/computer_availability.dart
//
// Which computer, if any, a normal chat may use (docs/agents/BOX_FOR_CHATS.md
// §2.4 and §4). The `computer_*` tools are offered only while [target] is
// set:
//
//  * the Agents build (the relay link and the pairings live there);
//  * a cloud pairing, the setting "Use my cloud computer in chats" on, and
//    the add-on not `setting_up` / `suspended` / gone. A status read that
//    fails keeps the box: a flaky network must not change the tool list;
//  * else a PC pairing, the PC setting on (default off), and the PC once
//    reported `chat_tools_sandboxed` (bubblewrap fences the commands). The
//    report is remembered, so the tools stay while the PC is off;
//  * offline does NOT remove the tools: the list stays stable for the
//    prompt cache, and a call returns a clear error instead.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/agents/services/agents_cloud_box_api.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/settings/services/computer_in_chats_setting.dart';

/// Named in `host_route.capabilities` by a host that takes `chat_tool`.
const String kChatToolsCapability = 'chat_tools';

/// Named when bubblewrap fences chat commands on that host.
const String kChatToolsSandboxedCapability = 'chat_tools_sandboxed';

/// Named when `typst` is installed on that host.
const String kTypstCapability = 'typst';

/// The computer a normal chat uses.
@immutable
class ComputerTarget {
  const ComputerTarget({required this.hostId, required this.kind});

  /// The relay device id of the computer (`AgentsStoredPairing.hostId`).
  final String hostId;
  final AgentsHostKind kind;

  @override
  bool operator ==(Object other) =>
      other is ComputerTarget && other.hostId == hostId && other.kind == kind;

  @override
  int get hashCode => Object.hash(hostId, kind);
}

/// What [ComputerAvailability.decide] reads.
@immutable
class ComputerAvailabilityInput {
  const ComputerAvailabilityInput({
    required this.agentsBuild,
    required this.pairings,
    required this.choice,
    this.boxState,
    this.fencedPcs = const <String>{},
  });

  final bool agentsBuild;

  /// Every paired computer, newest last (the store's order).
  final List<({String hostId, AgentsHostKind kind})> pairings;
  final ComputerInChatsChoice choice;

  /// The add-on state, or null when it could not be read.
  final AgentsCloudBoxState? boxState;

  /// PCs that reported `chat_tools_sandboxed` at least once.
  final Set<String> fencedPcs;
}

class ComputerAvailability extends ValueNotifier<ComputerTarget?> {
  ComputerAvailability._() : super(null);

  static final ComputerAvailability instance = ComputerAvailability._();

  /// The computer to use now, or null (no `computer_*` tools).
  ComputerTarget? get target => value;

  /// The pure rule. Tested on its own.
  static ComputerTarget? decide(ComputerAvailabilityInput input) {
    if (!input.agentsBuild) return null;
    if (input.choice.cloud) {
      final cloud = input.pairings.lastWhere(
        (p) => p.kind == AgentsHostKind.cloud,
        orElse: () => (hostId: '', kind: AgentsHostKind.pc),
      );
      final AgentsCloudBoxState? state = input.boxState;
      final bool boxGone =
          state == AgentsCloudBoxState.none ||
          state == AgentsCloudBoxState.settingUp ||
          state == AgentsCloudBoxState.suspended;
      if (cloud.hostId.isNotEmpty && !boxGone) {
        return ComputerTarget(hostId: cloud.hostId, kind: AgentsHostKind.cloud);
      }
    }
    if (input.choice.pc) {
      for (final p in input.pairings.reversed) {
        if (p.kind == AgentsHostKind.pc && input.fencedPcs.contains(p.hostId)) {
          return ComputerTarget(hostId: p.hostId, kind: AgentsHostKind.pc);
        }
      }
    }
    return null;
  }

  static const String _fencedKey = 'computer_in_chats_fenced_pcs';

  bool _started = false;
  bool _refreshing = false;
  bool _again = false;
  AgentsCloudBoxState? _boxState;
  Set<String> _fenced = <String>{};

  /// Test seams.
  @visibleForTesting
  Future<List<AgentsStoredPairing>> Function()? pairingsOverride;
  @visibleForTesting
  Future<AgentsCloudBoxStatus> Function()? boxStatusOverride;
  @visibleForTesting
  bool? agentsBuildOverride;

  /// Starts following the pairings, the setting and the host reports.
  /// Idempotent; a no-op without `FEATURE_AGENTS`.
  void start() {
    if (_started || !(agentsBuildOverride ?? kFeatureAgents)) return;
    _started = true;
    AgentsPairingStore().changes.addListener(_poke);
    ComputerInChatsSetting.instance.addListener(_poke);
    AgentsRelayClient.capabilitiesByHost.addListener(_onCapabilities);
    unawaited(_init());
  }

  Future<void> _init() async {
    await ComputerInChatsSetting.instance.load();
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _fenced = (prefs.getStringList(_fencedKey) ?? const <String>[]).toSet();
    } catch (_) {}
    await refresh(readBox: true);
  }

  void _poke() => unawaited(refresh(readBox: true));

  void _onCapabilities() {
    final Map<String, Set<String>> byHost =
        AgentsRelayClient.capabilitiesByHost.value;
    bool changed = false;
    for (final MapEntry<String, Set<String>> e in byHost.entries) {
      if (!e.value.contains(kChatToolsCapability)) continue;
      final bool fenced = e.value.contains(kChatToolsSandboxedCapability);
      if (fenced && _fenced.add(e.key)) changed = true;
      if (!fenced && _fenced.remove(e.key)) changed = true;
    }
    if (!changed) return;
    unawaited(_storeFenced());
    unawaited(refresh());
  }

  Future<void> _storeFenced() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_fencedKey, _fenced.toList()..sort());
    } catch (_) {}
  }

  /// Computes [value] again. [readBox] reads the add-on state first.
  Future<void> refresh({bool readBox = false}) async {
    if (_refreshing) {
      _again = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _again = false;
        await _refreshOnce(readBox);
      } while (_again);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _refreshOnce(bool readBox) async {
    List<AgentsStoredPairing> pairings = const <AgentsStoredPairing>[];
    try {
      pairings =
          await (pairingsOverride ?? AgentsPairingStore().listPairings)();
    } catch (_) {}
    final bool hasCloud = pairings.any(
      (p) => p.effectiveKind == AgentsHostKind.cloud,
    );
    if (readBox && hasCloud) {
      try {
        final AgentsCloudBoxStatus status =
            await (boxStatusOverride ?? HttpAgentsCloudBoxApi.instance.fetch)();
        _boxState = status.state;
      } catch (_) {
        // Unknown: keep the last answer (or none at all = offer the box).
      }
    }
    value = decide(
      ComputerAvailabilityInput(
        agentsBuild: agentsBuildOverride ?? kFeatureAgents,
        pairings: <({String hostId, AgentsHostKind kind})>[
          for (final p in pairings) (hostId: p.hostId, kind: p.effectiveKind),
        ],
        choice: ComputerInChatsSetting.instance.value,
        boxState: _boxState,
        fencedPcs: _fenced,
      ),
    );
  }

  /// Whether the target computer reported `typst` (live or last seen).
  bool targetHasTypst() {
    final ComputerTarget? t = value;
    if (t == null) return false;
    final Set<String>? caps =
        AgentsRelayClient.capabilitiesByHost.value[t.hostId];
    // The cloud box image ships typst; a PC must say so.
    if (caps == null) return t.kind == AgentsHostKind.cloud;
    return caps.contains(kTypstCapability);
  }

  @visibleForTesting
  void resetForTest() {
    _boxState = null;
    _fenced = <String>{};
    pairingsOverride = null;
    boxStatusOverride = null;
    agentsBuildOverride = null;
    value = null;
  }
}
