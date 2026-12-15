// CHAT-288: a settled turn of zero length printed "Worked for 0.0s".
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/activity/turn_status.dart';

void main() {
  test('a zero length is no measurement: the verb alone', () {
    const status = TurnStatus(
      isRunning: false,
      hasToolCalls: true,
      elapsed: Duration.zero,
    );
    expect(status.showsDuration, isFalse);
    expect(status.label, 'Worked');
  });

  test('a real short turn still prints its time', () {
    const status = TurnStatus(
      isRunning: false,
      hasToolCalls: true,
      elapsed: Duration(milliseconds: 400),
    );
    expect(status.label, 'Worked for 0.4s');
    expect(isMeasuredTurnLength(const Duration(milliseconds: 49)), isFalse);
    expect(isMeasuredTurnLength(kMinMeasuredTurn), isTrue);
  });
}
