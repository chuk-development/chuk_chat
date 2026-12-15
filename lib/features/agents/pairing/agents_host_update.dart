/// Signed automatic updates of the Agents host, as the app sees them
/// (CHAT-263, docs/agents/HOST_UPDATES.md).
///
/// The host says in `host_route` which release it runs (`host_release`:
/// version, latest, update_available, policy, managed, state) and names
/// the capability `host_update`. It also sends `host_update_status` when
/// something changes and as the answer to a `host_update` frame.
///
/// The app can only ask: [requestInstall] sends
/// `{"type": "host_update", "action": "install"}` — install the latest
/// release the host itself finds and verifies. The app never sends a
/// version, a URL, code or a key; the host would ignore them anyway.
library;

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/services/agents_permissions_service.dart'
    show AgentsControlFrameSender;
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';

/// The capability a host names when it takes `host_update` frames.
const String kHostUpdateCapability = 'host_update';

/// The oldest host release this app works well with. A host below it gets
/// the banner even when it found no newer release itself. Raise it when the
/// app starts to depend on a newer host.
const String kAgentsMinHostVersion = '0.0.0';

/// `MAJOR.MINOR.PATCH` compare; anything unparsable counts as 0.0.0.
int compareHostVersions(String a, String b) {
  List<int> parts(String v) {
    final List<String> p = v.split('.');
    if (p.length != 3) return const <int>[0, 0, 0];
    return <int>[for (final String s in p) int.tryParse(s) ?? 0];
  }

  final List<int> x = parts(a);
  final List<int> y = parts(b);
  for (int i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return 0;
}

/// What the primary host said last about its release.
@immutable
class AgentsHostRelease {
  const AgentsHostRelease({
    required this.version,
    this.latest,
    this.updateAvailable = false,
    this.policy = 'auto',
    this.managed = false,
    this.state = '',
    this.lastResultOk,
    this.lastResultTo,
  });

  final String version;
  final String? latest;
  final bool updateAvailable;
  final String policy;

  /// A cloud computer: it always updates by itself.
  final bool managed;

  /// `available`, `waiting_idle`, `downloading`, `installing`,
  /// `restarting`, `checking_health`, `up_to_date`, `rolled_back`,
  /// `failed`, `no_keys`, `disabled`, ...
  final String state;
  final bool? lastResultOk;
  final String? lastResultTo;

  static AgentsHostRelease? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? version = raw['version'];
    if (version is! String || version.isEmpty) return null;
    final Object? latest = raw['latest'];
    final Object? last = raw['last_result'];
    return AgentsHostRelease(
      version: version,
      latest: latest is String && latest.isNotEmpty ? latest : null,
      updateAvailable: raw['update_available'] == true,
      policy: raw['policy'] == 'ask' ? 'ask' : 'auto',
      managed: raw['managed'] == true,
      state: raw['state'] is String ? raw['state'] as String : '',
      lastResultOk: last is Map && last['ok'] is bool
          ? last['ok'] as bool
          : null,
      lastResultTo: last is Map && last['to'] is String
          ? last['to'] as String
          : null,
    );
  }

  bool get belowMinimum =>
      compareHostVersions(version, kAgentsMinHostVersion) < 0;

  /// The banner shows: a newer signed release exists, or this app needs
  /// a newer host than the one it talks to.
  bool get needsUpdate =>
      state != 'disabled' && (updateAvailable || belowMinimum);

  /// The host is busy with the update: the button would do nothing new.
  bool get inProgress => const <String>{
    'downloading',
    'installing',
    'restarting',
    'checking_health',
  }.contains(state);

  /// The last update ended in a rollback (the host is still on [version]).
  bool get lastFailed => lastResultOk == false && state == 'rolled_back';
}

Future<void> _sendOverRelay(Map<String, dynamic> payload) async {
  final Object? controller = AgentsRelayLink.instance.controller.value;
  if (controller is! AgentsRelayClient) {
    throw StateError('Not connected to the host');
  }
  await controller.sendControlFrame(payload);
}

/// The primary computer's release, fed by the relay client.
class AgentsHostUpdates extends ChangeNotifier {
  AgentsHostUpdates({AgentsControlFrameSender? send})
    : _send = send ?? _sendOverRelay;

  static final AgentsHostUpdates instance = AgentsHostUpdates();

  final AgentsControlFrameSender _send;
  AgentsHostRelease? _release;
  bool _capable = false;
  bool _requested = false;

  AgentsHostRelease? get release => _release;

  /// The host takes `host_update` frames.
  bool get capable => _capable;

  /// The user pressed the button and the host has not answered yet.
  bool get requested => _requested;

  /// One decrypted host payload. Reads only `host_route` and
  /// `host_update_status`; everything else is ignored.
  void ingest(Map<String, dynamic> payload) {
    final Object? type = payload['type'];
    if (type == 'host_route') {
      final Object? caps = payload['capabilities'];
      final bool capable = caps is List && caps.contains(kHostUpdateCapability);
      final AgentsHostRelease? release = AgentsHostRelease.fromJson(
        payload['host_release'],
      );
      if (capable == _capable && release == _release && release == null) {
        return;
      }
      _capable = capable;
      _release = release;
      notifyListeners();
    } else if (type == 'host_update_status') {
      final AgentsHostRelease? release = AgentsHostRelease.fromJson(payload);
      if (release == null) return;
      _capable = true;
      _release = release;
      _requested = false;
      notifyListeners();
    }
  }

  /// "Install the latest signed release". Only the action word goes out.
  Future<void> requestInstall() async {
    _requested = true;
    notifyListeners();
    try {
      await _send(<String, dynamic>{
        'type': 'host_update',
        'action': 'install',
      });
    } catch (_) {
      _requested = false;
      notifyListeners();
      rethrow;
    }
  }

  /// Test seam: forget everything.
  @visibleForTesting
  void reset() {
    _release = null;
    _capable = false;
    _requested = false;
    notifyListeners();
  }
}
