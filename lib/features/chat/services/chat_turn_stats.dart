// lib/features/chat/services/chat_turn_stats.dart
//
// The numbers of the last reply in each chat: its speed (tok/s) and its token
// usage. The streaming manager writes them as the frames arrive; the stats row
// under the composer reads them. Kept apart from the message maps so the row
// updates the moment the reply ends, without a rebuild of the chat screen.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/models/turn_usage.dart';
import 'package:chuk_chat/features/chat/prompt_cache/reasoning_replay.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';

/// The last reply's numbers in one chat.
@immutable
class ChatTurnStatsEntry {
  const ChatTurnStatsEntry({
    this.tps,
    this.usage,
    this.passes = const <Object, TurnUsage>{},
  });

  /// Tokens per second of the last reply. Null when unknown.
  final double? tps;

  /// Token usage of the last reply. Null when the server sent none.
  final TurnUsage? usage;

  /// The last usage of each pass of the running reply, keyed by the pass
  /// (its stream). A pass can send several usage frames; the last one counts.
  final Map<Object, TurnUsage> passes;

  bool get isEmpty => tps == null && usage == null;

  ChatTurnStatsEntry copyWith({
    double? tps,
    TurnUsage? usage,
    Map<Object, TurnUsage>? passes,
  }) => ChatTurnStatsEntry(
    tps: tps ?? this.tps,
    usage: usage ?? this.usage,
    passes: passes ?? this.passes,
  );
}

/// Per-chat last tok/s and last usage. One process-wide instance.
class ChatTurnStats extends ChangeNotifier {
  ChatTurnStats._();

  static final ChatTurnStats instance = ChatTurnStats._();

  /// Most chats kept. The oldest entry goes first.
  static const int _maxChats = 64;

  final Map<String, ChatTurnStatsEntry> _byChat =
      <String, ChatTurnStatsEntry>{};

  /// The last reply's numbers in [chatId], or null when none are known.
  ChatTurnStatsEntry? of(String? chatId) =>
      chatId == null ? null : _byChat[chatId];

  /// The last usage in [chatId], or null.
  TurnUsage? usageOf(String? chatId) => of(chatId)?.usage;

  /// Reads the usage stored on the last answer of a chat (`message['usage']`
  /// after a reload). The app's reader looks in the loaded chats; tests set
  /// their own.
  static TurnUsage? Function(String chatId) storedUsageReader =
      _readStoredUsage;

  static TurnUsage? _readStoredUsage(String chatId) {
    final messages = ChatStorageService.getChatById(chatId)?.messagesOrNull;
    if (messages == null) return null;
    return lastStoredUsage(messages.map((m) => (m.role, m.usage)));
  }

  /// The usage of the last answer in [messages] (`(role, usage)` pairs),
  /// or null when the last answer has none.
  @visibleForTesting
  static TurnUsage? lastStoredUsage(Iterable<(String, String?)> messages) {
    TurnUsage? last;
    var seen = false;
    for (final (role, usage) in messages) {
      if (role == 'user') continue;
      seen = true;
      last = TurnUsage.tryDecode(usage);
    }
    return seen ? last : null;
  }

  /// What the stats row shows for [chatId]: the live numbers of this app
  /// session, else the usage stored on the chat's last answer, so the row
  /// is not empty after a restart. Never used to stamp a new answer: a
  /// reply without usage must not inherit the one before it.
  ChatTurnStatsEntry? displayOf(String? chatId) {
    if (chatId == null) return null;
    final live = _byChat[chatId];
    if (live != null && !live.isEmpty) return live;
    final stored = storedUsageReader(chatId);
    if (stored == null) return live;
    return ChatTurnStatsEntry(usage: stored);
  }

  /// A new turn starts in [chatId]: the numbers of the reply before it are
  /// dropped, so a reply that gets no usage of its own never stores (or
  /// anchors a compaction estimate on) the previous reply's usage. The
  /// stats row shows the stored usage of the last answer meanwhile.
  void beginTurn(String chatId) {
    if (_byChat.remove(chatId) != null) notifyListeners();
  }

  /// Record the speed of the reply that is running in [chatId].
  void recordTps(String chatId, double tps) {
    if (!tps.isFinite || tps <= 0) return;
    _put(
      chatId,
      (_byChat[chatId] ?? const ChatTurnStatsEntry()).copyWith(tps: tps),
    );
  }

  /// Record a server `usage` object for [chatId]. Within one [pass] (a
  /// stream) the last value wins: a stream can send several, and the final
  /// one has the full counts. Across passes the prompt and cached tokens add
  /// up, so the cache hit covers the whole reply, not only its last pass.
  void recordUsage(String chatId, Map<String, dynamic> raw, {Object? pass}) {
    final TurnUsage? usage = TurnUsage.fromServer(raw);
    if (usage == null) return;
    final ChatTurnStatsEntry entry =
        _byChat[chatId] ?? const ChatTurnStatsEntry();
    final Map<Object, TurnUsage> passes = <Object, TurnUsage>{
      ...entry.passes,
      pass ?? '': usage,
    };
    int? prompt = 0, cached = 0;
    for (final TurnUsage p in passes.values) {
      final int? passPrompt = p.promptTokens, passCached = p.cachedTokens;
      prompt = passPrompt == null || prompt == null
          ? null
          : prompt + passPrompt;
      cached = passCached == null || cached == null
          ? null
          : cached + passCached;
    }
    _put(
      chatId,
      entry.copyWith(
        usage: usage.withTurnTotals(
          prompt: prompt,
          cached: cached,
          passes: passes.length,
        ),
        passes: passes,
      ),
    );
  }

