// Benchmark: the chat list costs of CHAT-247 (audit items 2, 4, 5, 23).
//
// - savedChats (23): a read, and the first read after one chat changed,
//   against the old getter (filter, sort and copy on each read).
// - checkpoint gate (2): what a listener now pays per change event to learn
//   that nothing it shows changed (`sidebarListKey`, `trayRecentChatsKey`).
// - desktop search (4): 500 chats of 100 messages, typing "kernel" key by
//   key: the old filter against the index; also the one-time index build and
//   the longest slice of its warm-up. Hits are checked equal.
// - delete (5): a chat with 10 images on a backend with 80 ms per call:
//   time until the chat is out of savedChats, until deleteChat returns, and
//   the number of Storage calls for the images.
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/chat_list_bench.dart

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/storage/chat_dirty_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/media/services/image_delete_queue.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/app/desktop/tray_menu_model.dart';
import 'package:chuk_chat/features/chat/sidebar/chat_search_index.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_common.dart';

import '../support/kv_cache_test_env.dart';

const List<String> _words = <String>[
  'the',
  'chat',
  'answer',
  'model',
  'token',
  'stream',
  'cache',
  'Kiel',
  'Wetter',
  'heute',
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
  'scheduler',
  'thread',
  'socket',
  'Linux',
  'build',
  'release',
  'Flutter',
  'sidebar',
  'search',
  'index',
  'memory',
  'garbage',
  'collector',
  'compile',
  'isolate',
  'frame',
];

String _text(Random r, int words) {
  final StringBuffer b = StringBuffer();
  for (int i = 0; i < words; i++) {
    if (i > 0) b.write(r.nextInt(12) == 0 ? '.\n' : ' ');
    b.write(_words[r.nextInt(_words.length)]);
  }
  return b.toString();
}

/// [chats] chats of [messages] messages (about 60 words each), newest
/// first. "kernel" is in [hits] of them, at a random message.
void _seed(Random r, int chats, int messages, {int hits = 7}) {
  ChatStorageState.chatsById.clear();
  final DateTime base = DateTime.utc(2026, 12, 10, 12);
  final Set<int> withKernel = <int>{};
  while (withKernel.length < hits) {
    withKernel.add(r.nextInt(chats));
  }
  for (int c = 0; c < chats; c++) {
    final String id = 'c$c';
    final int kernelAt = withKernel.contains(c) ? r.nextInt(messages) : -1;
    ChatStorageState.chatsById[id] = StoredChat(
      id: id,
      messages: <ChatMessage>[
        for (int m = 0; m < messages; m++)
          ChatMessage(
            role: m.isEven ? 'user' : 'assistant',
            text: m == kernelAt
                ? '${_text(r, 30)} the Kernel panics ${_text(r, 30)}'
                : _text(r, 60),
          ),
      ],
      createdAt: base.subtract(Duration(minutes: c * 13)),
      updatedAt: base.subtract(Duration(minutes: c * 11)),
      isStarred: c % 50 == 0,
      title: 'Chat $c ${_words[c % _words.length]}',
    );
  }
}

/// The getter before CHAT-247: filter, sort and copy on every read.
List<StoredChat> _oldSavedChats() {
  final list = ChatStorageState.chatsById.values
      .where((chat) => !ChatOrigin.isAgentsThread(chat.id))
      .toList();
  list.sort((a, b) {
    final aTime = a.updatedAt ?? a.createdAt;
    final bTime = b.updatedAt ?? b.createdAt;
    return bTime.compareTo(aTime);
  });
  return List.unmodifiable(list);
}

/// The desktop filter before CHAT-247, verbatim.
List<StoredChat> _oldFilter(List<StoredChat> saved, String searchQuery) {
  final lowerQuery = searchQuery.toLowerCase();
  return saved.where((chat) {
    final titleMatches = deriveSidebarChatTitle(chat)
        .toLowerCase()
        .contains(lowerQuery);
    if (titleMatches) return true;
    return (chat.messagesOrNull ?? const []).any(
      (message) => message.text.toLowerCase().contains(lowerQuery),
    );
  }).toList();
}

