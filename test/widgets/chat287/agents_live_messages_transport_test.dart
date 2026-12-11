// CHAT-287: the stream writes every message of a run into one text; the run
// ledger keeps where each one ends, so the bubble can draw each note as its
// own bubble. Two notes the agent sent while it worked were one bubble.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/models/chat_stream_event.dart';
import 'package:chuk_chat/services/agents/agents_chat_transport.dart';
import 'package:chuk_chat/services/agents/agents_relay_client.dart';
import 'package:chuk_chat/services/agents/agents_relay_link.dart';
import 'package:chuk_chat/services/agents/agents_run_ledger.dart';
import 'package:chuk_chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/services/settings/verbose_service.dart';
import 'package:chuk_chat/widgets/agent_activity/agents_live_status.dart';

import '../../support/fake_relay_controller.dart';

Future<void> _drain() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const String sessionKey = 'thread-287';
  late FakeRelayController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ChatModelSelectionService.instance.clearMemoryForTesting();
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    controller = FakeRelayController();
    AgentsRelayLink.instance.bind(controller);
    AgentsRelayLink.instance.sessionKey.value = sessionKey;
  });

  tearDown(() {
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
  });

  test('two notes and a pass: three messages, and the text splits into '
      'them', () async {
    final List<ChatStreamEvent> seen = <ChatStreamEvent>[];
    final sub = AgentsChatTransport.sendStreamingChat(
      accessToken: 'token',
      message: 'add a price check to the routine',
      modelId: 'm',
      providerSlug: 'p',
      chatId: sessionKey,
    ).listen(seen.add);
    await _drain();
    for (final AgentsRelayInbound event in const <AgentsRelayInbound>[
      AgentsRelayMessage('Checking the prices.'),
      AgentsRelayTool('list_automations', exitCode: 0),
      AgentsRelayMessage('Building the price check.'),
      AgentsRelayDelta('Done: '),
      AgentsRelayDelta('the routine checks prices.'),
      AgentsRelayTool('run_command', arguments: 'ls', exitCode: 0),
    ]) {
      controller.emit(event);
      await _drain();
    }

    final List<String> said = AgentsRunLedger.instance
        .runFor(sessionKey)!
        .liveMessages;
    expect(said, <String>[
      'Checking the prices.\n\n',
      'Building the price check.\n\n',
      'Done: the routine checks prices.',
    ]);
    final String text = seen
        .whereType<ContentEvent>()
        .map((ContentEvent e) => e.text)
        .join();
    expect(agentsSplitLiveText(text, said), <String>[
      'Checking the prices.',
      'Building the price check.',
      'Done: the routine checks prices.',
    ]);

    controller.emit(const AgentsRelayDone(reason: 'finished'));
    await _drain();
    await sub.cancel();
  });
}
