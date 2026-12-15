// Benchmark: the change check a chat save runs (CHAT-226).
//
// `ChatStorageCrud.saveLocal` first maps the UI maps to messages and builds
// a digest of the chat, to skip a save that changes nothing. This file times
// that check on long chats, through the public test seam
// `ChatStorageCrud.isUnchangedSave` (the same mapping and digest as
// `saveLocal`, without the auth and the cache write).
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/save_digest_bench.dart
//
// Cases, each for 300 and 1000 messages:
// - unchanged: a checkpoint with nothing new (the most frequent save);
// - token: one token appended to the last answer (stream checkpoint);
// - append: one new message at the end.
// The maps of every call are fresh copies (`Map<String, String>.from`), as
// the chat screen hands them over; their strings are the same objects.

import 'dart:convert';
import 'dart:math';

import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const String chatId = '0a1b2c3d-0000-4000-8000-00000000be0c';

/// Markdown of about [bytes] characters. With [angle], the code blocks hold
/// generics (`List<int>`), so the text has a `<` and takes the tool-call
/// strip's full regex path.
String _markdown(Random r, int bytes, {bool angle = false}) {
  const words = <String>[
    'the',
    'chat',
    'answer',
    'model',
    'token',
    'stream',
    'digest',
    'cache',
    'Kiel',
    'Wetter',
    'heute',
    'morgen',
    'because',
    'function',
    'value',
    'return',
    'widget',
    'state',
    'save',
    'message',
    'über',
    'größer',
  ];
  final sb = StringBuffer();
  var line = 0;
  while (sb.length < bytes) {
    if (line % 12 == 0) sb.write('\n## Section ${line ~/ 12}\n\n');
    if (line % 9 == 4) {
      sb.write(
        '```dart\nfinal x = compute${angle ? '<int>' : ''}(${r.nextInt(999)});\n'
        'print("value: \$x");\n```\n',
      );
    }
    sb.write(line.isEven ? '- ' : '');
    for (var i = 0; i < 14; i++) {
      sb
        ..write(words[r.nextInt(words.length)])
        ..write(i == 3 ? ' **bold** ' : ' ');
    }
    sb.write('\n');
    line++;
  }
  return sb.toString();
}

List<ChatMessage> buildChat(int count, {int seed = 7}) {
  final r = Random(seed);
  final out = <ChatMessage>[];
  for (var i = 0; i < count; i++) {
    final sentAt = DateTime.utc(2026, 11, 1).add(Duration(minutes: i));
    if (i.isEven) {
      out.add(
        ChatMessage(
          role: 'user',
          text: _markdown(r, 80 + r.nextInt(500)),
          sentAt: sentAt.toIso8601String(),
          messageId: 'u-$i',
        ),
      );
    } else {
      final withTools = i % 5 == 1;
      out.add(
        ChatMessage(
          role: 'assistant',
          // Half the answers carry code with generics; the last one not.
          text: _markdown(
            r,
            2048 + r.nextInt(6144),
            angle: i % 4 == 1 && i != count - 1,
          ),
          reasoning: i % 3 == 0 ? _markdown(r, 600 + r.nextInt(2000)) : null,
          modelId: 'deepseek/deepseek-v4.1-flash-1017',
          provider: 'fireworks',
          messageId: 'a-$i',
          status: ChatMessageStatus.sent,
          toolCalls: withTools
              ? jsonEncode([
                  {
                    'id': 'call_$i',
                    'name': 'web_search',
                    'arguments': {'query': 'weather kiel $i'},
                    'result': _markdown(r, 400),
                  },
                ])
              : null,
          contentBlocks: withTools
              ? jsonEncode([
                  {'type': 'text', 'text': 'Searching…'},
                  {'type': 'tool', 'id': 'call_$i'},
                ])
              : null,
          usage: '{"prompt":${1000 + i},"completion":${300 + i}}',
        ),
      );
    }
  }
  return out;
}

double _median(List<double> xs) {
  final s = [...xs]..sort();
  return s[s.length ~/ 2];
}

/// Median microseconds of [body] over [runs] runs (after [warmup]).
double timeIt(void Function(int run) body, {int runs = 31, int warmup = 5}) {
  for (var i = 0; i < warmup; i++) {
    body(-1 - i);
  }
  final samples = <double>[];
  final sw = Stopwatch();
  for (var i = 0; i < runs; i++) {
    sw
      ..reset()
      ..start();
    body(i);
    sw.stop();
    samples.add(sw.elapsedMicroseconds.toDouble());
  }
  return _median(samples);
}