double _microsPer(int runs, void Function() body) {
  for (int i = 0; i < 3; i++) {
    body();
  }
  final Stopwatch w = Stopwatch()..start();
  for (int i = 0; i < runs; i++) {
    body();
  }
  return w.elapsedMicroseconds / runs;
}

String _ms(double micros) => '${(micros / 1000).toStringAsFixed(3)} ms';

void _print(String line) {
  // ignore: avoid_print
  print('[bench] $line');
}

class _SlowBackend extends ChatDeleteBackend {
  _SlowBackend(this.paths, this.rtt);
  final List<String> paths;
  final Duration rtt;
  int calls = 0;

  @override
  Future<List<String>> imagePaths(String userId, String chatId) async {
    calls++;
    await Future<void>.delayed(rtt);
    return paths;
  }

  @override
  Future<void> deleteRow(String userId, String chatId) async {
    calls++;
    await Future<void>.delayed(rtt);
  }
}

void main() {
  tearDown(() {
    ChatStorageState.chatsById.clear();
    ChatStorageState.recentlyDeletedChats.clear();
  });

  test('savedChats: read and change cost, 500 chats', () {
    _seed(Random(1), 500, 1);
    final double oldRead = _microsPer(2000, _oldSavedChats);
    final double newRead = _microsPer(200000, () {
      ChatStorageState.savedChats;
    });
    int n = 0;
    final double newChanged = _microsPer(2000, () {
      final StoredChat c = ChatStorageState.chatsById['c250']!;
      ChatStorageState.chatsById['c250'] = c.copyWith(
        updatedAt: DateTime.utc(2027, 1, 1).add(Duration(seconds: n++)),
      );
      ChatStorageState.savedChats;
    });
    expect(ChatStorageState.savedChats, _oldSavedChats());
    _print(
      'savedChats read: old ${_ms(oldRead)}, new ${_ms(newRead)} '
      '(${(oldRead / newRead).toStringAsFixed(0)}x); '
      'first read after one change: ${_ms(newChanged)}',
    );
  });

  test('checkpoint gate: per-event key cost, 500 chats', () {
    _seed(Random(2), 500, 1);
    final List<StoredChat> saved = ChatStorageState.savedChats;
    final double sidebarKey = _microsPer(2000, () => sidebarListKey(saved));
    final double trayKey = _microsPer(20000, () => trayRecentChatsKey(saved));
    final double oldListenerWork = _microsPer(2000, () {
      List<StoredChat>.from(_oldSavedChats());
    });
    _print(
      'checkpoint gate: sidebar/root key ${_ms(sidebarKey)}, '
      'tray key ${_ms(trayKey)}; old sidebar listener before its rebuild '
      '(sort + copy) ${_ms(oldListenerWork)}',
    );
  });

  test('desktop search: 500 chats x 100 messages, typing "kernel"', () {
    _seed(Random(3), 500, 100);
    final List<StoredChat> saved = ChatStorageState.savedChats;
    int chars = 0;
    for (final StoredChat c in saved) {
      for (final ChatMessage m in c.messages) {
        chars += m.text.length;
      }
    }
    final ChatSearchIndex index = ChatSearchIndex(
      titleOf: deriveSidebarChatTitle,
    );
    final Stopwatch build = Stopwatch()..start();
    index.filter(saved, 'k');
    build.stop();

    const String word = 'kernel';
    final List<double> oldPer = <double>[];
    final List<double> newPer = <double>[];
    for (int i = 1; i <= word.length; i++) {
      final String q = word.substring(0, i);
      expect(
        index.filter(saved, q.toLowerCase()).map((c) => c.id).toList(),
        _oldFilter(saved, q).map((c) => c.id).toList(),
        reason: q,
      );
      oldPer.add(_microsPer(3, () => _oldFilter(saved, q)));
      newPer.add(_microsPer(200, () => index.filter(saved, q)));
    }
    // A query no chat holds: the old filter's worst case.
    const String miss = 'zqxv';
    expect(index.filter(saved, miss), _oldFilter(saved, miss));
    final double oldMiss = _microsPer(3, () => _oldFilter(saved, miss));
    final double newMiss = _microsPer(200, () => index.filter(saved, miss));

    double sum(List<double> l) => l.fold(0, (a, b) => a + b);
    double max(List<double> l) => l.reduce((a, b) => a > b ? a : b);
    _print(
      'search corpus: ${saved.length} chats, '
      '${(chars / 1e6).toStringAsFixed(1)} M chars; '
      'index build (once, sliced) ${_ms(build.elapsedMicroseconds * 1.0)}',
    );
    for (int i = 0; i < word.length; i++) {
      _print(
        '  "${word.substring(0, i + 1)}": old ${_ms(oldPer[i])}, '
        'new ${_ms(newPer[i])} '
        '(${(oldPer[i] / newPer[i]).toStringAsFixed(0)}x)',
      );
    }
    _print(
      'search per keystroke (6 keys, no throttle): '
      'old mean ${_ms(sum(oldPer) / 6)} max ${_ms(max(oldPer))}; '
      'new mean ${_ms(sum(newPer) / 6)} max ${_ms(max(newPer))}; '
      'miss "zqxv": old ${_ms(oldMiss)}, new ${_ms(newMiss)}',
    );
    _print(
      'search with the 150 ms throttle, 6 keys typed within 150 ms: '
      'old ${_ms(sum(oldPer))} (6 runs), new ${_ms(newPer.first + newPer.last)} '
      '(2 runs: first and last key)',
    );
  });

  test('search warm-up: longest slice on the UI isolate', () async {
    _seed(Random(4), 500, 100);
    final List<StoredChat> saved = ChatStorageState.savedChats;
    final ChatSearchIndex index = ChatSearchIndex(
      titleOf: deriveSidebarChatTitle,
    );
    final Stopwatch slice = Stopwatch()..start();
    int longest = 0;
    int slices = 0;
    final Timer ticker = Timer.periodic(Duration.zero, (_) {
      longest = max(longest, slice.elapsedMicroseconds);
      slices++;
      slice.reset();
    });
    await index.warmUp(saved);
    ticker.cancel();
    longest = max(longest, slice.elapsedMicroseconds);
    _print(
      'warm-up: $slices slices, longest ${_ms(longest * 1.0)} '
      '(entries built ${index.builtCount})',
    );
  });

  test('delete: chat with 10 images, 80 ms per call', () async {
    final Directory dir = await useTempKvCache();
    addTearDown(() => disposeTempKvCache(dir));
    ChatDirtyStore.reset();
    ImageDeleteQueue.reset();
    final Map<String, String> kv = <String, String>{};
    ImageDeleteQueue.readKv = (k) async => kv[k];
    ImageDeleteQueue.writeKv = (k, v) async => kv[k] = v;
    final List<List<String>> removeCalls = <List<String>>[];
    ImageDeleteQueue.remove = (paths) async {
      removeCalls.add(paths);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    };
    final List<String> paths = <String>[
      for (int i = 0; i < 10; i++) 'user-1/img$i.enc',
    ];
    final _SlowBackend backend = _SlowBackend(
      paths,
      const Duration(milliseconds: 80),
    );
    ChatStorageCrud.deleteBackend = backend;
    addTearDown(() {
      ChatStorageCrud.deleteBackend = const SupabaseChatDeleteBackend();
    });

    _seed(Random(5), 50, 1);
    final Stopwatch w = Stopwatch()..start();
    final Future<void> done = ChatStorageCrud.deleteChatFor('user-1', 'c3');
    final int offListMicros = w.elapsedMicroseconds;
    final bool off = ChatStorageService.savedChats.every((c) => c.id != 'c3');
    await done;
    final int returnedMicros = w.elapsedMicroseconds;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(off, isTrue);
    expect(removeCalls.length, 1);
    expect(removeCalls.single.toSet(), paths.toSet());
    expect(ImageDeleteQueue.pending, isEmpty);
    _print(
      'delete: off the list after ${_ms(offListMicros * 1.0)} '
      '(no await in between), deleteChat returned after '
      '${_ms(returnedMicros * 1.0)} (${backend.calls} row calls), '
      'images: ${removeCalls.length} Storage call for ${paths.length}; '
      'old: 1 + ${paths.length} + 1 calls in series before the list changed '
      '(${(paths.length + 2) * 80} ms at 80 ms) + 100 ms event debounce',
    );
  });
}
