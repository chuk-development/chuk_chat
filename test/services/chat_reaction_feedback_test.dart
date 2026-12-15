// CHAT-288 (docs/REACTIONS.md): a reaction on an agent message is feedback
// the agent reads on its next turn; the agent's own reaction is a frame.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/chat/services/chat_reaction_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ChatReactionService.instance;
  const chat = 'local:agent-1';

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    service.clearMemoryForTesting();
    await service.load(chat, userId: 'u1');
  });

  test('a reaction on an agent message goes on the next task, once', () async {
    await service.toggle(
      chat,
      'id:m1',
      '👎',
      userId: 'u1',
      feedbackText: 'Here is the draft\nfor the tweet.',
    );
    expect(service.takeFeedback(chat, userId: 'u1'), <Map<String, String>>[
      <String, String>{
        'emoji': '👎',
        'excerpt': 'Here is the draft for the tweet.',
      },
    ]);
    // Taken: the next task carries nothing.
    expect(service.takeFeedback(chat, userId: 'u1'), isEmpty);
    // The badge stays.
    expect(service.peek(chat, 'id:m1', userId: 'u1'), '👎');
  });

  test('the newest state wins; a reaction taken back tells nothing', () async {
    await service.toggle(chat, 'id:m1', '👍', userId: 'u1', feedbackText: 'a');
    await service.toggle(chat, 'id:m1', '🔥', userId: 'u1', feedbackText: 'a');
    await service.toggle(chat, 'id:m2', '👎', userId: 'u1', feedbackText: 'b');
    await service.toggle(chat, 'id:m2', '👎', userId: 'u1', feedbackText: 'b');
    expect(service.takeFeedback(chat, userId: 'u1'), <Map<String, String>>[
      <String, String>{'emoji': '🔥', 'excerpt': 'a'},
    ]);
  });

  test('a reaction on the user\'s own message is no feedback', () async {
    await service.toggle(chat, 'id:u1', '😂', userId: 'u1');
    expect(service.takeFeedback(chat, userId: 'u1'), isEmpty);
    expect(service.peek(chat, 'id:u1', userId: 'u1'), '😂');
  });

  test('the queue survives a restart of the app', () async {
    await service.toggle(chat, 'id:m1', '❤️', userId: 'u1', feedbackText: 'x');
    service.clearMemoryForTesting();
    await service.load(chat, userId: 'u1');
    expect(service.takeFeedback(chat, userId: 'u1').single['emoji'], '❤️');
  });

  test('the excerpt is one line of at most 80 characters', () {
    final String long = List<String>.filled(40, 'word').join(' ');
    final String excerpt = ChatReactionService.feedbackExcerpt(long);
    expect(excerpt.length, ChatReactionService.kFeedbackExcerptChars);
    expect(excerpt, endsWith('…'));
    expect(ChatReactionService.feedbackExcerpt('  a \n b  '), 'a b');
  });

  test('the agent\'s live reaction is set, and cleared', () {
    var calls = 0;
    void listener() => calls++;
    service.addListener(listener);
    addTearDown(() => service.removeListener(listener));
    service.setLiveAgentReaction(chat, '👀');
    expect(service.liveAgentReaction(chat), '👀');
    service.setLiveAgentReaction(chat, '👀'); // no change, no rebuild
    service.setLiveAgentReaction(chat, null);
    expect(service.liveAgentReaction(chat), isNull);
    expect(calls, 2);
  });

  test('the agent reaction frame', () {
    final AgentsRelayReaction? live = AgentsRelayReaction.fromPayload(
      <String, dynamic>{
        'type': 'reaction',
        'emoji': ' ❤️ ',
        'target': 'user',
        'session_key': chat,
        'run_id': 'run-9',
        'sent_at': 1765400000.0,
      },
    );
    expect(live, isNotNull);
    expect(live!.emoji, '❤️');
    expect(live.replay, isFalse);
    expect(live.sessionKey, chat);
    expect(live.runId, 'run-9');

    final AgentsRelayReaction? replayed = AgentsRelayReaction.fromPayload(
      <String, dynamic>{
        'type': 'reaction',
        'emoji': '✅',
        'replay': true,
        'mid': 12,
      },
    );
    expect(replayed!.replay, isTrue);
    expect(replayed.mid, 12);

    expect(
      AgentsRelayReaction.fromPayload(<String, dynamic>{'type': 'reaction'}),
      isNull,
    );
  });
}
