import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';

/// Steering (docs/WIRE_CONTRACT.md, "Steering"): a message the user sends
/// while the agent works goes into the running run. Its own `done` mirrors
/// that run's end; a resent one says `reason: "steered"`. That word is no
/// failure and writes no "failed" line under the message.
void main() {
  test('a steered message is answered, with or without the answer text', () {
    expect(
      agentsRunOutcomeFor(reason: kAgentsSteeredReason, finalAnswer: 'Song A'),
      AgentsRunOutcome.answered,
    );
    expect(
      agentsRunOutcomeFor(reason: kAgentsSteeredReason),
      AgentsRunOutcome.answered,
    );
    expect(
      agentsRunEndNotice(
        agentsRunOutcomeFor(reason: kAgentsSteeredReason),
        reason: kAgentsSteeredReason,
      ),
      isNull,
    );
  });

  test('an unknown reason without an answer is still a failure', () {
    expect(agentsRunOutcomeFor(reason: 'nope'), AgentsRunOutcome.failed);
  });
}
