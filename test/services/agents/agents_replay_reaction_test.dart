// CHAT-288 (docs/REACTIONS.md): a replayed `reaction` puts the agent's emoji
// on the user's message of its run, and it stays after a reload.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/models/content_block.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/agents/agents_relay_client.dart';
import 'package:chuk_chat/services/agents/agents_relay_link.dart';
import 'package:chuk_chat/services/agents/agents_replay_loader.dart';
import 'package:chuk_chat/services/agents/agents_run_ledger.dart';
import 'package:chuk_chat/services/image_storage_service.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';

import '../../support/fake_relay_controller.dart';

void main() {
  ChatOrigin.agentsEnabled = true;
  ContentBlock.decodesFileBlocks = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  const sessionKey = 'thread-1';
  final loader = AgentsReplayLoader.instance;
  late FakeRelayController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      kReplayRepeatRepairKey: true,
      kReplayFileRepairKey: true,
    });
    loader.reset();
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsRunLedger.storeFileBytes = ImageStorageService.uploadLocalBlob;
    await ChatStorageService.reset();
    controller = FakeRelayController();
    AgentsRelayLink.instance.bind(controller);
    AgentsRelayLink.instance.sessionKey.value = sessionKey;
    loader.attach();
  });

  tearDown(() async {
    loader.reset();
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    AgentsRunLedger.storeFileBytes = ImageStorageService.uploadEncryptedImage;
    await ChatStorageService.reset();
  });

  test('the agent reaction lands on the user row of its run', () async {
    loader.expect(sessionKey);
    for (final AgentsRelayInbound event in const <AgentsRelayInbound>[
      AgentsRelayRunState(sessionKey: sessionKey, state: 'idle'),
      AgentsRelayUser('first', mid: 1),
      AgentsRelayDelta('one', replay: true, mid: 2),
      AgentsRelayUser('thanks!', mid: 3),
      AgentsRelayReaction('❤️', replay: true, mid: 4),
      AgentsRelayDone(reason: 'replay', replay: true),
    ]) {
      controller.emit(event);
    }
    // The loader commits through async storage: wait for the rows, not for
    // a fixed number of turns (a loaded machine needs more).
    for (var i = 0; i < 300; i++) {
      final chat = ChatStorageService.getChatById(sessionKey);
      if (chat != null && chat.isFullyLoaded && chat.messages.length >= 3) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final chat = ChatStorageService.getChatById(sessionKey);
    expect(chat, isNotNull);
    final rows = chat!.messages.map((m) => m.toJson()).toList();
    expect(rows.map((r) => r['text']).toList(), <String>[
      'first',
      'one',
      'thanks!',
    ]);
    expect(rows[0]['agentReaction'], isNull);
    expect(rows[2]['agentReaction'], '❤️');
  });
}
