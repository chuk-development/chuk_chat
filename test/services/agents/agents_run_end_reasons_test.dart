import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

/// #116: a run the host's restart or shutdown ended says so, and an idle
/// `run_state` with `last_run` closes a run with its real reason instead of
/// "lost". #107: a run that gave the message back says it goes with the next.
void main() {
  ChatOrigin.agentsEnabled = true;
  const String key = 'thread-1';
  final AgentsRunLedger ledger = AgentsRunLedger.instance;

  setUp(ledger.reset);

  group('end notices', () {
    test('host_restarted and host_shutdown have their own line', () {
      expect(
        agentsRunEndNotice(
          agentsRunOutcomeFor(reason: 'host_restarted'),
          reason: 'host_restarted',
        ),
        kAgentsHostRestartedNotice,
      );
      expect(
        agentsRunEndNotice(
          agentsRunOutcomeFor(reason: 'host_shutdown'),
          reason: 'host_shutdown',
          error: 'stopped',
        ),
        kAgentsHostShutdownNotice,
      );
    });

    test('other ends keep their lines', () {
      expect(
        agentsRunEndNotice(AgentsRunOutcome.failed, error: 'No credits.'),
        'No credits.',
      );
      expect(
        agentsRunEndNotice(AgentsRunOutcome.lost),
        'Lost this run. No answer came back.',
      );
      expect(
        agentsRunEndNotice(AgentsRunOutcome.answered, reason: 'host_shutdown'),
        isNull,
      );
    });

    test('a given-back message is named on a stopped or failed run only', () {
      expect(
        agentsRunEndNotice(AgentsRunOutcome.stopped, inputReturned: true),
        'Stopped. No answer was written.$kAgentsInputReturnedNotice',
      );
      expect(
        agentsRunEndNotice(
          AgentsRunOutcome.failed,
          reason: 'host_shutdown',
          inputReturned: true,
        ),
        '$kAgentsHostShutdownNotice$kAgentsInputReturnedNotice',
      );
      expect(
        agentsRunEndNotice(AgentsRunOutcome.lost, inputReturned: true),
        'Lost this run. No answer came back.',
      );
      expect(
        agentsRunEndNotice(AgentsRunOutcome.answered, inputReturned: true),
        isNull,
      );
    });

    test('finish keeps input_returned for the run end line', () {
      ledger.begin(key);
      ledger.finish(key, reason: 'interrupted', inputReturned: true);
      // The thread view's second finish does not know it.
      ledger.finish(key, reason: 'interrupted');
      final AgentsRun? run = ledger.runFor(key);
      expect(run?.inputReturned, isTrue);
      expect(
        run?.endNotice,
        'Stopped. No answer was written.$kAgentsInputReturnedNotice',
      );
    });
  });

  group('reconcileIdle with last_run', () {
    AgentsRelayLastRun last(
      String state, {
      String runId = 'run-2',
      String? reason,
      String? error,
      DateTime? finishedAt,
    }) => AgentsRelayLastRun(
      runId: runId,
      state: state,
      reason: reason,
      error: error,
      finishedAt: finishedAt,
    );

    test('without last_run the run is lost, as before', () {
      ledger.adoptRunning(key, runId: 'run-2');
      ledger.reconcileIdle(key);
      expect(ledger.runFor(key)?.outcome, AgentsRunOutcome.lost);
    });

    test('the same run id gives its reason to the end line', () {
      ledger.adoptRunning(key, runId: 'run-2');
      ledger.reconcileIdle(
        key,
        lastRun: last('failed', reason: 'host_restarted'),
      );
      final AgentsRun? run = ledger.runFor(key);
      expect(run?.outcome, AgentsRunOutcome.failed);
      expect(run?.endNotice, kAgentsHostRestartedNotice);
    });

    test('a failed last run carries its error', () {
      ledger.adoptRunning(key, runId: 'run-2');
      ledger.reconcileIdle(
        key,
        lastRun: last('failed', reason: 'error', error: 'Credits used up.'),
      );
      expect(ledger.runFor(key)?.endNotice, 'Credits used up.');
    });

    test('a finished last run is an answer, not a loss', () {
      ledger.adoptRunning(key, runId: 'run-2');
      ledger.reconcileIdle(key, lastRun: last('finished', reason: 'finished'));
      final AgentsRun? run = ledger.runFor(key);
      expect(run?.outcome, AgentsRunOutcome.answered);
      expect(run?.endNotice, isNull);
    });

    test('another run id leaves the run lost', () {
      ledger.adoptRunning(key, runId: 'run-1');
      ledger.reconcileIdle(
        key,
        lastRun: last('incomplete', reason: 'host_shutdown'),
      );
      expect(ledger.runFor(key)?.outcome, AgentsRunOutcome.lost);
    });

    test(
      'a run with no id matches a last run that finished after it began',
      () {
        final DateTime start = DateTime.utc(2026, 12, 1, 10);
        ledger.adoptRunning(key, startedAt: start);
        ledger.reconcileIdle(
          key,
          lastRun: last(
            'incomplete',
            reason: 'host_shutdown',
            finishedAt: start.add(const Duration(minutes: 1)),
          ),
        );
        expect(ledger.runFor(key)?.endNotice, kAgentsHostShutdownNotice);
      },
    );

    test('a run with no id ignores a last run that ended before it began', () {
      final DateTime start = DateTime.utc(2026, 12, 1, 10);
      ledger.adoptRunning(key, startedAt: start);
      ledger.reconcileIdle(
        key,
        lastRun: last(
          'failed',
          reason: 'host_restarted',
          finishedAt: start.subtract(const Duration(minutes: 1)),
        ),
      );
      expect(ledger.runFor(key)?.outcome, AgentsRunOutcome.lost);
    });
  });
}
