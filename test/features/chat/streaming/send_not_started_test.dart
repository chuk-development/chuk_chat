// CHAT-434 rule 4: a send that stops before it reaches the server keeps the
// question in the chat. The placeholder the screen added ends as a failed
// turn with Retry, in plain words; it does not stay "Thinking..." forever.
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_message_handler.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamingMessageHandler handler;
  late List<Map<String, String>> messages;
  final List<(int, String)> finalized = <(int, String)>[];
  final List<int> turnErrors = <int>[];
  final List<String> notices = <String>[];

  setUp(() {
    finalized.clear();
    turnErrors.clear();
    notices.clear();
    messages = <Map<String, String>>[
      <String, String>{'sender': 'user', 'text': 'What is the weather?'},
      <String, String>{'sender': 'ai', 'text': 'Thinking...'},
    ];
    handler = StreamingMessageHandler()
      ..onMessageFinalize =
          (int i, String content, String reasoning, String c, double? tps) {
            finalized.add((i, content));
          }
      ..onTurnError = (String c, int i, String error, String? code) {
        turnErrors.add(i);
      }
      ..onShowSnackBar = notices.add;
  });

  tearDown(() => handler.dispose());

  Future<void> send({
    bool offline = false,
    List<AttachedFile> files = const <AttachedFile>[],
    String? continuePriorText,
  }) => handler.sendMessage(
    userInput: 'What is the weather?',
    attachedFiles: files,
    selectedModelId: 'test/model',
    selectedProviderSlug: null,
    messages: messages,
    systemPrompt: null,
    activeChatId: 'chat-1',
    placeholderIndex: 1,
    getProviderSlug: () async => null,
    isOffline: offline,
    continuePriorText: continuePriorText,
  );

  test('offline: the placeholder ends as a failed turn, the question '
      'stays', () async {
    await send(offline: true);

    expect(finalized, hasLength(1));
    final (int index, String text) = finalized.single;
    expect(index, 1);
    expect(text, startsWith('> [!$kTurnErrorAlertType]'));
    expect(text, contains('no internet connection'));
    expect(turnErrors, <int>[1]);
    expect(notices.single, contains('not sent'));
    // The question itself is untouched.
    expect(messages.first['text'], 'What is the weather?');
  });

  test('an upload still running ends the placeholder the same way', () async {
    await send(
      files: <AttachedFile>[
        AttachedFile(id: 'f1', fileName: 'a.pdf', isUploading: true),
      ],
    );

    expect(finalized.single.$1, 1);
    expect(finalized.single.$2, contains('still uploading'));
    expect(turnErrors, <int>[1]);
  });

  test('a continuation keeps the answer it continues', () async {
    messages[1] = <String, String>{'sender': 'ai', 'text': 'Half an answer'};
    await send(offline: true, continuePriorText: 'Half an answer');

    expect(finalized, isEmpty);
    expect(turnErrors, isEmpty);
    expect(messages[1]['text'], 'Half an answer');
    expect(notices, hasLength(1));
  });
}
