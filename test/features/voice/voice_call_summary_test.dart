import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/services/chat_history_builder.dart';
import 'package:chuk_chat/features/chat/storage/chat_payload_codec.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/features/model_selection/services/provider_resolution_service.dart';
import 'package:chuk_chat/features/voice/services/voice_call_summary_service.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_call_summary.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 14, 10);

VoiceCallRecord _record({
  List<VoiceTurn>? turns,
  String? summary,
  List<String> openTasks = const <String>[],
  VoiceSummaryState state = VoiceSummaryState.none,
}) => VoiceCallRecord(
  chatId: 'chat-1',
  mode: VoiceCallMode.chat,
  startedAt: _t0,
  endedAt: _t0.add(const Duration(minutes: 3)),
  turns:
      turns ??
      <VoiceTurn>[
        VoiceTurn(
          role: 'user',
          text: 'Book a table for two at Luigi on Friday',
          at: _t0,
          isFinal: true,
        ),
        VoiceTurn(
          role: 'assistant',
          text: 'Secret transcript line',
          at: _t0.add(const Duration(seconds: 5)),
          isFinal: true,
        ),
      ],
  summary: summary,
  openTasks: openTasks,
  summaryState: state,
);

void main() {
  test('summaries use Auto for the built-in DeepSeek model', () async {
    addTearDown(ProviderResolutionService.resetForTesting);
    ProviderResolutionService.loadCatalogue = () async => [
      {
        'id': ChatProfileService.builtinModelId,
        'providers': [
          {
            'slug': 'slow',
            'pricing': {'prompt': 2, 'completion': 2},
          },
          {
            'slug': 'auto-choice',
            'pricing': {'prompt': 1, 'completion': 1},
          },
        ],
      },
    ];
    ProviderResolutionService.refreshCatalogue = () async =>
        fail('unexpected refresh');
    final route = await VoiceCallSummaryService.summaryRoute();
    expect(route?.modelId, ChatProfileService.builtinModelId);
    expect(route?.providerSlug, 'auto-choice');
  });

  group('parseVoiceCallSummary', () {
    test('reads plain JSON', () {
      final VoiceCallSummary s = parseVoiceCallSummary(
        '{"summary": "We talked about dinner.", '
        '"open_tasks": ["Book Luigi for two on Friday"]}',
      )!;
      expect(s.summary, 'We talked about dinner.');
      expect(s.openTasks, <String>['Book Luigi for two on Friday']);
    });

    test('reads JSON in a code fence and with words around it', () {
      final VoiceCallSummary fenced = parseVoiceCallSummary(
        'Here:\n```json\n{"summary": "A", "open_tasks": []}\n```',
      )!;
      expect(fenced.summary, 'A');
      expect(fenced.openTasks, isEmpty);
      final VoiceCallSummary around = parseVoiceCallSummary(
        'Sure! {"summary": "B", "open_tasks": ["x"]} Done.',
      )!;
      expect(around.summary, 'B');
      expect(around.openTasks, <String>['x']);
    });

    test('takes odd task shapes, drops empties and duplicates, caps', () {
      final VoiceCallSummary s = parseVoiceCallSummary(
        jsonEncode(<String, Object>{
          'summary': ' S ',
          'openTasks': <Object>[
            'a',
            '  ',
            'a',
            7,
            <String, int>{'task': 42},
            <String, String>{'task': 'b'},
            for (int i = 0; i < 20; i++) 'n$i',
          ],
        }),
      )!;
      expect(s.summary, 'S');
      expect(s.openTasks.take(2), <String>['a', 'b']);
      expect(s.openTasks, hasLength(kVoiceSummaryMaxOpenTasks));
      final VoiceCallSummary one = parseVoiceCallSummary(
        '{"summary": "S", "open_tasks": "call mum"}',
      )!;
      expect(one.openTasks, <String>['call mum']);
    });

    test('prose without JSON is a summary and never hands work over', () {
      final VoiceCallSummary s = parseVoiceCallSummary(
        'The user asked about the weather.',
      )!;
      expect(s.summary, 'The user asked about the weather.');
      expect(s.openTasks, isEmpty);
    });

    test('nothing usable is null', () {
      expect(parseVoiceCallSummary(''), isNull);
      expect(parseVoiceCallSummary('   '), isNull);
      expect(
        parseVoiceCallSummary('{"summary": "", "open_tasks": []}'),
        isNull,
      );
      expect(parseVoiceCallSummary('{"summary": "unclosed'), isNull);
    });
  });

  group('the call in the chat', () {
    test('a summary is made only when the user said something', () {
      expect(voiceCallHasUserTurn(_record()), isTrue);
      expect(
        voiceCallHasUserTurn(
          _record(
            turns: <VoiceTurn>[
              VoiceTurn(role: 'assistant', text: 'Hi', at: _t0, isFinal: true),
              VoiceTurn(role: 'user', text: ' ', at: _t0, isFinal: true),
            ],
          ),
        ),
        isFalse,
      );
    });

    test('the request carries the call as data, with task results', () {
      final String request = buildVoiceSummaryRequest(
        _record(),
        const <VoiceDelegatedTask>[
          VoiceDelegatedTask(task: 'Find Luigi', ok: true, result: 'Found'),
          VoiceDelegatedTask(task: 'Mail Anna'),
        ],
      );
      final Map<String, dynamic> data = jsonDecode(
        request.substring(request.indexOf('{')),
      ) as Map<String, dynamic>;
      expect(data['duration_seconds'], 180);
      expect((data['transcript'] as List).first['speaker'], 'user');
      final List<dynamic> tasks = data['delegated_tasks'] as List<dynamic>;
      expect(tasks[0]['status'], 'done');
      expect(tasks[0]['result'], 'Found');
      expect(tasks[1]['status'], 'running');
    });

    test('the history text is the summary, never the transcript', () {
      final VoiceCallRecord done = _record(
        summary: 'Dinner plans.',
        openTasks: <String>['Book Luigi'],
        state: VoiceSummaryState.done,
      );
      final String text = voiceCallHistoryText(done);
      expect(text, contains('Dinner plans.'));
      expect(text, contains('- Book Luigi'));
      expect(text, isNot(contains('Secret transcript line')));
      expect(
        voiceCallHistoryText(_record(state: VoiceSummaryState.pending)),
        '[Voice call, 3 min. Summary pending.]',
      );
    });

    test('a takeover message exists only when requests are open', () {
      expect(
        voiceTakeoverMessageText(_record(summary: 'S', openTasks: const [])),
        isNull,
      );
      final String text = voiceTakeoverMessageText(
        _record(summary: 'S', openTasks: <String>['Book Luigi']),
      )!;
      expect(text, startsWith(kVoiceCallMarker));
      expect(text, contains('S'));
      expect(text, contains('- Book Luigi'));
    });

    test('the stored title omits metadata and open tasks', () {
      final row = voiceCallRow(
        _record(
          summary: 'Planung für Freitag',
          openTasks: ['Details'],
          state: VoiceSummaryState.done,
        ),
      );
      final msg = ChatMessage.fromJson({...row, 'role': 'user'});
      expect(
        ChatStorageCrud.extractTitleFromMessages([msg]),
        'Planung für Freitag',
      );
      expect(
        ChatStorageCrud.extractTitleFromMessages([
          ChatMessage(role: 'user', text: 'Original'),
          msg,
        ]),
        'Original',
      );
    });

    test('the row round-trips the record with its summary state', () {
      final VoiceCallRecord rec = _record(
        summary: 'S',
        openTasks: <String>['t'],
        state: VoiceSummaryState.done,
      ).copyWith(takeover: VoiceTakeoverState.pending);
      final Map<String, String> row = voiceCallRow(rec);
      expect(row['sender'], 'user');
      expect(row['messageId'], voiceCallMessageId(rec));
      final VoiceCallRecord back = voiceCallRecordOfRow(row)!;
      expect(back.summary, 'S');
      expect(back.openTasks, <String>['t']);
      expect(back.summaryState, VoiceSummaryState.done);
      expect(back.takeover, VoiceTakeoverState.pending);
      expect(back.turns, hasLength(2));
      expect(voiceCallRecordOfRow(<String, String>{'text': 'x'}), isNull);
    });

    test('the voiceCall field survives the message model and payload v3', () {
      final Map<String, String> row = voiceCallRow(
        _record(summary: 'S', state: VoiceSummaryState.done),
      );
      final ChatMessage message = ChatMessage.fromJson(<String, dynamic>{
        'role': 'assistant',
        'text': row['text'],
        'voiceCall': row['voiceCall'],
        'messageId': row['messageId'],
      });
      expect(message.voiceCall, row['voiceCall']);
      expect(ChatUiHelpers.messageToRawMap(message)['sender'], 'user');
      final DecodedChatPayload decoded = decodeChatPayload(
        encodeChatPayload(<Map<String, dynamic>>[message.toJson()]),
      );
      expect(decoded.messages.single['voiceCall'], row['voiceCall']);
      expect(
        ChatMessage.fromJson(decoded.messages.single).voiceCall,
        row['voiceCall'],
      );
    });

    test('the chat model gets the summary row, not the spoken turns', () async {
      final Map<String, String> callRow = voiceCallRow(
        _record(summary: 'Dinner plans.', state: VoiceSummaryState.done),
      );
      final List<Map<String, dynamic>> history = await ChatHistoryBuilder.build(
        messages: <Map<String, String>>[
          <String, String>{'sender': 'user', 'text': 'Hi'},
          <String, String>{'sender': 'ai', 'text': 'Hello!'},
          callRow,
        ],
        pendingUserText: '',
      );
      final String all = jsonEncode(history);
      expect(all, contains('Dinner plans.'));
      expect(all, isNot(contains('Secret transcript line')));
      expect(all, isNot(contains('Book a table for two')));
      expect(history.last['role'], 'user');
    });
  });
}