  /// Move the numbers of [fromChatId] to [toChatId] (a new chat gets its id
  /// after the first reply started).
  void rename(String fromChatId, String toChatId) {
    if (fromChatId == toChatId) return;
    final String? signed = _signedReasoning.remove(fromChatId);
    if (signed != null) _signedReasoning[toChatId] = signed;
    final ChatTurnStatsEntry? entry = _byChat.remove(fromChatId);
    if (entry == null) return;
    _put(toChatId, entry);
  }

  void _put(String chatId, ChatTurnStatsEntry entry) {
    _byChat.remove(chatId);
    _byChat[chatId] = entry;
    while (_byChat.length > _maxChats) {
      _byChat.remove(_byChat.keys.first);
    }
    notifyListeners();
  }

  @visibleForTesting
  void debugReset() {
    _byChat.clear();
    _signedReasoning.clear();
    _contextLengths.clear();
    notifyListeners();
  }

  // ── Signed reasoning of the last pass ──────────────────────────────

  /// chatId → the `SignedReasoning` JSON of the pass that runs or ran last
  /// (prompt_cache/reasoning_replay.dart). Cleared when a pass starts, so
  /// an answer is stamped only with blocks of its own pass. No listeners:
  /// nothing on screen shows it.
  final Map<String, String> _signedReasoning = <String, String>{};

  /// The signed reasoning of the last pass in [chatId] as the JSON string
  /// stored on the answer (`message['signedReasoning']`), or null.
  String? signedReasoningOf(String? chatId) =>
      chatId == null ? null : _signedReasoning[chatId];

  /// Stamps [message] (an answer's message map) with the signed reasoning
  /// of [chatId]'s last pass, or removes the one of an earlier answer
  /// (a regenerated answer must not keep the old blocks).
  void stampSignedReasoning(Map<String, Object?> message, String? chatId) {
    final String? signed = signedReasoningOf(chatId);
    if (signed == null) {
      message.remove(kSignedReasoningField);
    } else {
      message[kSignedReasoningField] = signed;
    }
  }

  /// A pass starts in [chatId]: the blocks of the pass before it go.
  void clearSignedReasoning(String chatId) => _signedReasoning.remove(chatId);

  /// Record the signed reasoning ([record], `SignedReasoning.toJson`) of
  /// the pass that runs in [chatId].
  void recordSignedReasoning(String chatId, Map<String, dynamic> record) {
    _signedReasoning.remove(chatId);
    _signedReasoning[chatId] = jsonEncode(record);
    while (_signedReasoning.length > _maxChats) {
      _signedReasoning.remove(_signedReasoning.keys.first);
    }
  }

  // ── Context length of a model ──────────────────────────────────────

  /// `modelId|providerSlug` → context length, read once from the catalogue.
  final Map<String, int?> _contextLengths = <String, int?>{};

  /// The cached context length, or null when it was not read yet.
  int? cachedContextLength(String modelId, String? providerSlug) =>
      _contextLengths['$modelId|${providerSlug ?? ''}'];

  /// The context length of [modelId] on [providerSlug] (else the largest
  /// any provider offers), from the stored model catalogue. Null when the
  /// catalogue does not list it.
  Future<int?> contextLengthFor(String modelId, String? providerSlug) async {
    if (modelId.isEmpty) return null;
    final String key = '$modelId|${providerSlug ?? ''}';
    if (_contextLengths.containsKey(key)) return _contextLengths[key];
    List<Map<String, dynamic>> models;
    try {
      models = await ModelCacheService.loadAvailableModels();
    } catch (_) {
      return null;
    }
    final int? length = contextLengthFromCatalogue(
      models,
      modelId,
      providerSlug,
    );
    _contextLengths[key] = length;
    if (length != null) notifyListeners();
    return length;
  }

  /// Pure lookup over a catalogue list (`/v1/models_info` entries).
  @visibleForTesting
  static int? contextLengthFromCatalogue(
    List<Map<String, dynamic>> models,
    String modelId,
    String? providerSlug,
  ) {
    for (final Map<String, dynamic> model in models) {
      if (model['id'] != modelId) continue;
      final Object? providers = model['providers'];
      int? best;
      if (providers is List) {
        for (final Object? p in providers) {
          if (p is! Map) continue;
          final int? length = _int(p['context_length']);
          if (length == null || length <= 0) continue;
          if (providerSlug != null && p['slug'] == providerSlug) return length;
          if (best == null || length > best) best = length;
        }
      }
      return best ?? _int(model['context_length']);
    }
    return null;
  }

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}
