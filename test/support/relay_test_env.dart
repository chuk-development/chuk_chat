import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/storage/agents_task_outbox.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';

import 'agents_build.dart';
import 'fake_relay_controller.dart';

/// Exercise acknowledgements and retries without opening the real path provider.
Future<FakeRelayController> bindTestRelay(String sessionKey) async {
  useAgentsBuild();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  ChatModelSelectionService.instance.clearMemoryForTesting();
  await VerboseService.instance.setEnabled(false);
  final disk = <String, String>{};
  AgentsTaskOutbox.resetForTest();
  AgentsTaskOutbox.read = (key) async => disk[key];
  AgentsTaskOutbox.write = (key, value) async => disk[key] = value;
  AgentsTaskOutbox.delete = (key) async => disk.remove(key);
  AgentsTaskOutbox.readKeys = (prefix) async =>
      disk.keys.where((key) => key.startsWith(prefix)).toList();
  AgentsRelayLink.instance.reset();
  AgentsRunLedger.instance.reset();
  final controller = FakeRelayController();
  addTearDown(() async {
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    await controller.dispose();
    AgentsTaskOutbox.read = null;
    AgentsTaskOutbox.write = null;
    AgentsTaskOutbox.delete = null;
    AgentsTaskOutbox.readKeys = null;
    AgentsTaskOutbox.resetForTest();
    await VerboseService.instance.setEnabled(false);
  });
  AgentsRelayLink.instance.bind(controller);
  AgentsRelayLink.instance.sessionKey.value = sessionKey;
  return controller;
}
