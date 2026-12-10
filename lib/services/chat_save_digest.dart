import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:chuk_chat/models/chat_message.dart';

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

  /// Drops the mapping memo of [chatId] (deleted chat).
  static void forget(String chatId) => _memos.remove(chatId);

  /// Drops every mapping memo (sign-out, reset).
  static void clear() => _memos.clear();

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
      if (prev != null &&
          _sameValue(prev.external, ext) &&
          _sameMap(m, prev.snapshot)) {
        entry = prev;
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
    final hex = sha256.convert(<int>[
      ...?prefix,
      if (customName == null) 0 else 1,
      if (customName != null) ...utf8.encode(customName),
    ]).toString();
    if (last != null) {
      last
        ..finalName = customName
        ..finalHex = hex;
    }
    return hex;
  }

  static List<int> _ownDigest(ChatMessage m) =>
      sha256.convert(utf8.encode(jsonEncode(m.toJson()))).bytes;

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

  static bool _sameMap(Map<String, dynamic> m, List<Object?> snapshot) {
    if (m.length * 2 != snapshot.length) return false;
    var i = 0;
    for (final e in m.entries) {
      if (!_sameValue(snapshot[i], e.key)) return false;
      if (!_sameValue(snapshot[i + 1], e.value)) return false;
      i += 2;
    }
    return true;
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
