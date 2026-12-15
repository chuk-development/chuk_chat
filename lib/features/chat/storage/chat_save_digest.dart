import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:chuk_chat/features/chat/models/chat_message.dart';

/// The change check of a chat save, made cheap for long chats (CHAT-226).
///
/// A turn saves its chat many times (every stream checkpoint, every tool
/// round, every auto-save tick), and most of those saves change nothing or
/// only the last message. The old check mapped every UI map to a message
/// (the tool-call strip on each answer is the expensive part), encoded the
/// whole chat to JSON and hashed it, on the UI isolate, on every save.
///
/// Two caches remove that work:
///
/// - [mapMessages] keeps, per chat, a copy of the keys and values of each map
///   of the last save and the message made from it. A map whose keys and
///   values are still the same (and whose outside input, see `external`, is
///   the same) gives the same message object again, without mapping it.
/// - [digest] chains per-message hashes: link i is
///   `sha256(link(i-1) + sha256(json(message i)))`. Each message object
///   carries its link (an [Expando]), so a save of the same objects hashes
///   nothing, and a changed or appended message costs one message's hash.
///
/// The digests live in memory only (`ChatStorageState.localDigest` and
/// `lastWrite`); nothing stores or sends them, so the format may change.
/// Two digests are equal exactly when the old full-JSON digests were: the
/// per-message JSON of every message in order, and the custom name.
class ChatSaveDigest {
  ChatSaveDigest._();

  /// How many chats keep a mapping memo. A memo holds the strings of the
  /// chat's maps, so only the chats saved last keep one.
  static const int _maxMemos = 8;

  static final Map<String, _ChatMemo> _memos = <String, _ChatMemo>{};

  static final Expando<_Link> _links = Expando<_Link>('ChatSaveDigestLink');

  /// Chat id -> the stored digest of the chat object opened last (CHAT-229).
  static final Map<String, _Seed> _seeds = <String, _Seed>{};

  /// Drops the mapping memo and the seed of [chatId] (deleted chat).
  static void forget(String chatId) {
    _memos.remove(chatId);
    _seeds.remove(chatId);
  }

  /// Drops every mapping memo and seed (sign-out, reset).
  static void clear() {
    _memos.clear();
    _seeds.clear();
  }

  /// Maps [maps] with [mapOne], skipping a map for which [keep] is false.
  /// A map equal to the one at the same place in [chatId]'s last call (all
  /// keys and values, in order, and the same [external] value) gives the
  /// message of that call again. [external] is what [mapOne] reads besides
  /// the map; [context] is what it reads that is the same for every map (a
  /// change drops the memo). Without a [chatId] nothing is kept.
  static List<ChatMessage> mapMessages({
    required String? chatId,
    required List<Map<String, dynamic>> maps,
    required bool Function(Map<String, dynamic>) keep,
    required ChatMessage Function(Map<String, dynamic>) mapOne,
    required Object? Function(Map<String, dynamic>) external,
    required Object? context,
  }) {
    if (chatId == null) {
      return [
        for (final m in maps)
          if (keep(m)) mapOne(m),
      ];
    }
    var memo = _memos.remove(chatId);
    if (memo == null || memo.context != context) {
      memo = _ChatMemo(context);
    }
    // Most recently used last; the oldest memo goes first.
    _memos[chatId] = memo;
    while (_memos.length > _maxMemos) {
      _memos.remove(_memos.keys.first);
    }

    final old = memo.entries;
    final next = List<_Entry>.filled(maps.length, _Entry.empty);
    final out = <ChatMessage>[];
    for (var i = 0; i < maps.length; i++) {
      final m = maps[i];
      final ext = external(m);
      final prev = i < old.length ? old[i] : null;
      _Entry entry;
      final same = prev != null && _sameValue(prev.external, ext)
          ? _sameMap(m, prev.snapshot)
          : _differs;
      if (prev != null && same == _identicalValues) {
        entry = prev;
      } else if (prev != null && same == _equalValues) {
        // Equal strings that are other objects (a seed built on another
        // isolate, see [buildSeed]): keep the message, take this map's
        // strings, so the next compare is by identity.
        entry = _Entry(_snapshot(m), ext, prev.message);
      } else {
        final kept = keep(m);
        entry = _Entry(_snapshot(m), ext, kept ? mapOne(m) : null);
      }
      next[i] = entry;
      final message = entry.message;
      if (message != null) out.add(message);
    }
    memo.entries = next;
    return out;
  }

  /// The digest of [messages] and [customName]. Equal for equal message
  /// JSON in the same order and the same name; see the class doc.
  static String digest(List<ChatMessage> messages, String? customName) {
    List<int>? prefix;
    ChatMessage? pred;
    _Link? last;
    for (final m in messages) {
      var link = _links[m];
      if (link == null ||
          !identical(link.pred, pred) ||
          !identical(link.predPrefix, prefix)) {
        final own = link?.own ?? _ownDigest(m);
        link = _Link(
          pred,
          prefix,
          own,
          sha256.convert(<int>[...?prefix, ...own]).bytes,
        );
        _links[m] = link;
      }
      prefix = link.prefix;
      pred = m;
      last = link;
    }
    final cached = last?.finalHex;
    if (cached != null && last?.finalName == customName) {
      return cached;
    }
    final hex = _finalHex(prefix, customName);
    if (last != null) {
      last
        ..finalName = customName
        ..finalHex = hex;
    }
    return hex;
  }

