/// Starts the relay dial before the thread view exists (CHAT-444).
///
/// At app start the thread view mounts late: Supabase, the local chats and the
/// first frame come first, and after more than an hour away the session has to
/// be refreshed too. None of that is needed to open the transport. So `main()`
/// calls [start], which reads the device identity and the pairing (both are
/// then in memory for the real dial) and parks an open transport to the relay
/// of the computer used last. A resume calls [resumed] with the pairing it
/// already holds.
///
/// Nothing is sent on that transport: the sign-in is the first frame of the
/// real dial. An account with no paired computer opens nothing.
library;

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/relay/agents_resume_trace.dart';
import 'package:chuk_chat/features/agents/relay/agents_warm_transport.dart';
import 'package:chuk_chat/features/agents/relay/relay_socket.dart';

class AgentsRelayWarmup {
  AgentsRelayWarmup._();

  /// Opens the transport in [resumed]. Null: the production connector. A
  /// widget test drives the thread view with a fake controller and must not
  /// reach the network, so outside the Agents build nothing is opened unless a
  /// test sets this.
  @visibleForTesting
  static RelaySocketConnector? debugConnector;

  /// App start. Never throws; a store that cannot be read costs the head start
  /// and nothing else.
  static Future<void> start({AgentsPairingStore? store}) async {
    if (!kFeatureAgents && debugConnector == null) return;
    AgentsResumeTrace.start(what: 'started');
    final AgentsPairingStore from = store ?? AgentsPairingStore();
    try {
      final AgentsStoredPairing? pairing = await from.loadPairing();
      if (pairing == null) return;
      resumed(pairing);
      await from.loadOrCreateIdentity();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[agents-warmup] skipped: ${error.runtimeType}');
      }
    }
  }

  /// The app is in front again: open a transport next to the check of the old
  /// socket, so that a dead one costs no dial.
  static void resumed(AgentsStoredPairing? pairing) {
    final RelaySocketConnector? connector = debugConnector;
    if (pairing == null || (!kFeatureAgents && connector == null)) return;
    final AgentsCloudRelayAddress? address = AgentsCloudRelayAddress.tryParse(
      pairing.hostUrl,
    );
    final String? host = address?.targetDeviceId;
    if (address == null || host == null) return;
    AgentsWarmTransport.prepare(
      address.dialUri,
      host,
      inner: connector ?? defaultRelaySocketConnector,
    );
  }
}
