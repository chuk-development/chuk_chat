// Benchmark: opening a long chat from the cache, and its first save
// (CHAT-229).
//
// Before CHAT-229 opening a cached chat inflated the stored frame on the UI
// isolate, copied the JSON into a `compute` isolate to parse it, built every
// `ChatMessage` back on the UI isolate, and the first save after the open
// mapped and hashed the whole chat twice there (stored digest + save
// digest). Now the cache row comes back undecoded, one background isolate
// reads it into messages, and a second one builds the save seed
// (`ChatSaveDigest.buildSeed`) after the chat is shown.
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/open_chat_bench.dart
//
// What it prints, for 300 and 1000 messages (medians):
// - parts: each step of the old open, timed on this isolate;
// - open: the old and the new open, end to end (SQLite read included):
//   wall time and the time the UI isolate was blocked (a timer chain notes
//   every gap over 50 us; `max` is the longest single block);
// - save: the first save after the open, unchanged and with one new message,
//   old (no seed) and new (seed ready), plus how long the seed takes in the
//   background.
//
// The SQLite cache is the real `LocalChatCacheService` on a file under
// `_scratch/chat229/`.

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:chuk_chat/platform_specific/chat/chat_ui_helpers.dart';
import 'package:chuk_chat/services/chat_payload_codec.dart';
import 'package:chuk_chat/services/chat_storage_crud.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/chat_storage_state.dart';
import 'package:chuk_chat/services/chat_storage_sync.dart';
import 'package:chuk_chat/services/local_chat_cache_service.dart';
import 'package:chuk_chat/services/payload_compression.dart';
import 'package:archive/archive.dart' show Inflate;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'save_digest_bench.dart' show buildChat;

const String userId = 'bench-user-229';
const String chatId = '0a1b2c3d-0000-4000-8000-00000000c229';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.dir);

  final String dir;

  @override
  Future<String?> getApplicationSupportPath() async => dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;

  @override
  Future<String?> getTemporaryPath() async => dir;
}

double median(List<double> xs) {
  final s = [...xs]..sort();
  return s[s.length ~/ 2];
}

/// Wall time of [body], and how long this isolate's event loop was blocked
/// meanwhile: a timer chain notes the gap between its ticks; every gap over
/// [thresholdUs] counts as blocked. A synchronous body counts as one block.
Future<({double wall, double busy, double maxBlock})> probe(
  Future<void> Function() body, {
  int thresholdUs = 50,
}) async {
  final sw = Stopwatch()..start();
  var running = true;
  var last = 0;
  var busy = 0;
  var maxBlock = 0;
  void tick() {
    final now = sw.elapsedMicroseconds;
    final gap = now - last;
    last = now;
    if (gap > thresholdUs) {
      busy += gap;
      if (gap > maxBlock) maxBlock = gap;
    }
    if (running) Timer.run(tick);
  }

  // Let the chain settle first.
  last = sw.elapsedMicroseconds;
  Timer.run(tick);
  await Future<void>.delayed(const Duration(milliseconds: 2));
  busy = 0;
  maxBlock = 0;
  // The body's part before its first await blocks the next tick too, so
  // its gap counts it.
  final t0 = sw.elapsedMicroseconds;
  await body();
  final wall = sw.elapsedMicroseconds - t0;
  running = false;
  await Future<void>.delayed(const Duration(milliseconds: 1));
  return (
    wall: wall.toDouble(),
    busy: busy.toDouble(),
    maxBlock: maxBlock.toDouble(),
  );
}

/// `deserializePayloadAsync` as it was before CHAT-229: parse in an
/// isolate, build the messages here, yielding every 120.
Future<(List<ChatMessage>, String?)> oldDeserialize(String json) async {
  final result = await compute(deserializePayloadIsolate, json);
  final messages = <ChatMessage>[];
  for (var i = 0; i < result.messages.length; i++) {
    messages.add(ChatMessage.fromJson(result.messages[i]));
    if (i > 0 && i % 120 == 0) await Future<void>.delayed(Duration.zero);
  }
  return (messages, result.customName);
}

/// `decodeStoredPayload` of a deflate frame before CHAT-229: package:archive
/// `Inflate`, then the UTF-8 text.
String oldInflate(List<int> frame) => utf8.decode(
  Inflate(Uint8List.sublistView(frame as Uint8List, 6)).getBytes(),
);

/// The open before CHAT-229: `loadById` (the row, inflated on this isolate
/// with package:archive), then [oldDeserialize], then the chat in memory.
Future<StoredChat> oldOpen() async {
  final row = (await LocalChatCacheService.loadStoredById(userId, chatId))!;
  final json = oldInflate(row['payload'] as List<int>);
  final (messages, customName) = await oldDeserialize(json);
  final chat = StoredChat.fromRow(row, messages, customName: customName);
  ChatStorageState.chatsById[chatId] = chat;
  ChatStorageState.notifyChanges(chatId);
  return chat;
}