List<Map<String, String>> copyMaps(List<Map<String, String>> maps) =>
    maps.map((m) => Map<String, String>.from(m)).toList(growable: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final n in <int>[300, 1000]) {
    test('save change check, $n messages', () async {
      await ChatStorageService.reset();
      final messages = buildChat(n);
      ChatStorageState.chatsById[chatId] = StoredChat(
        id: chatId,
        messages: messages,
        createdAt: DateTime.utc(2026, 11, 1),
        updatedAt: DateTime.utc(2026, 11, 2),
        isStarred: false,
        title: 'bench',
      );
      final base = messages
          .map<Map<String, String>>(ChatUiHelpers.messageToRawMap)
          .toList();
      final jsonBytes = utf8
          .encode(
            jsonEncode({'messages': messages.map((m) => m.toJson()).toList()}),
          )
          .length;

      // Prime: the opened chat's digest becomes the known one.
      expect(ChatStorageCrud.isUnchangedSave(chatId, copyMaps(base)), isTrue);

      // --- unchanged -------------------------------------------------------
      const runs = 31;
      final unchangedInputs = List.generate(runs + 5, (_) => copyMaps(base));
      var k = 0;
      final unchanged = timeIt((_) {
        final same = ChatStorageCrud.isUnchangedSave(
          chatId,
          unchangedInputs[k++],
        );
        if (!same) throw StateError('unchanged save seen as a change');
      });

      // --- one token appended to the last answer ----------------------------
      // Plain: the last answer has no `<`. Angle: it has code with generics.
      double tokenCase(String start) {
        var tail = start;
        final inputs = <List<Map<String, String>>>[];
        for (var i = 0; i < runs + 5; i++) {
          tail = '$tail tok$i';
          final maps = copyMaps(base);
          maps.last['text'] = tail;
          inputs.add(maps);
        }
        var j = 0;
        return timeIt((_) {
          final same = ChatStorageCrud.isUnchangedSave(chatId, inputs[j++]);
          if (same) throw StateError('token append not seen');
        });
      }

      final token = tokenCase(base.last['text']!);
      final tokenAngle = tokenCase(
        'Use `List<int>` here.\n${base.last['text']!}',
      );

      // --- one message appended ---------------------------------------------
      final r = Random(99);
      final grown = <Map<String, String>>[...base];
      final appendInputs = <List<Map<String, String>>>[];
      for (var i = 0; i < runs + 5; i++) {
        grown.add(
          ChatUiHelpers.messageToRawMap(
            i.isEven
                ? ChatMessage(role: 'user', text: _markdown(r, 200))
                : ChatMessage(
                    role: 'assistant',
                    text: _markdown(r, 4000),
                    modelId: 'deepseek/deepseek-v4.1-flash-1017',
                  ),
          ),
        );
        appendInputs.add(copyMaps(grown));
      }
      k = 0;
      final append = timeIt((_) {
        final same = ChatStorageCrud.isUnchangedSave(chatId, appendInputs[k++]);
        if (same) throw StateError('append not seen');
      });

      // --- components of the old full check (for the floor argument) -------
      final assistantTexts = [
        for (final m in messages)
          if (m.role == 'assistant') m.text,
      ];
      final strip = timeIt((_) {
        for (final t in assistantTexts) {
          stripToolCallBlocksForDisplay(t);
        }
      }, runs: 11);
      final toJson = timeIt((_) {
        for (final m in messages) {
          m.toJson();
        }
      }, runs: 11);
      final jsonList = messages.map((m) => m.toJson()).toList();
      final enc = timeIt((_) => jsonEncode({'messages': jsonList}), runs: 11);
      final s = jsonEncode({'messages': jsonList});
      final u8 = timeIt((_) => utf8.encode(s), runs: 11);
      final bytes = utf8.encode(s);
      final sha = timeIt((_) => sha256.convert(bytes), runs: 11);

      // ignore: avoid_print
      print(
        'BENCH n=$n json=${(jsonBytes / 1024).round()}KiB  '
        'unchanged=${unchanged.round()}us  token=${token.round()}us  '
        'tokenAngle=${tokenAngle.round()}us  '
        'append=${append.round()}us  |  parts: strip=${strip.round()}us '
        'toJson=${toJson.round()}us jsonEncode=${enc.round()}us '
        'utf8=${u8.round()}us sha256=${sha.round()}us',
      );
      await ChatStorageService.reset();
    });
  }
}
