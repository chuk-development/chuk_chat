// A failed Agents turn goes on by itself (agents_turn_auto_resume.dart):
// once per wait, once on reconnect, never twice at the same time, never
// while the host still works, never after the user wrote something new.

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';

import '../../../support/fake_relay_controller.dart';
import '../../../support/relay_test_env.dart';

const String _chat = 'agent:chief:main';

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final AgentsTurnAutoResume resumes = AgentsTurnAutoResume.instance;
  late FakeRelayController controller;
  late List<Duration> ladder;
  late Duration settle;
  late Duration recheck;
  late Duration grace;

  setUp(() async {
    controller = await bindTestRelay(_chat);
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    resumes.reset();
    ladder = AgentsTurnAutoResume.ladder;
    settle = AgentsTurnAutoResume.reconnectSettle;
    recheck = AgentsTurnAutoResume.busyRecheck;
    grace = AgentsTurnAutoResume.handOffGrace;
    final bool Function(String) hostBusy = AgentsTurnAutoResume.hostBusy;
    AgentsTurnAutoResume.ladder = const <Duration>[
      Duration(milliseconds: 40),
      Duration(milliseconds: 80),
    ];
    AgentsTurnAutoResume.reconnectSettle = const Duration(milliseconds: 20);
    AgentsTurnAutoResume.busyRecheck = const Duration(milliseconds: 10);
    AgentsTurnAutoResume.handOffGrace = const Duration(milliseconds: 30);
    addTearDown(() {
      resumes.reset();
      AgentsTurnAutoResume.ladder = ladder;
      AgentsTurnAutoResume.reconnectSettle = settle;
      AgentsTurnAutoResume.busyRecheck = recheck;
      AgentsTurnAutoResume.handOffGrace = grace;
      AgentsTurnAutoResume.hostBusy = hostBusy;
    });
  });

  /// Binds a row whose resume counts and, like the screen, reaches the
  /// transport ([AgentsTurnAutoResume.takeSend]).
  List<AgentsResumeSend?> bind({
    AgentsResumeReadiness Function()? readiness,
    bool reachTransport = true,
  }) {
    final List<AgentsResumeSend?> sends = <AgentsResumeSend?>[];
    resumes.offer(
      _chat,
      AgentsResumeBinding(
        rowKey: 'row-1',
        readiness: readiness ?? () => AgentsResumeReadiness.ready,
        resume: () async {
          sends.add(reachTransport ? resumes.takeSend(_chat) : null);
        },
      ),
    );
    return sends;
  }

  const AgentsTurnFailure upstream = AgentsTurnFailure(
    prompt: 'Is that right?',
    note: 'This model is unavailable right now.',
    promptStored: true,
  );

  test(
    'asks again once after the first wait, with the same question',
    () async {
      resumes.noteFailure(_chat, upstream);
      final List<AgentsResumeSend?> sends = bind();
      expect(resumes.waitingRows.value, <String, String>{_chat: 'row-1'});
      await _wait(20);
      expect(sends, isEmpty);
      await _wait(60);
      expect(sends, hasLength(1));
      expect(sends.single!.prompt, 'Is that right?');
      // The host stored the question: the resend replaces that turn.
      expect(sends.single!.regenerate, isTrue);
      // In flight: no paused line, and nothing else goes out meanwhile.
      expect(resumes.waitingRows.value, isEmpty);
      expect(resumes.inFlight(_chat), isTrue);
      await _wait(200);
      expect(sends, hasLength(1), reason: 'one attempt per turn in flight');
    },
  );

  test('a failed attempt waits the next step, then asks once more', () async {
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind();
    await _wait(60);
    expect(sends, hasLength(1));
    resumes.noteFailure(
      _chat,
      const AgentsTurnFailure(
        prompt: 'Is that right?',
        note: 'This model is unavailable right now.',
        wasResume: true,
      ),
    );
    await _wait(50);
    expect(sends, hasLength(1), reason: 'the second wait is longer');
    await _wait(60);
    expect(sends, hasLength(2));
    expect(resumes.attemptsFor(_chat), 2);
  });

  test('the answer ends it: nothing more goes out', () async {
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind();
    await _wait(60);
    resumes.noteAnswered(_chat);
    expect(resumes.owns(_chat), isFalse);
    await _wait(200);
    expect(sends, hasLength(1));
  });

  test('a message of the user cancels what waits', () async {
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind();
    // The transport sees a send that is no resume.
    expect(resumes.takeSend(_chat), isNull);
    expect(resumes.owns(_chat), isFalse);
    await _wait(150);
    expect(sends, isEmpty);
  });

  test('offline: nothing goes out; back online it asks once', () async {
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind();
    await _wait(150);
    expect(sends, isEmpty);
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    await _wait(40);
    expect(sends, hasLength(1));
    // The reconnect a second later starts no second attempt.
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    await _wait(150);
    expect(sends, hasLength(1));
  });

  test('while the host still works on the thread nothing is sent', () async {
    var busy = true;
    AgentsTurnAutoResume.hostBusy = (String _) => busy;
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind();
    await _wait(150);
    expect(sends, isEmpty);
    busy = false;
    await _wait(80);
    expect(sends, hasLength(1));
  });

  test(
    'a host that keeps the task gets no copy, the row says paused',
    () async {
      resumes.noteFailure(
        _chat,
        const AgentsTurnFailure(
          prompt: 'Is that right?',
          note: 'Credits are used up.',
          hostRetries: true,
        ),
      );
      final List<AgentsResumeSend?> sends = bind();
      expect(resumes.waitingRows.value, <String, String>{_chat: 'row-1'});
      controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
      controller.set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
      await _wait(200);
      expect(sends, isEmpty);
    },
  );

  test('a row that was answered meanwhile is dropped, not asked', () async {
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind(
      readiness: () => AgentsResumeReadiness.gone,
    );
    await _wait(80);
    expect(sends, isEmpty);
    expect(resumes.owns(_chat), isFalse);
  });

  test('a thread nobody looks at sends nothing until it is open', () async {
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> away = bind(
      readiness: () => AgentsResumeReadiness.away,
    );
    await _wait(150);
    expect(away, isEmpty);
    expect(resumes.owns(_chat), isTrue);
    final List<AgentsResumeSend?> back = bind();
    await _wait(80);
    expect(back, hasLength(1));
  });

  test('after work ran, it asks to go on instead of running it twice', () {
    resumes.noteFailure(
      _chat,
      const AgentsTurnFailure(
        prompt: 'Mail Anna the report',
        note: 'Credits are used up.',
        promptStored: true,
        didWork: true,
      ),
    );
    final AgentsResumePrior prior = resumes.priorFor(_chat)!;
    expect(prior.keepText, isTrue);
    expect(prior.note, 'Credits are used up.');
  });

  test('an attempt the screen never sent is not counted', () async {
    resumes.noteFailure(_chat, upstream);
    final List<AgentsResumeSend?> sends = bind(reachTransport: false);
    await _wait(60);
    expect(sends, hasLength(1));
    // After the grace the attempt is taken back and the step comes again.
    await _wait(100);
    expect(sends.length, greaterThanOrEqualTo(2));
  });
}