  // --------------------------------------------------------------------------
  // Seeds (CHAT-229): the first save after opening a chat.
  //
  // Opening a chat left both caches empty, so its first save mapped every
  // message twice (once for the stored digest, once for the save) and hashed
  // the whole chat twice, on the UI isolate. A seed does that work on another
  // isolate right after the chat is shown: [buildSeed] maps and hashes the
  // decoded payload there, [installSeed] puts the result in place here.
  // --------------------------------------------------------------------------

  /// Builds, on any isolate, what [installSeed] needs for a chat whose
  /// messages are [stored] and whose name is [customName].
  ///
  /// The chat screen hands a save the maps [uiMapOf] makes of the stored
  /// messages; [keep], [mapOne], [external] and [context] are the ones the
  /// save passes to [mapMessages]. [storedDigest] is the digest of the
  /// stored messages mapped from their JSON ([ChatMessage.toJson]), as the
  /// save path computes it for a chat that was only opened.
  static ChatSaveSeed buildSeed({
    required List<ChatMessage> stored,
    required String? customName,
    required Map<String, dynamic> Function(ChatMessage) uiMapOf,
    required bool Function(Map<String, dynamic>) keep,
    required ChatMessage Function(Map<String, dynamic>) mapOne,
    required Object? Function(Map<String, dynamic>) external,
    required Object? context,
  }) {
    // What the save maps the UI maps to, with the memo entries for them,
    // and next to it the stored digest's mapping of the same message from
    // its JSON. Both maps carry the same text, so [keep] agrees on them.
    final entries = List<_Entry>.filled(stored.length, _Entry.empty);
    final mapped = <ChatMessage>[];
    final mappedOwn = <List<int>>[];
    final storedOwn = <List<int>>[];
    for (var i = 0; i < stored.length; i++) {
      final m = uiMapOf(stored[i]);
      final message = keep(m) ? mapOne(m) : null;
      entries[i] = _Entry(_snapshot(m), external(m), message);
      final json = stored[i].toJson();
      final fromJson = keep(json) ? mapOne(json) : null;
      List<int>? own;
      if (message != null) {
        final messageJson = message.toJson();
        own = _ownDigestOfJson(messageJson);
        mapped.add(message);
        mappedOwn.add(own);
        // Most messages map to the same JSON both ways: one hash for both.
        if (fromJson != null) {
          final fromJsonJson = fromJson.toJson();
          storedOwn.add(
            _sameFlatJson(messageJson, fromJsonJson)
                ? own
                : _ownDigestOfJson(fromJsonJson),
          );
        }
      } else if (fromJson != null) {
        storedOwn.add(_ownDigestOfJson(fromJson.toJson()));
      }
    }
    final links = _chain(mapped, mappedOwn);
    if (links.isNotEmpty) {
      links.last
        ..finalName = customName
        ..finalHex = _finalHex(links.last.prefix, customName);
    }
    final storedDigest = _finalHex(_chainPrefix(storedOwn), customName);
    return ChatSaveSeed._(storedDigest, context, entries, mapped, links);
  }

  /// Puts [seed] in place for [chatId], whose opened copy is [chat].
  ///
  /// The mapping memo is set only when the chat has none: a memo there was
  /// made by a save since the open and is newer. The digest links go on the
  /// seed's own message objects, which nothing else holds. The stored digest
  /// counts only while [chat] is the copy in memory ([seededDigest]).
  static void installSeed(String chatId, Object chat, ChatSaveSeed seed) {
    if (!_memos.containsKey(chatId)) {
      _memos[chatId] = _ChatMemo(seed._context)..entries = seed._entries;
      while (_memos.length > _maxMemos) {
        _memos.remove(_memos.keys.first);
      }
    }
    for (var i = 0; i < seed._linked.length; i++) {
      _links[seed._linked[i]] = seed._links[i];
    }
    _seeds.remove(chatId);
    _seeds[chatId] = _Seed(chat, seed.storedDigest, seed._context);
    while (_seeds.length > _maxMemos) {
      _seeds.remove(_seeds.keys.first);
    }
  }

  /// The stored digest of [chatId] from its seed, when [chat] is the very
  /// object the seed was built for and the mapping [context] is the same.
  static String? seededDigest(String chatId, Object chat, Object? context) {
    final seed = _seeds[chatId];
    if (seed == null || !identical(seed.chat, chat)) return null;
    if (seed.context != context) return null;
    return seed.digest;
  }

