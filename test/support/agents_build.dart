import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';

/// Selects the build for one test, including routing and file block decoding.
/// Restore the caller's setting when multiple suites share an isolate.
void useAgentsBuild({bool enabled = true}) {
  final previous = debugAgentsChatCoreOverride;
  debugAgentsChatCoreOverride = enabled;
  addTearDown(() => debugAgentsChatCoreOverride = previous);
}