/// The open now: the row undecoded, then [ChatStorageCrud.openCachedRow].
Future<StoredChat> newOpen() async {
  final row = (await LocalChatCacheService.loadStoredById(userId, chatId))!;
  return ChatStorageCrud.openCachedRow(row);
}

List<Map<String, String>> uiMaps(StoredChat chat) =>
    chat.messages.map(ChatUiHelpers.messageToRawMap).toList();

String us(double v) =>
    v >= 10000 ? '${(v / 1000).toStringAsFixed(1)}ms' : '${v.round()}us';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUpAll(() async {
    dir = Directory('_scratch/chat229/db')..createSync(recursive: true);
    for (final f in dir.listSync()) {
      f.deleteSync(recursive: true);
    }
    PathProviderPlatform.instance = _FakePathProvider(dir.absolute.path);
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final n in <int>[300, 1000]) {
    test('open a cached chat, $n messages', () async {
      await ChatStorageService.reset();
      final messages = buildChat(n);
      final payload = encodeChatPayload(
        messages.map((m) => m.toJson()).toList(),
      );
      await LocalChatCacheService.upsert(
        userId,
        LocalChatCacheService.buildPlaintextRow(
          id: chatId,
          payload: payload,
          createdAt: '2026-11-01T00:00:00.000Z',
          isStarred: false,
          updatedAt: '2026-11-02T00:00:00.000Z',
          title: 'bench',
        ),
      );
      final frame = compressPayloadFast(payload);

      // --- parts of the old open, each on this isolate --------------------
      const partRuns = 11;
      double timeSync(void Function() f) {
        final xs = <double>[];
        for (var i = 0; i < partRuns + 2; i++) {
          final sw = Stopwatch()..start();
          f();
          sw.stop();
          if (i >= 2) xs.add(sw.elapsedMicroseconds.toDouble());
        }
        return median(xs);
      }

      final inflate = timeSync(() => oldInflate(frame));
      final inflateNew = timeSync(() => decodeStoredPayloadUtf8(frame));
      final parsed = deserializePayloadIsolate(payload);
      final parse = timeSync(() => deserializePayloadIsolate(payload));
      final utf8Bytes = decodeStoredPayloadUtf8(frame);
      final parseNew = timeSync(() => decodeChatPayloadUtf8(utf8Bytes));
      final build = timeSync(() {
        for (final m in parsed.messages) {
          ChatMessage.fromJson(m);
        }
      });
      final built = [for (final m in parsed.messages) ChatMessage.fromJson(m)];
      final fromRow = timeSync(
        () => StoredChat.fromRow(<String, dynamic>{
          'id': chatId,
          'created_at': '2026-11-01T00:00:00.000Z',
        }, built),
      );
      final populate = timeSync(() {
        for (final m in built) {
          ChatUiHelpers.messageToRawMap(m);
        }
      });
      final sqlNew = <double>[];
      final sqlBusy = <double>[];
      for (var i = 0; i < partRuns; i++) {
        final p = await probe(
          () => LocalChatCacheService.loadStoredById(userId, chatId),
        );
        sqlNew.add(p.wall);
        sqlBusy.add(p.busy);
      }
      // The floor of the new open: what blocks this isolate in each of its
      // steps, alone. `spawn`: an isolate that does nothing. `decodeOnly`:
      // the decode isolate's work without returning it (what is left is
      // the stop-the-world GC its allocations cause in the shared heap of
      // the isolate group). `decode`: the whole round trip.
      final isoRuns = <double>[];
      final floor = <String, List<double>>{};
      void addFloor(String k, double v) => (floor[k] ??= <double>[]).add(v);
      for (var i = 0; i < 21; i++) {
        var p = await probe(() async {
          await Isolate.run(() => 0);
        });
        addFloor('spawn', p.busy);
        p = await probe(() async {
          await Isolate.run(() {
            decodeStoredChat(frame);
            return 0;
          });
        });
        addFloor('decodeOnly', p.busy);
        addFloor('decodeOnlyMax', p.maxBlock);
        p = await probe(() => decodeStoredChatAsync(frame));
        isoRuns.add(p.wall);
        addFloor('decode', p.busy);
        addFloor('decodeMax', p.maxBlock);
      }
      String fl(String k) =>
          '${us(median(floor[k]!))} (min ${us((floor[k]!.toList()..sort()).first)})';

      // --- open and first save, old and new -------------------------------
      const runs = 11;
      final o = <String, List<double>>{};
      void add(String k, double v) => (o[k] ??= <double>[]).add(v);

      for (var i = 0; i < runs; i++) {
        // Old: no seed, the save maps and hashes everything.
        await ChatStorageService.reset();
        late StoredChat chat;
        var p = await probe(() async => chat = await oldOpen());
        add('oldOpenWall', p.wall);
        add('oldOpenBusy', p.busy);
        add('oldOpenMax', p.maxBlock);
        var maps = uiMaps(chat);
        var sw = Stopwatch()..start();
        final same = ChatStorageCrud.isUnchangedSave(chatId, maps);
        add('oldSave', sw.elapsedMicroseconds.toDouble());
        expect(same, isTrue);

        await ChatStorageService.reset();
        chat = await oldOpen();
        maps = uiMaps(chat)
          ..add({'sender': 'user', 'text': 'Und morgen in Kiel?'});
        sw = Stopwatch()..start();
        final changed = ChatStorageCrud.isUnchangedSave(chatId, maps);
        add('oldAppend', sw.elapsedMicroseconds.toDouble());
        expect(changed, isFalse);

        // New: the open, then the seed in the background.
        await ChatStorageService.reset();
        p = await probe(() async => chat = await newOpen());
        add('newOpenWall', p.wall);
        add('newOpenBusy', p.busy);
        add('newOpenMax', p.maxBlock);
        final seedProbe = await probe(
          () async => ChatStorageCrud.pendingSeed(chatId),
        );
        add('seedWall', seedProbe.wall);
        add('seedBusy', seedProbe.busy);
        add('seedMax', seedProbe.maxBlock);
        maps = uiMaps(chat);
        sw = Stopwatch()..start();
        final same2 = ChatStorageCrud.isUnchangedSave(chatId, maps);
        add('newSave', sw.elapsedMicroseconds.toDouble());
        expect(same2, isTrue);
        // The second save of the same chat (the steady state, CHAT-226).
        maps = uiMaps(chat);
        sw = Stopwatch()..start();
        ChatStorageCrud.isUnchangedSave(chatId, maps);
        add('newSave2', sw.elapsedMicroseconds.toDouble());

        await ChatStorageService.reset();
        chat = await newOpen();
        await ChatStorageCrud.pendingSeed(chatId);
        maps = uiMaps(chat)
          ..add({'sender': 'user', 'text': 'Und morgen in Kiel?'});
        sw = Stopwatch()..start();
        final changed2 = ChatStorageCrud.isUnchangedSave(chatId, maps);
        add('newAppend', sw.elapsedMicroseconds.toDouble());
        expect(changed2, isFalse);
      }
      double m(String k) => median(o[k]!);
      double lo(String k) => (o[k]!.toList()..sort()).first;

      // ignore: avoid_print
      print(
        'BENCH n=$n json=${(payload.length / 1024).round()}KiB '
        'frame=${(frame.length / 1024).round()}KiB\n'
        '  parts (this isolate): sqlite loadStoredById '
        'wall=${us(median(sqlNew))} uiBlocked=${us(median(sqlBusy))} | '
        'inflate old=${us(inflate)} (archive+utf8) new=${us(inflateNew)} '
        '(zlib) | parse old=${us(parse)} new=${us(parseNew)} (fused utf8) | '
        'fromJson=${us(build)} '
        'fromRow=${us(fromRow)} | ui populate (messageToRawMap, not '
        'storage)=${us(populate)} | new isolate round trip=${us(median(isoRuns))}\n'
        '  floor (uiBlocked): spawn=${fl('spawn')} '
        'decodeOnly=${fl('decodeOnly')} max ${fl('decodeOnlyMax')} '
        'decode=${fl('decode')} max ${fl('decodeMax')}\n'
        '  open  old: wall=${us(m('oldOpenWall'))} uiBlocked=${us(m('oldOpenBusy'))} '
        '(min ${us(lo('oldOpenBusy'))}) maxBlock=${us(m('oldOpenMax'))}\n'
        '  open  new: wall=${us(m('newOpenWall'))} uiBlocked=${us(m('newOpenBusy'))} '
        '(min ${us(lo('newOpenBusy'))}) maxBlock=${us(m('newOpenMax'))}\n'
        '  seed (background, after open): wall=${us(m('seedWall'))} '
        'uiBlocked=${us(m('seedBusy'))} maxBlock=${us(m('seedMax'))}\n'
        '  first save unchanged: old=${us(m('oldSave'))} new=${us(m('newSave'))} '
        '(second save ${us(m('newSave2'))})\n'
        '  first save +1 message: old=${us(m('oldAppend'))} '
        'new=${us(m('newAppend'))}',
      );
      await ChatStorageService.reset();
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
