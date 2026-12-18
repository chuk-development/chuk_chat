import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/voice/voice_call_aftercare.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_call_summary.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 14, 10);

VoiceCallRecord _record({
  bool userSpoke = true,
  String chatId = 'chat-1',
  String request = 'Remind me to call Anna',
  VoiceCallMode mode = VoiceCallMode.chat,
}) => VoiceCallRecord(
  chatId: chatId,
  mode: mode,
  startedAt: _t0,
  endedAt: _t0.add(const Duration(minutes: 2)),
  turns: <VoiceTurn>[
    VoiceTurn(role: 'assistant', text: 'Hi', at: _t0, isFinal: true),
    if (userSpoke)
      VoiceTurn(
        role: 'user',
        text: request,
        at: _t0.add(const Duration(seconds: 3)),
        isFinal: true,
      ),
  ],
);

class _Harness {
  _Harness({this.summary, this.sendOk = true}) {
    aftercare = VoiceCallAftercare(
      writeRow: (String chatId, Map<String, String> row) async {
        writes.add(voiceCallRecordOfRow(row)!);
        rows.add(row);
      },
      summarize: (VoiceCallRecord r, List<VoiceDelegatedTask> t) async {
        summarized.add(t);
        return summary;
      },
      takeOver: (String chatId, String text) async {
        sent.add(text);
        return sendOk;
      },
      onSummary: (record) => titles.add(record.summary),
      taskWait: const Duration(milliseconds: 200),
    );
  }

  final VoiceCallSummary? summary;
  final bool sendOk;
  late final VoiceCallAftercare aftercare;
  final List<VoiceCallRecord> writes = <VoiceCallRecord>[];
  final List<Map<String, String>> rows = <Map<String, String>>[];
  final List<List<VoiceDelegatedTask>> summarized =
      <List<VoiceDelegatedTask>>[];
  final List<String?> titles = [];
  final List<String> sent = <String>[];
}

