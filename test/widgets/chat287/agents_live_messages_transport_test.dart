// CHAT-287: the stream writes every message of a run into one text; the run
// ledger keeps where each one ends, so the bubble can draw each note as its
// own bubble. Two notes the agent sent while it worked were one bubble.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/agents/activity/agents_live_status.dart';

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

  test(
    'the first tool pass echoed as a note appears once while running',
    () async {
      final List<ChatStreamEvent> seen = <ChatStreamEvent>[];
      final sub = AgentsChatTransport.sendStreamingChat(
        accessToken: 'token',
        message: 'save it',
        modelId: 'm',
        providerSlug: 'p',
        chatId: sessionKey,
      ).listen(seen.add);
      addTearDown(sub.cancel);
      await _drain();
      for (final event in const <AgentsRelayInbound>[
        AgentsRelayDelta('I will save '),
        AgentsRelayDelta('the file.  '),
        AgentsRelayMessage('I will save the file.'),
        AgentsRelayTool('write_file', exitCode: 0),
      ]) {
        controller.emit(event);
        await _drain();
      }

      final run = AgentsRunLedger.instance.runFor(sessionKey)!;
      expect(run.running, isTrue);
      expect(run.liveMessages, ['I will save the file.\n\n']);
      expect(
        seen.whereType<ContentEvent>().map((e) => e.text),
        run.liveMessages,
      );

      // A different note also replaces the draft, without comparing text.
      controller.emit(const AgentsRelayDelta('I will save the file.'));
      controller.emit(const AgentsRelayMessage('Checking the result.'));
      await _drain();
      expect(run.liveMessages, [
        'I will save the file.\n\n',
        'Checking the result.\n\n',
      ]);
      controller.emit(const AgentsRelayDone(reason: 'finished'));
      await _drain();
      expect(seen.whereType<ContentEvent>(), hasLength(2));
    },
  );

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
    expect(said, ['Checking the prices.\n\n', 'Building the price check.\n\n']);
    // A legacy host can finish without a separate final answer.
    controller.emit(const AgentsRelayDone(reason: 'finished'));
    await _drain();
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

    await sub.cancel();
  });
}
