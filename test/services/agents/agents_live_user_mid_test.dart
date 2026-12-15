import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/services/agents_checkpoints.dart';
import 'package:chuk_chat/features/agents/thread/agents_queued_marks.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/agents/widgets/agents_checkpoints_sheet.dart';

import '../../support/fake_relay_controller.dart';

/// CHAT-200: "Fork from here" needs the host's row id of a user message.
/// The replay brings it for history; a message sent live gets it from the
/// host's `user_saved` frame, without a replay.
void main() {
  const String sessionKey = 'thread-fork';
  late FakeRelayController controller;
  late Map<String, String> disk;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ChatModelSelectionService.instance.clearMemoryForTesting();
    await VerboseService.instance.setEnabled(false);
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsLiveUserMids.instance.clear();
    controller = FakeRelayController();
    AgentsRelayLink.instance.bind(controller);
    AgentsRelayLink.instance.sessionKey.value = sessionKey;
    disk = <String, String>{};
    AgentsTaskOutbox.resetForTest();
    AgentsTaskOutbox.read = (String key) async => disk[key];
    AgentsTaskOutbox.write = (String key, String value) async =>
        disk[key] = value;
    AgentsTaskOutbox.delete = (String key) async => disk.remove(key);
    AgentsQueuedMarks.readRows = (String key) => null;
    AgentsQueuedMarks.writeRows = (String key, _) async {};
  });

  tearDown(() async {
    AgentsTaskOutbox.read = null;
    AgentsTaskOutbox.write = null;
    AgentsTaskOutbox.delete = null;
    AgentsQueuedMarks.readRows = null;
    AgentsQueuedMarks.writeRows = null;
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsLiveUserMids.instance.clear();
    ChatOrigin.reset();
  });

  /// Sends [text] the way the chat screen does and plays the host's side:
  /// ack, `user_saved` with [mid], then `done`.
  Future<List<ChatStreamEvent>> sendLive(String text, int mid) async {
    final List<ChatStreamEvent> seen = <ChatStreamEvent>[];
    AgentsChatTransport.sendStreamingChat(
      accessToken: 'token',
      message: text,
      modelId: 'gpt-5',
      providerSlug: 'openai',
      chatId: sessionKey,
    ).listen(seen.add);
    await _drain();
    final String taskId = controller.taskIds.last!;
    controller.emit(
      debugRouteAgentsRelay(
        AgentsRelayTaskAck(
          taskId: taskId,
          status: 'accepted',
          sessionKey: sessionKey,
          runId: 'task-1',
        ),
        sessionKey: sessionKey,
      ),
    );
    controller.emit(
      debugRouteAgentsRelay(
        AgentsRelayUserSaved(
          userMid: mid,
          sessionKey: sessionKey,
          runId: 'run-$mid',
        ),
        sessionKey: sessionKey,
        runId: 'run-$mid',
      ),
    );
    controller.emit(
      debugRouteAgentsRelay(
        const AgentsRelayDone(finalAnswer: 'ok', reason: 'finished'),
        sessionKey: sessionKey,
        runId: 'run-$mid',
      ),
    );
    await _drain();
    return seen;
  }

  test(
    'the live user_saved frame gives the sent message its hostMid',
    () async {
      final Map<String, String> message = <String, String>{
        'sender': 'user',
        'text': 'fork me later',
        'sentAt': DateTime.now().toIso8601String(),
      };
      final List<ChatStreamEvent> seen = await sendLive('fork me later', 815);
      expect(seen.whereType<DoneEvent>(), isNotEmpty);

      expect(AgentsLiveUserMids.instance.claim(sessionKey, message), 815);
      // Written onto the map the screen draws and saves.
      expect(message[kAgentsHostMidKey], '815');
      // Taken once: another message with the same text gets nothing.
      final Map<String, String> other = <String, String>{
        'sender': 'user',
        'text': 'fork me later',
      };
      expect(AgentsLiveUserMids.instance.claim(sessionKey, other), isNull);
    },
  );

  test('an old message with the same text is not taken', () async {
    await sendLive('hello', 42);
    final Map<String, String> yesterday = <String, String>{
      'sender': 'user',
      'text': 'hello',
      'sentAt': DateTime.now()
          .subtract(const Duration(days: 1))
          .toIso8601String(),
    };
    expect(AgentsLiveUserMids.instance.claim(sessionKey, yesterday), isNull);
    expect(yesterday.containsKey(kAgentsHostMidKey), isFalse);
    // An answer row never takes a user row's id.
    final Map<String, String> answer = <String, String>{
      'sender': 'ai',
      'text': 'hello',
    };
    expect(AgentsLiveUserMids.instance.claim(sessionKey, answer), isNull);
  });

  testWidgets('the fork action shows for a live-sent message without a '
      'replay', (WidgetTester tester) async {
    ChatOrigin.agentsEnabled = true;
    final Map<String, String> message = <String, String>{
      'sender': 'user',
      'text': 'branch here',
      'sentAt': DateTime.now().toIso8601String(),
    };
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );
    // Before the host stored the row: no action.
    expect(agentsForkAction(ctx, sessionKey, message), isNull);

    await tester.runAsync(() => sendLive('branch here', 77));
    expect(agentsForkAction(ctx, sessionKey, message), isNotNull);
    expect(message[kAgentsHostMidKey], '77');
  });
}

Future<void> _drain() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