void main() {
  test('only a finished regular chat summary can seed a title, once', () async {
    final h = _Harness(
      summary: const VoiceCallSummary(summary: 'Mikrofontest'),
    );
    await h.aftercare.handle(
      _record(chatId: 'sidekick', mode: VoiceCallMode.agents),
    );
    await h.aftercare.handle(_record(chatId: 'silent', userSpoke: false));
    expect(h.titles, isEmpty);
    await h.aftercare.handle(_record());
    await h.aftercare.handle(_record());
    expect(h.titles, ['Mikrofontest']);
    final failed = _Harness();
    await failed.aftercare.handle(_record());
    expect(failed.titles, isEmpty);
  });

  test(
    'open requests are handed to the chat once, after the summary',
    () async {
      final h = _Harness(
        summary: const VoiceCallSummary(
          summary: 'The user wants a reminder.',
          openTasks: <String>['Remind the user to call Anna'],
        ),
      );
      await h.aftercare.handle(_record());
      expect(h.sent, hasLength(1));
      expect(h.sent.single, contains('Remind the user to call Anna'));
      expect(h.writes.first.summaryState, VoiceSummaryState.pending);
      expect(h.writes.last.summaryState, VoiceSummaryState.done);
      expect(h.writes.last.takeover, VoiceTakeoverState.sent);
      // One row, rewritten in place.
      expect(h.rows.map((r) => r['messageId']).toSet(), hasLength(1));
      // The row text the chat model reads is the summary.
      expect(h.rows.last['text'], contains('The user wants a reminder.'));
      expect(h.rows.last['text'], isNot(contains('Remind me to call Anna')));

      // The same call reported by a second screen runs nothing again.
      await h.aftercare.handle(_record());
      expect(h.sent, hasLength(1));
    },
  );

  test('a greeting or microphone check never triggers a follow-up', () async {
    for (final request in [
      'Hallo!',
      'Hallo, hörst du mich? Das ist nur ein Test.',
      'Hi. Can you hear me?',
    ]) {
      final h = _Harness(
        summary: const VoiceCallSummary(
          summary: 'Test',
          openTasks: ['Check the microphone'],
        ),
      );
      await h.aftercare.handle(_record(request: request));
      expect(h.sent, isEmpty, reason: request);
      expect(h.writes.last.summary, 'Test');
      expect(h.writes.last.openTasks, isEmpty);
      expect(h.writes.last.takeover, VoiceTakeoverState.none);
    }
  });

  test(
    'a real request after a greeting goes to the Sidekick immediately',
    () async {
      final h = _Harness(
        summary: const VoiceCallSummary(
          summary: 'Reise nach Berlin',
          openTasks: ['Suche Züge nach Berlin.'],
        ),
      );
      await h.aftercare.handle(
        _record(
          mode: VoiceCallMode.agents,
          request: 'Hallo, suche Züge nach Berlin.',
        ),
      );
      expect(h.sent.single, contains('Suche Züge nach Berlin.'));
      expect(h.writes.last.takeover, VoiceTakeoverState.sent);
      expect(
        h.writes.any((row) => row.takeover == VoiceTakeoverState.pending),
        isFalse,
      );
    },
  );

  test(
    'a completed delegation is not repeated, a failed one can be retried',
    () async {
      final h = _Harness(
        summary: const VoiceCallSummary(
          summary: 'Two requests',
          openTasks: ['find a flight', 'Find a hotel'],
        ),
      );
      h.aftercare.beginCall('chat-1');
      h.aftercare.logTask(
        'chat-1',
        'Find a flight',
        Future.value((true, 'LH 123')),
      );
      h.aftercare.logTask(
        'chat-1',
        'Find a hotel',
        Future.value((false, 'Failed')),
      );
      await h.aftercare.handle(_record(request: 'Find a flight and a hotel'));
      expect(h.writes.last.openTasks, ['Find a hotel']);
      expect(h.sent.single, isNot(contains('find a flight')));
    },
  );

  test('no open requests: nothing is sent', () async {
    final h = _Harness(summary: const VoiceCallSummary(summary: 'Small talk.'));
    await h.aftercare.handle(_record());
    expect(h.sent, isEmpty);
    expect(h.writes.last.takeover, VoiceTakeoverState.none);
    expect(h.writes.last.summary, 'Small talk.');
  });

  test('a call without a user turn is recorded but not summarized', () async {
    final h = _Harness(
      summary: const VoiceCallSummary(summary: 'x', openTasks: <String>['y']),
    );
    await h.aftercare.handle(_record(userSpoke: false));
    expect(h.summarized, isEmpty);
    expect(h.sent, isEmpty);
    expect(h.writes, hasLength(1));
    expect(h.writes.single.summaryState, VoiceSummaryState.none);
  });

  test('a failed summary sends nothing and says so', () async {
    final h = _Harness();
    await h.aftercare.handle(_record());
    expect(h.sent, isEmpty);
    expect(h.writes.last.summaryState, VoiceSummaryState.failed);
  });

  test(
    'a hand-over that could not go out stays pending for the card',
    () async {
      final h = _Harness(
        summary: const VoiceCallSummary(summary: 's', openTasks: <String>['t']),
        sendOk: false,
      );
      await h.aftercare.handle(_record());
      expect(h.sent, hasLength(1));
      expect(h.writes.last.takeover, VoiceTakeoverState.pending);

      // The card's button sends it later, through the screen.
      final List<String> later = <String>[];
      final pending = h.writes.last;
      final bool ok = await h.aftercare.sendTakeover(
        pending,
        sender: (String chatId, String text) async {
          later.add(text);
          return true;
        },
      );
      expect(ok, isTrue);
      expect(later, hasLength(1));
      expect(h.writes.last.takeover, VoiceTakeoverState.sent);
      // Already sent: a second tap does nothing.
      expect(await h.aftercare.sendTakeover(h.writes.last), isFalse);
      expect(await h.aftercare.sendTakeover(pending), isFalse);
      expect(h.sent, hasLength(1));
    },
  );

  test(
    'the summary waits for handed-over tasks and gets their results',
    () async {
      final h = _Harness(summary: const VoiceCallSummary(summary: 's'));
      final Completer<(bool, String)> task = Completer<(bool, String)>();
      h.aftercare.beginCall('chat-1');
      h.aftercare.logTask('chat-1', 'Find a flight', task.future);
      final Future<void> done = h.aftercare.handle(_record());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.summarized, isEmpty);
      task.complete((true, 'LH 123 at 9:40'));
      await done;
      final VoiceDelegatedTask logged = h.summarized.single.single;
      expect(logged.task, 'Find a flight');
      expect(logged.status, 'done');
      expect(logged.result, 'LH 123 at 9:40');
    },
  );

  test('a task that never ends does not block the summary forever', () async {
    final h = _Harness(summary: const VoiceCallSummary(summary: 's'));
    h.aftercare.beginCall('chat-1');
    h.aftercare.logTask('chat-1', 'Slow', Completer<(bool, String)>().future);
    await h.aftercare.handle(_record());
    expect(h.summarized.single.single.status, 'running');
  });
}
