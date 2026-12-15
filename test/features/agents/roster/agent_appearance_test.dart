// CHAT-303: the agent's `set_appearance` arrives as `agent_appearance` and
// lands in the profile store: the round figure, a picture, no picture.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/roster/agent_appearance.dart';
import 'package:chuk_chat/features/agents/roster/agent_profile_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

import '../../../support/kv_cache_test_env.dart';

final Uint8List _png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4, //
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    dir = await Directory.systemTemp.createTemp('agent_appearance_test');
    useCacheDirectory(dir);
  });
  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('the relay client hands the frame to the profile store', () {
    expect(
      AgentsRelayClient.agentAppearanceSink,
      same(applyAgentAppearanceFrame),
    );
  });

  test('round, then a picture, then back to the figure', () async {
    final store = AgentProfileStore();
    addTearDown(store.dispose);
    const String id = 'local:QA:1:2';

    expect(
      await applyAgentAppearanceFrame(<String, dynamic>{
        'type': 'agent_appearance',
        'agent_id': id,
        'round': true,
      }, store: store),
      isTrue,
    );
    expect(store.profileOf(id).round, isTrue);
    expect(store.profileOf(id).photoPath, isNull);

    await applyAgentAppearanceFrame(<String, dynamic>{
      'type': 'agent_appearance',
      'agent_id': id,
      'picture': <String, dynamic>{
        'mime': 'image/png',
        'data': base64Encode(_png),
      },
    }, store: store);
    final String? path = store.profileOf(id).photoPath;
    expect(path, isNotNull);
    expect(path, endsWith('.png'));
    expect(File(path!).readAsBytesSync(), _png);
    // The figure flag is untouched by a picture-only frame.
    expect(store.profileOf(id).round, isTrue);

    await applyAgentAppearanceFrame(<String, dynamic>{
      'type': 'agent_appearance',
      'agent_id': id,
      'round': false,
      'picture': null,
    }, store: store);
    expect(store.profileOf(id).photoPath, isNull);
    expect(store.profileOf(id).round, isNull);
    expect(File(path).existsSync(), isFalse);
  });

  test(
    'a picture that is no PNG or JPEG, or no agent id, changes nothing',
    () async {
      final store = AgentProfileStore();
      addTearDown(store.dispose);
      expect(
        await applyAgentAppearanceFrame(<String, dynamic>{
          'agent_id': 'local:QA:1:2',
          'picture': <String, dynamic>{
            'mime': 'image/png',
            'data': base64Encode(utf8.encode('<svg/>')),
          },
        }, store: store),
        isFalse,
      );
      expect(store.profileOf('local:QA:1:2').photoPath, isNull);
      expect(
        await applyAgentAppearanceFrame(<String, dynamic>{
          'round': true,
        }, store: store),
        isFalse,
      );
    },
  );
}
