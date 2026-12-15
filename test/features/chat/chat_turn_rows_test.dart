import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/controllers/chat_turn_rows.dart';
import 'package:chuk_chat/features/chat/controllers/restore_transcript.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/chat/composer/dictation_tracker.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager_base.dart';

class _Streams extends StreamingManagerBase {
  List<Map<String, dynamic>>? snapshot;
  int index = 0;
  bool consumed = false;

  @override
  bool hasCompletedStream(String chatId) => !consumed;
  @override
  void consumeCompletedStream(String chatId) => consumed = true;
  @override
  List<Map<String, dynamic>>? getBackgroundMessages(String chatId) => snapshot;
  @override
  int getStreamingMessageIndex(String chatId) => index;
  @override
  String getBufferedContent(String chatId) => 'answer';
}

void main() {
  test('restore prefers the stream snapshot including the missing answer', () {
    final streams = _Streams()
      ..snapshot = [
        {'sender': 'user', 'text': 'question'},
        {'sender': 'ai', 'text': 'answer', 'tps': 12, 'reasoning': null},
      ];
    final rows = [
      {'sender': 'user', 'text': 'question'},
    ];
    expect(
      restoreTranscript(
        rows,
        streams: streams,
        chatId: 'A',
        turnRunning: false,
      ),
      isFalse,
    );
    expect(rows.last, {'sender': 'ai', 'text': 'answer', 'tps': '12'});
    expect(streams.consumed, isTrue);
  });

  test('a buffer survives an invalid index until it can be applied', () {
    final streams = _Streams()..index = -1;
    final rows = [
      {'sender': 'ai', 'text': 'old'},
    ];
    restoreTranscript(rows, streams: streams, chatId: 'A', turnRunning: false);
    expect(rows.single['text'], 'old');
    expect(streams.consumed, isFalse);
    streams.index = 0;
    restoreTranscript(rows, streams: streams, chatId: 'A', turnRunning: false);
    expect(rows.single['text'], 'answer');
    expect(streams.consumed, isTrue);
  });

  test(
    'prepared image paths win and document resend data omits local paths',
    () {
      final row = userTurnRow(
        text: 'hello',
        modelId: 'm',
        provider: 'p',
        fromComposer: true,
        files: [
          AttachedFile(
            id: 'a',
            fileName: 'notes',
            markdownContent: 'markdown',
            localPath: '/private',
          ),
          AttachedFile(
            id: 'b',
            fileName: 'photo',
            isImage: true,
            encryptedImagePath: 'old',
          ),
        ],
        images: ['prepared'],
      );
      expect(jsonDecode(row['images']!), ['prepared']);
      expect(jsonDecode(row['attachments']!), [
        {'fileName': 'notes', 'markdownContent': 'markdown'},
      ]);
      expect(row['attachedFilesJson'], isNot(contains('/private')));
      expect(jsonDecode(row['attachedFilesJson']!), hasLength(2));
    },
  );

  test('a synthetic send never takes the next dictation mark', () {
    DictationTracker.instance.record('hello');
    addTearDown(DictationTracker.instance.clear);
    Map<String, String> send(bool composer) => userTurnRow(
      text: 'hello',
      modelId: 'm',
      provider: 'p',
      fromComposer: composer,
      files: [],
      images: null,
    );
    expect(isVoiceInput(send(false)), isFalse);
    expect(isVoiceInput(send(true)), isTrue);
    expect(isVoiceInput(send(true)), isFalse);
  });

  test('an edit can discard only one answer or the whole tail', () {
    for (final all in [true, false]) {
      final rows = [
        {'sender': 'user'},
        {'sender': 'ai', 'messageId': 'one'},
        {'sender': 'user', 'messageId': 'user'},
        {'sender': 'ai', 'messageId': 'two'},
      ];
      final cut = DiscardedTurns.cut(
        rows,
        0,
        clearMessagesBelow: all,
        removeFollowingAssistant: true,
      );
      expect(rows, hasLength(all ? 1 : 3));
      expect(cut.messageIds, all ? {'one', 'two'} : {'one'});
    }
  });

  test('a stale edit never resumes in a different or reloaded chat', () {
    final row = {'sender': 'user', 'text': 'question'};
    final rows = [row];
    final edit = EditTarget('A', 0, rows);
    expect(edit.stillCurrent('A', rows), isTrue);
    expect(edit.stillCurrent('B', rows), isFalse);
    expect(edit.stillCurrent('A', []), isFalse);
    expect(edit.stillCurrent('A', [Map.of(row)]), isFalse);
    expect(
      edit.stillCurrent('A', [
        row,
        {'sender': 'ai'},
      ]),
      isFalse,
    );
    row['text'] = 'newer edit';
    expect(edit.stillCurrent('A', rows), isFalse);
  });

  test('only turns with persisted messages or artifacts need rollback', () {
    bool needsRollback(Map<String, String> answer) => DiscardedTurns.cut(
      [
        {'sender': 'user'},
        answer,
      ],
      0,
      clearMessagesBelow: true,
      removeFollowingAssistant: true,
    ).needsRollback;
    expect(needsRollback({'sender': 'ai'}), isFalse);
    expect(needsRollback({'sender': 'ai', 'messageId': 'answer'}), isTrue);
    expect(
      needsRollback({
        'sender': 'ai',
        'toolCalls':
            '[{"name":"artifact_manager","arguments":{"artifact_id":"page"}}]',
      }),
      isTrue,
    );
  });

  test('cancel preserves partial answers and never marks a user row', () {
    for (final text in ['Thinking...', 'partial']) {
      final rows = [
        {'sender': 'ai', 'text': text},
      ];
      markAnswerCancelled(rows);
      markAnswerCancelled(rows);
      expect(
        rows.single['text'],
        text == 'partial' ? 'partial\n\n[Response cancelled]' : '[Cancelled]',
      );
      rows.add({'sender': 'user', 'text': 'hello'});
      markAnswerCancelled(rows);
      expect(rows.last['text'], 'hello');
    }
  });
}