  /// The links of [messages] as [digest] chains them, from their own
  /// hashes [own] (one per message).
  static List<_Link> _chain(List<ChatMessage> messages, List<List<int>> own) {
    final out = <_Link>[];
    List<int>? prefix;
    ChatMessage? pred;
    for (var i = 0; i < messages.length; i++) {
      final link = _Link(
        pred,
        prefix,
        own[i],
        sha256.convert(<int>[...?prefix, ...own[i]]).bytes,
      );
      out.add(link);
      prefix = link.prefix;
      pred = messages[i];
    }
    return out;
  }

  /// The chain value after the messages whose own hashes are [own].
  static List<int>? _chainPrefix(List<List<int>> own) {
    List<int>? prefix;
    for (final o in own) {
      prefix = sha256.convert(<int>[...?prefix, ...o]).bytes;
    }
    return prefix;
  }

  /// Whether two [ChatMessage.toJson] maps are equal: same keys in the same
  /// order (the JSON text follows it), equal scalar values. A nested value
  /// counts as different; the caller then hashes both.
  static bool _sameFlatJson(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length) return false;
    final ia = a.entries.iterator;
    final ib = b.entries.iterator;
    while (ia.moveNext() && ib.moveNext()) {
      final x = ia.current;
      final y = ib.current;
      if (x.key != y.key) return false;
      final v = x.value;
      final w = y.value;
      if (identical(v, w)) continue;
      if (v is String && w is String && v == w) continue;
      if (v is int && w is int && v == w) continue;
      if (v is bool && w is bool && v == w) continue;
      return false;
    }
    return true;
  }

  static String _finalHex(List<int>? prefix, String? customName) =>
      sha256.convert(<int>[
        ...?prefix,
        if (customName == null) 0 else 1,
        if (customName != null) ...utf8.encode(customName),
      ]).toString();

  static List<int> _ownDigest(ChatMessage m) => _ownDigestOfJson(m.toJson());

  static List<int> _ownDigestOfJson(Map<String, dynamic> json) =>
      sha256.convert(utf8.encode(jsonEncode(json))).bytes;

  /// Keys and values of [m] in iteration order: `[k0, v0, k1, v1, ...]`.
  static List<Object?> _snapshot(Map<String, dynamic> m) {
    final out = List<Object?>.filled(m.length * 2, null);
    var i = 0;
    for (final e in m.entries) {
      out[i++] = e.key;
      out[i++] = e.value;
    }
    return out;
  }

  static const int _differs = 0;
  static const int _identicalValues = 1;
  static const int _equalValues = 2;

  /// [_differs], or [_identicalValues] when every key and value of [m] is
  /// the object in [snapshot], or [_equalValues] when they are equal but at
  /// least one is another object.
  static int _sameMap(Map<String, dynamic> m, List<Object?> snapshot) {
    if (m.length * 2 != snapshot.length) return _differs;
    var i = 0;
    var allIdentical = true;
    for (final e in m.entries) {
      final k = snapshot[i];
      final v = snapshot[i + 1];
      if (!_sameValue(k, e.key)) return _differs;
      if (!_sameValue(v, e.value)) return _differs;
      if (allIdentical && !(identical(k, e.key) && identical(v, e.value))) {
        allIdentical = false;
      }
      i += 2;
    }
    return allIdentical ? _identicalValues : _equalValues;
  }

  /// Equal immutable values. A mutable value (a list, a map) is never
  /// trusted: it may have changed in place since it was copied.
  static bool _sameValue(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is String) return b is String && a == b;
    if (a is int) return b is int && a == b;
    if (a is double) return b is double && a == b;
    return false;
  }
}

/// What [ChatSaveDigest.buildSeed] made: built on another isolate, handed
/// over whole, installed with [ChatSaveDigest.installSeed].
class ChatSaveSeed {
  ChatSaveSeed._(
    this.storedDigest,
    this._context,
    this._entries,
    this._linked,
    this._links,
  );

  /// The digest of the stored chat (the save path's "opened" digest).
  final String storedDigest;
  final Object? _context;
  final List<_Entry> _entries;
  final List<ChatMessage> _linked;
  final List<_Link> _links;
}

class _Seed {
  const _Seed(this.chat, this.digest, this.context);

  final Object chat;
  final String digest;
  final Object? context;
}

class _ChatMemo {
  _ChatMemo(this.context);

  final Object? context;
  List<_Entry> entries = const <_Entry>[];
}

class _Entry {
  const _Entry(this.snapshot, this.external, this.message);

  static const _Entry empty = _Entry(<Object?>[], null, null);

  final List<Object?> snapshot;
  final Object? external;

  /// Null for a map that the save skips.
  final ChatMessage? message;
}

/// One message's place in a digest chain.
class _Link {
  _Link(this.pred, this.predPrefix, this.own, this.prefix);

  /// The message before this one and its chain value, when [prefix] was
  /// computed. Both must be the same objects for [prefix] to hold.
  final ChatMessage? pred;
  final List<int>? predPrefix;

  /// sha256 of this message's JSON.
  final List<int> own;

  /// The chain value up to and including this message.
  final List<int> prefix;

  /// The last final digest made with this message last, and its name.
  String? finalName;
  String? finalHex;
}
