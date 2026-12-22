// What the app takes the Sidekick's computer for: offline, connecting, too
// old, or ready.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';

class _Client extends Fake implements AgentsRelayClient {
  @override
  final ValueNotifier<AgentsRelayState> state = ValueNotifier<AgentsRelayState>(
    const AgentsRelayState(phase: AgentsRelayPhase.paired),
  );
  @override
  final ValueNotifier<Set<String>> capabilities = ValueNotifier<Set<String>>(
    const <String>{},
  );
  final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];

  @override
  Stream<AgentsRelayInbound> get inbound =>
      const Stream<AgentsRelayInbound>.empty();

  @override
  Future<void> sendControlFrame(Map<String, dynamic> payload) async =>
      sent.add(payload);
}

void main() {
  tearDown(AgentsRelayLink.instance.reset);

  RelayTopicMemoryHost host() {
    final RelayTopicMemoryHost h = RelayTopicMemoryHost(
      null,
      patience: const Duration(milliseconds: 10),
    );
    addTearDown(h.dispose);
    return h;
  }

  test('no link is offline, and a frame does not leave', () async {
    final RelayTopicMemoryHost h = host();
    expect(h.state.value, MemoryHostState.offline);
    await expectLater(
      h.send(<String, dynamic>{}),
      throwsA(isA<AgentsNotConnected>()),
    );
  });

  test('follows the link and what the computer can do', () async {
    final RelayTopicMemoryHost h = host();
    final _Client c = _Client();
    AgentsRelayLink.instance.bind(c);
    expect(h.state.value, MemoryHostState.connecting);
    c.capabilities.value = const <String>{'memory_transfer'};
    expect(h.state.value, MemoryHostState.unsupported);
    c.capabilities.value = const <String>{kTopicMemoryCapability};
    expect(h.state.value, MemoryHostState.ready);
    await h.send(<String, dynamic>{'type': 'memory_topics'});
    expect(c.sent, hasLength(1));
    AgentsRelayLink.instance.unbind();
    expect(h.state.value, MemoryHostState.offline);
  });

  test('a computer that never says what it can do is too old', () async {
    final RelayTopicMemoryHost h = host();
    AgentsRelayLink.instance.bind(_Client());
    expect(h.state.value, MemoryHostState.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.state.value, MemoryHostState.unsupported);
  });
}
