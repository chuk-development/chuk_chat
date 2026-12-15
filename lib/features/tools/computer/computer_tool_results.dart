// lib/features/tools/computer/computer_tool_results.dart
//
// The `chat_tool_result` frames every relay link receives
// (docs/WIRE_CONTRACT.md, "Chat tools"). The relay client hands each one in;
// [ComputerToolClient] waits on its call id. Kept apart from the relay
// client, so the inbound event type (a sealed class) does not change.

import 'dart:async';

class ComputerToolResults {
  ComputerToolResults._();

  static final StreamController<Map<String, dynamic>> _results =
      StreamController<Map<String, dynamic>>.broadcast(sync: true);

  /// Every `chat_tool_result` from any computer.
  static Stream<Map<String, dynamic>> get stream => _results.stream;

  /// Chat tool calls waiting for a computer. [AgentsBackgroundLink] counts
  /// them as work, so it opens the primary link while one waits.
  static int pendingCalls = 0;

  /// Called by the relay client for each `chat_tool_result` frame.
  static void add(Map<String, dynamic> payload) {
    if (_results.isClosed) return;
    _results.add(payload);
  }
}
