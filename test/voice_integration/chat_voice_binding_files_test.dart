// Files the Agents host sends during a call (W1-W3 of
// docs/agents/VOICE_WITH_TOOLS.md): they land on the call stage at once,
// and the task result names them for the worker.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/voice/chat_voice_binding.dart';
import 'package:chuk_chat/features/chat/voice/voice_task_delegates.dart';
import 'package:chuk_chat/features/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/features/voice/voice_call_controller.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';

SandboxArtifactPayload _file(String path, String name, String mime) =>
    SandboxArtifactPayload(
      storagePath: path,
      filename: name,
      mime: mime,
      sizeBytes: 2048,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('host files go on the stage at once and into the task result', () async {
    final VoiceCallController controller = VoiceCallController.forTesting();
    final ChangeNotifier ledger = ChangeNotifier();
    final List<SandboxArtifactPayload> files = <SandboxArtifactPayload>[
      _file('blob/old', 'old.png', 'image/png'),
    ];
    final ChatVoiceBinding binding = ChatVoiceBinding(
      controller: controller,
      currentChatId: () => 'chat-a',
      isAgentsScreen: false,
      isOffline: () => false,
      messages: () => <Map<String, String>>[
        <String, String>{'sender': 'user', 'text': 'make a picture'},
        <String, String>{'sender': 'ai', 'text': 'Done.'},
      ],
      isBusy: () => false,
      // The chat starts the turn at row 1 at once.
      send: (String text, VoiceTurnStarted onStarted) async {
        onStarted('chat-a', 1);
      },
      onRecordsChanged: () {},
      liveFiles: ledger,
      liveFilesOf: (String chatId) => chatId == 'chat-a' ? files : const [],
    );
    addTearDown(binding.dispose);
    controller.debugSetState(phase: VoiceCallPhase.live, chatId: 'chat-a');
    final VoiceTurnDelegate delegate = binding.debugAdoptDelegate();
    final List<VoiceTaskResult> results = <VoiceTaskResult>[];
    delegate.results.listen(results.add);
    await delegate.startTask('render the hall');
    await pumpEventQueue();

    // A file from before the call stays off the stage.
    ledger.notifyListeners();
    expect(controller.cards, isEmpty);

    files
      ..add(_file('blob/hall', 'hall.png', 'image/png'))
      ..add(_file('blob/zip', 'hall.zip', 'application/zip'));
    ledger.notifyListeners();
    ledger.notifyListeners(); // a second notify adds nothing twice
    expect(controller.cards.map((VoiceCard c) => c.kind), <String>[
      'image',
      'file',
    ]);
    expect(controller.cards.first.text('storagePath'), 'blob/hall');

    binding.completeTurn('chat-a', 1, 'Done.');
    await pumpEventQueue();
    expect(results, hasLength(1));
    final String result = results.single.result;
    expect(result, contains('SHOWN:{"kind":"image","name":"hall.png"'));
    expect(result, contains('SHOWN:{"kind":"file","name":"hall.zip"'));
    expect(result, isNot(contains('old.png')));
    expect(result.trim().endsWith('Done.'), isTrue);
  });

  test('a file arriving while no call is live is not shown', () {
    final VoiceCallController controller = VoiceCallController.forTesting();
    final ChangeNotifier ledger = ChangeNotifier();
    final List<SandboxArtifactPayload> files = <SandboxArtifactPayload>[];
    final ChatVoiceBinding binding = ChatVoiceBinding(
      controller: controller,
      currentChatId: () => 'chat-a',
      isAgentsScreen: false,
      isOffline: () => false,
      messages: () => const <Map<String, String>>[],
      isBusy: () => false,
      send: (String text, VoiceTurnStarted onStarted) async {},
      onRecordsChanged: () {},
      liveFiles: ledger,
      liveFilesOf: (_) => files,
    );
    addTearDown(binding.dispose);
    files.add(_file('blob/a', 'a.zip', 'application/zip'));
    ledger.notifyListeners();
    expect(controller.cards, isEmpty);
  });

  test('result lines go before the answer, so a cut keeps them', () {
    final String text = ChatVoiceBinding.resultWithCards('The answer.', [
      VoiceCard(
        id: 'u',
        kind: 'image',
        title: 'Image',
        at: DateTime.utc(2026),
        data: const <String, dynamic>{'url': 'https://cdn.example/a.png'},
      ),
    ]);
    final List<String> lines = text.split('\n');
    expect(lines.first, startsWith('IMAGE:'));
    expect(lines[1], 'SHOWN:{"kind":"image"}');
    expect(lines.last, 'The answer.');
    expect(ChatVoiceBinding.resultWithCards('Plain.', const []), 'Plain.');
  });
}
