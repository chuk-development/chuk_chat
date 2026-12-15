// The desktop sidebar's chat search, kept as a lower-case index (CHAT-247).
//
// The old filter lower-cased the text of every message of every loaded chat
// on each keystroke, on the UI isolate: with 500 loaded chats of 100
// messages that is megabytes of string work per key (CHAT-234). This index
// lower-cases a chat once, when the chat object changes, and keeps a bit set
// of the letters, letter pairs and letter triples its messages contain. A
// query is first checked against the bit set: a chat without one of the
// query's triples cannot hold the query and costs a few array reads. Only
// the chats that pass are scanned with `contains`.
//
// The hits are the same as the old filter's: a chat matches when its
// lower-cased sidebar title or the lower-cased text of one of its messages
// contains the lower-cased query, and the hits keep the order of the input
// list.

import 'dart:async';
import 'dart:typed_data';

import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';

/// Joins the lower-cased messages of a chat in [_ChatSearchEntry.text]. A
/// query that holds this character is checked message by message instead.
const String _kMessageSeparator = '\u0000';

/// Smallest and largest bit set per chat, in bits (powers of two).
const int _kMinBloomBits = 256;
const int _kMaxBloomBits = 1 << 17;

class _ChatSearchEntry {
  _ChatSearchEntry(this.chat, this.title, this.text, this.bloom);

  /// The chat object the entry was built from. A new object (a save, a
  /// rename, a sync) builds the entry again.
  final StoredChat chat;
  final String title;

  /// The lower-cased messages, joined by [_kMessageSeparator].
  final String text;

  /// Grams of [text]; null when the chat has no message text in memory.
  final Uint32List? bloom;
}

class ChatSearchIndex {
  ChatSearchIndex({required this.titleOf});

  /// The title the sidebar shows for a chat. Searched like the messages.
  final String Function(StoredChat chat) titleOf;

  final Map<String, _ChatSearchEntry> _entries = <String, _ChatSearchEntry>{};

  /// Number of entries built since the index was made. For tests and the
  /// benchmark.
  int get builtCount => _builtCount;
  int _builtCount = 0;

  /// The chats of [chats] whose title or one of whose messages contains
  /// [lowerQuery] (already lower-cased, not empty), in the order of [chats].
  /// Builds the entries that are missing or stale on the way.
  List<StoredChat> filter(List<StoredChat> chats, String lowerQuery) {
    final List<StoredChat> hits = <StoredChat>[];
    final List<int>? grams = _queryGrams(lowerQuery);
    for (final StoredChat chat in chats) {
      if (_matches(_entryFor(chat), lowerQuery, grams)) hits.add(chat);
    }
    _dropMissing(chats);
    return hits;
  }

  /// Builds the entries of [chats] ahead of a search, giving the event loop
  /// back after each [slice] of work so no frame is dropped. Stops early
  /// when [isCancelled] says so.
  Future<void> warmUp(
    List<StoredChat> chats, {
    Duration slice = const Duration(milliseconds: 6),
    bool Function()? isCancelled,
  }) async {
    final Stopwatch watch = Stopwatch()..start();
    for (final StoredChat chat in chats) {
      if (isCancelled?.call() ?? false) return;
      _entryFor(chat);
      if (watch.elapsed >= slice) {
        await Future<void>.delayed(Duration.zero);
        watch.reset();
      }
    }
  }

  /// Forgets every entry (sign-out, a new account).
  void clear() => _entries.clear();

  _ChatSearchEntry _entryFor(StoredChat chat) {
    final _ChatSearchEntry? entry = _entries[chat.id];
    if (entry != null && identical(entry.chat, chat)) return entry;
    return _entries[chat.id] = _build(chat);
  }

  _ChatSearchEntry _build(StoredChat chat) {
    _builtCount++;
    final String title = titleOf(chat).toLowerCase();
    final List<ChatMessage> messages = chat.messagesOrNull ?? const [];
    if (messages.isEmpty) return _ChatSearchEntry(chat, title, '', null);
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < messages.length; i++) {
      if (i > 0) buffer.write(_kMessageSeparator);
      // Each message on its own, as the old filter did: a lower-case mapping
      // that looks at the next character must not see the next message.
      buffer.write(messages[i].text.toLowerCase());
    }
    final String text = buffer.toString();
    return _ChatSearchEntry(chat, title, text, _bloomOf(text));
  }

  bool _matches(_ChatSearchEntry entry, String lowerQuery, List<int>? grams) {
    if (entry.title.contains(lowerQuery)) return true;
    final Uint32List? bloom = entry.bloom;
    if (bloom == null) return false;
    if (lowerQuery.contains(_kMessageSeparator)) {
      // Cannot use the joined text; ask each message as the old filter did.
      return (entry.chat.messagesOrNull ?? const []).any(
        (ChatMessage m) => m.text.toLowerCase().contains(lowerQuery),
      );
    }
    if (grams != null) {
      final int mask = bloom.length * 32 - 1;
      for (final int hash in grams) {
        final int bit = hash & mask;
        if (bloom[bit >> 5] & (1 << (bit & 31)) == 0) return false;
      }
    }
    return entry.text.contains(lowerQuery);
  }

  void _dropMissing(List<StoredChat> chats) {
    if (_entries.length <= chats.length) return;
    final Set<String> live = <String>{for (final c in chats) c.id};
    _entries.removeWhere((String id, _) => !live.contains(id));
  }

  /// The grams a text must hold to contain [lowerQuery]: its one letter, its
  /// letter pair, or all its triples. Null for a query the set cannot test.
  static List<int>? _queryGrams(String lowerQuery) {
    final int n = lowerQuery.length;
    if (n == 0) return null;
    if (n == 1) return <int>[_hash1(lowerQuery.codeUnitAt(0))];
    if (n == 2) {
      return <int>[_hash2(lowerQuery.codeUnitAt(0), lowerQuery.codeUnitAt(1))];
    }
    return <int>[
      for (int i = 0; i + 2 < n; i++)
        _hash3(
          lowerQuery.codeUnitAt(i),
          lowerQuery.codeUnitAt(i + 1),
          lowerQuery.codeUnitAt(i + 2),
        ),
    ];
  }

  static Uint32List _bloomOf(String text) {
    // About four bits per character keeps the set sparse enough that a
    // three-triple query rejects nearly every chat that does not hold it.
    int bits = _kMinBloomBits;
    while (bits < text.length * 4 && bits < _kMaxBloomBits) {
      bits <<= 1;
    }
    final Uint32List bloom = Uint32List(bits >> 5);
    final int mask = bits - 1;
    void set(int hash) {
      final int bit = hash & mask;
      bloom[bit >> 5] |= 1 << (bit & 31);
    }

    int a = -1;
    int b = -1;
    for (int i = 0; i < text.length; i++) {
      final int c = text.codeUnitAt(i);
      set(_hash1(c));
      if (b >= 0) set(_hash2(b, c));
      if (a >= 0) set(_hash3(a, b, c));
      a = b;
      b = c;
    }
    return bloom;
  }

  // One hash family per gram length, so a pair never collides with a single
  // letter by design. Mixed with a 32-bit multiply (Knuth).
  static int _mix(int x) => ((x * 0x9E3779B1) & 0xFFFFFFFF) >> 7;
  static int _hash1(int c) => _mix(c + 0x01000000);
  static int _hash2(int a, int b) => _mix(((a << 16) ^ b) + 0x02000000);
  static int _hash3(int a, int b, int c) =>
      _mix(((a << 20) ^ (b << 10) ^ c) + 0x03000000);
}
