// The transport side of a failed Agents turn that goes on by itself
// (agents_turn_auto_resume.dart): what the resend carries, and that it goes
// out once and never next to the host's own run.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/thread/agents_turn_phase.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';

import '../../support/fake_relay_controller.dart';
import '../../support/relay_test_env.dart';

const String _session = 'agent:chief:main';
const String _question = 'Is that right?';
const String _upstream =
    'This model is unavailable right now because of an upstream problem. '
    'Please pick another model or try again later.';

/// Waits until [done] holds, for a loaded machine too.
Future<void> _until(bool Function() done) async {
  final Stopwatch clock = Stopwatch()..start();
  while (!done() && clock.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _drain() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final AgentsTurnAutoResume resumes = AgentsTurnAutoResume.instance;
  late FakeRelayController controller;
  final List<StreamSubscription<ChatStreamEvent>> subs =
      <StreamSubscription<ChatStreamEvent>>[];

  setUp(() async {
    controller = await bindTestRelay(_session);
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    resumes.reset();
    final List<Duration> ladder = AgentsTurnAutoResume.ladder;
    AgentsTurnAutoResume.ladder = const <Duration>[Duration(milliseconds: 30)];
    addTearDown(() async {
      for (final StreamSubscription<ChatStreamEvent> sub in subs) {
        await sub.cancel();
      }
      subs.clear();
      resumes.reset();
      AgentsTurnAutoResume.ladder = ladder;
    });
  });

  /// Sends [message] the way a screen does and collects what comes back.
  List<ChatStreamEvent> send(String message) {
    final List<ChatStreamEvent> seen = <ChatStreamEvent>[];
    subs.add(
      AgentsChatTransport.sendStreamingChat(
        accessToken: 'token',
        message: message,
        modelId: 'm',
        providerSlug: 'p',
        chatId: _session,
      ).listen(seen.add),
    );
    return seen;
  }

  Future<void> emit(AgentsRelayInbound event) async {
    controller.emit(event);
    await _drain();
  }

  /// The open thread's failed row: its resume is the screen's continue.
  void offerRow() {
    resumes.offer(
      _session,
      AgentsResumeBinding(
        rowKey: 'row',
        readiness: () => AgentsResumeReadiness.ready,
        resume: () async {
          send(ChatUiHelpers.continueGenerationPrompt);
          await _drain();
        },
      ),
    );
  }

  test('an upstream failure asks the same question again, once', () async {
    final List<ChatStreamEvent> first = send(_question);
    await _drain();
    await emit(const AgentsRelayUserSaved(userMid: 7));
    await emit(const AgentsRelayRunError(_upstream, sessionKey: _session));
    expect((first.first as ErrorEvent).message, _upstream);
    expect(resumes.owns(_session), isTrue);

    offerRow();
    await _until(() => controller.tasks.length >= 2);
    expect(controller.tasks, <String>[_question, _question]);
    // The host stored the question: the resend replaces that turn.
    expect(controller.taskRegenerateFlags, <bool>[false, true]);

    await emit(
      const AgentsRelayDone(reason: 'finished', finalAnswer: 'Yes, it is.'),
    );
    expect(resumes.owns(_session), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(controller.tasks, hasLength(2));
  });

  test('a question the host never stored goes again as a new turn', () async {
    send(_question);
    await _drain();
    await emit(const AgentsRelayRunError(_upstream, sessionKey: _session));
    offerRow();
    await _until(() => controller.tasks.length >= 2);
    expect(controller.tasks, <String>[_question, _question]);
    expect(controller.taskRegenerateFlags, <bool>[false, false]);
  });

  test('after a tool ran it asks to go on, it does not run it twice', () async {
    send(_question);
    await _drain();
    await emit(const AgentsRelayUserSaved(userMid: 7));
    await emit(const AgentsRelayTool('send_mail', status: 'completed'));
    await emit(const AgentsRelayRunError(_upstream, sessionKey: _session));
    offerRow();
    await _until(() => controller.tasks.length >= 2);
    expect(controller.tasks, <String>[
      _question,
      ChatUiHelpers.continueGenerationPrompt,
    ]);
    expect(controller.taskRegenerateFlags, <bool>[false, false]);
  });

  test('the host already runs it: no second copy follows', () async {
    send(_question);
    await _drain();
    await emit(const AgentsRelayRunError(_upstream, sessionKey: _session));
    offerRow();
    await _until(() => controller.tasks.length >= 2);
    expect(controller.tasks, hasLength(2));
    // The host's own retry has the same question in flight.
    await emit(const AgentsRelayDone(reason: 'duplicate'));
    expect(resumes.owns(_session), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(controller.tasks, hasLength(2));
  });

  test('a host that keeps the task gets no copy at all', () async {
    send(_question);
    await _drain();
    await emit(
      const AgentsRelayRunError(
        _upstream,
        sessionKey: _session,
        retry: AgentsHostRetry(attempt: 1, inSeconds: 300),
      ),
    );
    offerRow();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(controller.tasks, <String>[_question]);
    expect(resumes.waitingRows.value, <String, String>{_session: 'row'});
  });

  test('the user writes something new: nothing goes out by itself', () async {
    send(_question);
    await _drain();
    await emit(const AgentsRelayRunError(_upstream, sessionKey: _session));
    offerRow();
    send('Never mind, something else');
    await _drain();
    expect(resumes.owns(_session), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(controller.tasks, <String>[_question, 'Never mind, something else']);
  });

  group('a run the host parked (heartbeat.retry.paused)', () {
    const Map<String, dynamic> pausedBeat = <String, dynamic>{
      'type': 'heartbeat',
      'session_key': _session,
      'seq': 14,
      'elapsed': 431.0,
      'phase': 'retrying',
      'retry': <String, Object>{
        'attempt': 1,
        'in': 58.0,
        'reason': 'upstream_paused',
        'gives_up_in': 86340.0,
        'paused': true,
        'retry_at': '2026-12-25T10:31:00Z',
      },
    };

    test('the beat is read as paused', () {
      final AgentsRelayHeartbeat beat =
          decodeAgentsRelayEvent(pausedBeat)! as AgentsRelayHeartbeat;
      expect(beat.retry?.paused, isTrue);
      expect(beat.retry?.retryAt, DateTime.utc(2026, 12, 25, 10, 31));
    });

    test('says paused, sends nothing, the same run answers', () async {
      final List<ChatStreamEvent> seen = send(_question);
      await _drain();
      await emit(const AgentsRelayUserSaved(userMid: 7));
      for (var i = 0; i < 3; i++) {
        await emit(decodeAgentsRelayEvent(pausedBeat)!);
      }
      final AgentsTurnStatus? status = agentsTurnStatusFor(
        run: AgentsRunLedger.instance.runFor(_session),
        linkUp: true,
      );
      expect(status?.paused, isTrue);
      expect(status?.label(), 'Paused, continues automatically');
      expect(status?.offersRetry, isFalse);
      expect(seen.whereType<ErrorEvent>(), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.tasks, <String>[_question]);

      await emit(const AgentsRelayDelta('Yes, it is.'));
      await emit(
        const AgentsRelayDone(reason: 'finished', finalAnswer: 'Yes, it is.'),
      );
      expect(seen.whereType<ErrorEvent>(), isEmpty);
      expect(resumes.owns(_session), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.tasks, <String>[_question]);
    });

    test('its end after 24 h stays: no new 24 h by itself', () async {
      send(_question);
      await _drain();
      await emit(decodeAgentsRelayEvent(pausedBeat)!);
      await emit(
        const AgentsRelayRunError(
          'The AI service was paused for 24 h and is not back yet, so the '
          'task stopped. Send the message again later.',
          sessionKey: _session,
        ),
      );
      expect(resumes.owns(_session), isFalse);
      offerRow();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.tasks, <String>[_question]);
    });
  });
}
