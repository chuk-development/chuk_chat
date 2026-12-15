import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';

/// The reactions of a messenger thread (docs/REACTIONS.md, CHAT-288).
///
/// * The reader's own reaction per message, stored on this device.
/// * Feedback: a reaction on an agent's message is also queued here. The
///   next task of that thread carries the queue (`reactions` on the `task`
///   frame) and the agent sees it once, on that turn. A reaction never
///   starts a run by itself.
/// * The agent's live reaction on the user's message of the running turn
///   (the host's `reaction` frame). After the run the replay puts it on the
///   user row as [kAgentReactionKey].
class ChatReactionService extends ChangeNotifier {
  static final instance = ChatReactionService();
  final Map<String, Map<String, String>> _cache = {};
  final Map<String, Map<String, Map<String, String>>> _feedback = {};
  final Map<String, String> _liveAgent = {};
  final Map<String, Future<void>> _writes = {};

  @visibleForTesting
  void clearMemoryForTesting() {
    _cache.clear();
    _feedback.clear();
    _liveAgent.clear();
  }

  /// The row field a replay sets on a user message the agent reacted to.
  static const String kAgentReactionKey = 'agentReaction';

  /// The emoji the agent shows on the user's message while it works on it
  /// (docs/REACTIONS.md): the app draws it, the model pays nothing.
  static const String kWorkingReaction = '👀';

  /// The longest quoted start of a message that goes into the feedback.
  static const int kFeedbackExcerptChars = 80;

  static String messageKey(Map<String, String> message) {
    final id = message['messageId'];
    if (id != null && id.isNotEmpty) return 'id:$id';
    // Legacy messages have no persisted UUID. Do not use _uiKey, which changes
    // on every history replay. Hash instead of storing message text in prefs.
    return 'legacy:${sha256.convert(utf8.encode(jsonEncode([message['sender'] ?? message['role'], message['sentAt'], message['startedAt'], message['text'], message['images'], message['attachments']])))}';
  }

  String _key(String chatId, String? userId) {
    String account = userId ?? 'local';
    if (userId == null) {
      try {
        account = SupabaseService.auth.currentUser?.id ?? 'local';
      } catch (_) {}
    }
    return 'cowork.reactions.v1.${Uri.encodeComponent(account)}.${Uri.encodeComponent(chatId)}';
  }

  String? peek(String chatId, String messageId, {String? userId}) =>
      _cache[_key(chatId, userId)]?[messageId];

  Future<void> load(String chatId, {String? userId}) =>
      _loadKey(_key(chatId, userId));

  static String _feedbackKey(String key) =>
      key.replaceFirst('cowork.reactions.v1.', 'cowork.reactions.feedback.v1.');

  /// The start of [text] as one line, for the feedback the agent reads.
  static String feedbackExcerpt(String text) {
    final line = text
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .join(' ');
    if (line.length <= kFeedbackExcerptChars) return line;
    return '${line.substring(0, kFeedbackExcerptChars - 1).trimRight()}…';
  }

  /// The reactions on agent messages since the last task of [chatId], as the
  /// `task` frame's `reactions` field, and empties the queue. Synchronous:
  /// the queue was loaded with the thread ([load]). Empty = no field.
  List<Map<String, String>> takeFeedback(String chatId, {String? userId}) {
    final key = _key(chatId, userId);
    final pending = _feedback[key];
    if (pending == null || pending.isEmpty) return const [];
    final out = <Map<String, String>>[
      for (final entry in pending.values)
        <String, String>{
          'emoji': entry['emoji'] ?? '',
          'excerpt': entry['excerpt'] ?? '',
        },
    ];
    _feedback[key] = <String, Map<String, String>>{};
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.remove(_feedbackKey(key)))
          .catchError((Object _) => false),
    );
    return out;
  }

  /// The agent's live reaction on the user's message of the running turn.
  String? liveAgentReaction(String chatId) => _liveAgent[chatId];

  /// Sets (or with null clears) [liveAgentReaction] for [chatId].
  void setLiveAgentReaction(String chatId, String? emoji) {
    if (chatId.isEmpty || _liveAgent[chatId] == emoji) return;
    if (emoji == null || emoji.isEmpty) {
      _liveAgent.remove(chatId);
    } else {
      _liveAgent[chatId] = emoji;
    }
    notifyListeners();
  }

  Future<void> _loadKey(String key) async {
    if (_cache.containsKey(key)) return;
    final prefs = await SharedPreferences.getInstance();
    if (_cache.containsKey(key)) return;
    final result = <String, String>{};
    try {
      final decoded = jsonDecode(prefs.getString(key) ?? '{}');
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is String) {
            result[entry.key as String] = entry.value as String;
          }
        }
      }
    } on FormatException {
      /* Optional corrupt reactions must not break chat. */
    }
    final feedback = <String, Map<String, String>>{};
    try {
      final decoded = jsonDecode(prefs.getString(_feedbackKey(key)) ?? '{}');
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (entry.key is String && value is Map) {
            feedback[entry.key as String] = <String, String>{
              'emoji': '${value['emoji'] ?? ''}',
              'excerpt': '${value['excerpt'] ?? ''}',
            };
          }
        }
      }
    } on FormatException {
      /* A lost feedback queue only costs one hint to the agent. */
    }
    _feedback[key] = feedback;
    _cache[key] = result;
    notifyListeners();
  }

  /// Toggles the reader's reaction. [feedbackText] is the text of an agent
  /// message: then the new state also goes into the feedback queue
  /// ([takeFeedback]). Null (the user's own message, a plain chat) queues
  /// nothing.
  Future<void> toggle(
    String chatId,
    String messageId,
    String emoji, {
    String? userId,
    String? feedbackText,
  }) async {
    if (chatId.isEmpty || messageId.isEmpty || emoji.isEmpty) return;
    final key = _key(chatId, userId);
    final operation = (_writes[key] ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) async {
          await _loadKey(key);
          final next = Map<String, String>.of(_cache[key]!);
          if (next[messageId] == emoji) {
            next.remove(messageId);
          } else {
            next[messageId] = emoji;
          }
          final prefs = await SharedPreferences.getInstance();
          if (!await prefs.setString(key, jsonEncode(next))) {
            throw StateError('Could not save reaction');
          }
          _cache[key] = next;
          if (feedbackText != null) {
            final queue = Map<String, Map<String, String>>.of(
              _feedback[key] ?? const {},
            );
            final now = next[messageId];
            // The newest state wins: a reaction taken back before the next
            // turn tells the agent nothing.
            queue.remove(messageId);
            if (now != null) {
              queue[messageId] = <String, String>{
                'emoji': now,
                'excerpt': feedbackExcerpt(feedbackText),
              };
            }
            _feedback[key] = queue;
            await prefs.setString(_feedbackKey(key), jsonEncode(queue));
          }
          notifyListeners();
        });
    _writes[key] = operation;
    await operation;
  }
}
