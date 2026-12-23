// The names of a Sidekick for dictation: how many fit, who gets them, and
// that they never cost a recording.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chuk_chat/features/assistant/memory/sidekick_names.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/features/chat/offline/offline_outbox_cipher.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

import 'memory_fakes.dart';

const String _plainChat = '0d1b2c3e-1111-4222-8333-444455556666';

void main() {
  group('the prompt limit', () {
    // Counted with the tokenizer of whisper-large-v3, a space in front as in
    // the list, without the comma.
    const Map<String, int> real = <String, int>{
      'Anna': 1,
      'Jonas Weber': 2,
      'Lübeck': 4,
      'HUK': 2,
      'Sonnenwender': 4,
      'Müller-Lüdenscheidt': 9,
      'Krzysztof Brzęczyszczykiewicz': 13,
      'Xqzj': 4,
      'IBM ThinkPad X1': 5,
      'Đặng Thị Hằng': 7,
      'Владимир Путин': 6,
      '李小龍': 4,
      '🙂 Bob': 4,
      'B2B': 3,
      'Tmjxn': 5,
      'GnuPG': 4,
    };
    test('the count is never too low', () {
      for (final MapEntry<String, int> e in real.entries) {
        expect(
          dictationTokens(e.key),
          greaterThanOrEqualTo(e.value + 1),
          reason: e.key,
        );
      }
    });

    test('whole names, in order, under 224 tokens', () {
      final List<String> many = <String>[
        for (int i = 0; i < 300; i++) 'Annemarie Lüdenscheidt $i',
      ];
      final List<String> kept = dictationPrompt(many)!.split(', ');
      expect(kept, many.take(kept.length));
      expect(kept.length, greaterThan(5));
      expect(
        kept.fold<int>(0, (int n, String s) => n + dictationTokens(s)),
        lessThan(224),
      );
      expect(kDictationPromptTokens, lessThan(224));
    });

    test('cleans the list', () {
      expect(
        dictationPrompt(<String>[
          ' Anna ',
          'anna',
          '',
          'Jonas\nWeber',
          'x' * 61,
          'Kiel',
        ]),
        'Anna, Jonas Weber, Kiel',
      );
      expect(dictationPrompt(const <String>[]), isNull);
      expect(dictationPrompt(<String>[' ']), isNull);
    });
  });

  group('who gets them', () {
    late FakeMemoryHost host;
    late SidekickNames names;
    late List<String?> hostsAsked;
    String? user;

    setUp(() {
      host = FakeMemoryHost()..fillHistory(DateTime.now());
      hostsAsked = <String?>[];
      user = 'u1';
      ChatOrigin.agentsEnabled = true;
      OutboxCipher.currentUserId = () => user;
      names =
          SidekickNames(
              frames: host.frames,
              hostFor: (String? id) {
                hostsAsked.add(id);
                return host;
              },
            )
            ..ownerOf = (String chat) =>
                chat == 'mila' ? (agentId: 'agent-1', hostId: 'pc') : null;
    });
    tearDown(() async {
      await names.reset();
      ChatOrigin.reset();
      OutboxCipher.reset();
    });

    test('its own chat, once per session', () async {
      expect(
        await names.promptFor('mila'),
        'Anna, Jonas, Anneliese Größenwahn, Allianz',
      );
      await names.promptFor('mila');
      expect(host.ofType('memory_names'), hasLength(1));
      expect(host.ofType('memory_names').single['agent_id'], 'agent-1');
      expect(hostsAsked, <String?>['pc']);
    });

    test('no other chat', () async {
      expect(await names.promptFor(_plainChat), isNull);
      expect(await names.promptFor(null), isNull);
      expect(await names.promptFor('a-group'), isNull);
      ChatOrigin.agentsEnabled = false;
      expect(await names.promptFor('mila'), isNull);
      expect(host.sent, isEmpty);
    });

    test('a change of its memory asks again', () async {
      await names.promptFor('mila');
      host.names = <String>['Emil'];
      host.push(agentId: 'agent-2');
      expect(await names.promptFor('mila'), startsWith('Anna'));
      host.push();
      expect(await names.promptFor('mila'), 'Emil');
    });

    test('another user starts with nothing', () async {
      await names.promptFor('mila');
      user = 'u2';
      host.state.value = MemoryHostState.offline;
      expect(await names.promptFor('mila'), isNull);
    });

    test('old host, offline host, silent host: as before', () async {
      host.capabilities.value = const <String>{
        kTopicMemoryCapability,
        kMemoryVersionsCapability,
      };
      expect(await names.promptFor('mila'), isNull);
      expect(host.sent, isEmpty);
      host.fillHistory(DateTime.now());
      host.state.value = MemoryHostState.offline;
      expect(await names.promptFor('mila'), isNull);
      host.state.value = MemoryHostState.ready;
      host.silent.add('memory_names');
      final Stopwatch clock = Stopwatch()..start();
      expect(
        await names.promptFor('mila', wait: const Duration(milliseconds: 30)),
        isNull,
      );
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      // Nothing was learned from that: the next dictation asks again.
      expect(host.ofType('memory_names'), hasLength(1));
    });

    test('waits for a computer that has not said what it can do', () async {
      host.state.value = MemoryHostState.connecting;
      final Future<String?> prompt = names.promptFor('mila');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(host.sent, isEmpty);
      host.state.value = MemoryHostState.ready;
      expect(await prompt, startsWith('Anna'));
    });
  });

  group('the upload', () {
    Future<(String, List<String>)> send(
      String? prompt,
      http.Response Function(String body) answer,
    ) async {
      final List<String> bodies = <String>[];
      final TranscriptionResult r = await http.runWithClient(
        () => ChatApiService().transcribeAudioBytes(
          bytes: Uint8List(4),
          filename: 'recording.wav',
          accessToken: 'test',
          prompt: prompt,
        ),
        () => MockClient((http.Request q) async {
          final String body = utf8.decode(q.bodyBytes, allowMalformed: true);
          bodies.add(body);
          return answer(body);
        }),
      );
      return (r.text, bodies);
    }

    http.Response ok(String _) => http.Response('{"text":"hi"}', 200);

    test('carries the names as the field "prompt"', () async {
      final (_, List<String> bodies) = await send('Anna, Jörg', ok);
      expect(bodies.single, contains('name="prompt"'));
      expect(bodies.single, contains('Anna, Jörg'));
    });

    test('has no such field without names', () async {
      expect((await send(null, ok)).$2.single, isNot(contains('"prompt"')));
      expect((await send('', ok)).$2.single, isNot(contains('"prompt"')));
    });

    test('names that the service refuses do not cost the recording', () async {
      final (String text, List<String> bodies) = await send(
        'Anna',
        (String body) => body.contains('"prompt"')
            ? http.Response('{"detail":"unavailable"}', 502)
            : ok(body),
      );
      expect(text, 'hi');
      expect(bodies, hasLength(2));
    });

    test('an expired session is not tried twice', () async {
      int calls = 0;
      await expectLater(
        send('Anna', (_) {
          calls++;
          return http.Response('{"detail":"expired"}', 401);
        }),
        throwsA(isA<TranscriptionException>()),
      );
      expect(calls, 1);
    });
  });
}
