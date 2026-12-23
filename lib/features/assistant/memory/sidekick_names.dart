/// The names a Sidekick knows, for dictation in its own chat: Whisper then
/// writes "Anneliese" and not "Anna Liese" (docs/agents/TOPIC_MEMORY.md,
/// "Names for dictation").
///
/// The names stay in memory only: never on the disk, never in a log. They
/// belong to the signed-in user and go away with the user.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/features/chat/offline/offline_outbox_cipher.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';

/// Whisper reads a prompt of at most 224 tokens. The rest is a reserve.
const int kDictationPromptTokens = 216;

/// A longer "name" is a sentence that got into the list by mistake.
const int _kLongestName = 60;

final RegExp _pieces = RegExp('([A-Za-z]+)|[^A-Za-z]');
final RegExp _vowels = RegExp('[aeiouyAEIOUY]');
final RegExp _unprintable = RegExp(r'[\s\x00-\x1f\x7f]+');

/// At least as many tokens as Whisper makes of [name], comma included. The
/// app has no tokenizer, so this counts high on purpose: a word is one token
/// per two letters and one more, letters that make no syllable ("GmbH",
/// "DHL") are one each, and everything else is its UTF-8 bytes. Checked
/// against the tokenizer of whisper-large-v3 with 30,000 words: real names
/// need about half of it.
@visibleForTesting
int dictationTokens(String name) {
  int sum = 1;
  for (final Match m in _pieces.allMatches(name)) {
    final String piece = m[0] ?? '';
    if (piece == ' ') continue;
    if (m[1] == null) {
      final int unit = piece.codeUnitAt(0);
      // A half of a surrogate pair counts two bytes, so the pair has four.
      sum += unit < 0x80
          ? 1
          : unit < 0x800 || (unit >= 0xd800 && unit < 0xe000)
          ? 2
          : 3;
      continue;
    }
    final int vowels = _vowels.allMatches(piece).length;
    final bool shout = piece.length > 1 && piece == piece.toUpperCase();
    sum += shout || vowels * 4 < piece.length
        ? piece.length
        : piece.length ~/ 2 + 1;
  }
  return sum;
}

/// The prompt with as many of [names] as fit, whole names only, the first
/// ones first. Null when there is none.
String? dictationPrompt(
  Iterable<String> names, {
  int limit = kDictationPromptTokens,
}) {
  final Set<String> seen = <String>{};
  final List<String> out = <String>[];
  int sum = 0;
  for (final String raw in names) {
    final String name = raw.replaceAll(_unprintable, ' ').trim();
    if (name.isEmpty || name.length > _kLongestName) continue;
    if (!seen.add(name.toLowerCase())) continue;
    final int cost = dictationTokens(name);
    if (sum + cost > limit) break;
    sum += cost;
    out.add(name);
  }
  return out.isEmpty ? null : out.join(', ');
}

/// The Sidekick of a chat and the computer it runs on.
typedef SidekickOwner = ({String agentId, String? hostId});

class _Names {
  String? prompt;
  bool fresh = false;

  /// Goes up with each change of the memory, so that an answer that was
  /// already on its way does not count as new.
  int turn = 0;
  Future<void>? running;
}

class SidekickNames {
  SidekickNames({
    TopicMemoryHost Function(String? hostId)? hostFor,
    AgentsReplyFrames? frames,
    this.timeout = const Duration(seconds: 10),
  }) : _hostFor = hostFor ?? RelayTopicMemoryHost.new,
       _frames = frames ?? AgentsReplyFrames.instance;

  static final SidekickNames instance = SidekickNames();

  final TopicMemoryHost Function(String? hostId) _hostFor;
  final AgentsReplyFrames _frames;
  final Duration timeout;

  /// Which Sidekick owns a chat. The Agents shell sets it. Null, or a chat
  /// that no single Sidekick owns (a group): no names.
  SidekickOwner? Function(String chatId)? ownerOf;

  final Map<String, _Names> _known = <String, _Names>{};
  String? _user;
  StreamSubscription<Map<String, dynamic>>? _changed;

  /// The prompt for a dictation in [chatId], or null for a chat with no
  /// Sidekick, an old host, or a computer that does not answer within [wait].
  /// Never throws: a dictation works without names too.
  Future<String?> promptFor(
    String? chatId, {
    Duration wait = const Duration(milliseconds: 1500),
  }) async {
    if (chatId == null || !ChatOrigin.isAgentsThread(chatId)) return null;
    final SidekickOwner? owner = ownerOf?.call(chatId);
    if (owner == null) return null;
    final String? user = OutboxCipher.currentUserId();
    if (user != _user) {
      _known.clear();
      _user = user;
    }
    _changed ??= _frames.ofType('memory_changed').listen(_memoryChanged);
    final _Names names = _known.putIfAbsent(owner.agentId, _Names.new);
    if (!names.fresh) {
      final Future<void> run = names.running ??= _fetch(
        owner,
        names,
      ).whenComplete(() => names.running = null);
      await run.timeout(wait, onTimeout: () {});
    }
    return names.prompt;
  }

  void _memoryChanged(Map<String, dynamic> frame) {
    final Object? id = frame['agent_id'];
    for (final MapEntry<String, _Names> e in _known.entries) {
      if (id != null && id != e.key) continue;
      e.value
        ..fresh = false
        ..turn += 1;
    }
  }

  Future<void> _fetch(SidekickOwner owner, _Names names) async {
    final int turn = names.turn;
    final TopicMemoryHost host = _hostFor(owner.hostId);
    try {
      await _settled(host.state);
      if (host.state.value != MemoryHostState.ready ||
          !host.capabilities.value.contains(kMemoryNamesCapability)) {
        return;
      }
      final List<String> list = await TopicMemoryService(
        agentId: owner.agentId,
        host: host,
        frames: _frames,
        timeout: timeout,
      ).names();
      names
        ..prompt = dictationPrompt(list)
        ..fresh = turn == names.turn;
    } on TopicMemoryException catch (e) {
      if (kDebugMode) debugPrint('[sidekick-names] no list: ${e.problem.name}');
    } finally {
      host.dispose();
    }
  }

  /// Waits while the computer has not yet said what it can do.
  static Future<void> _settled(ValueListenable<MemoryHostState> state) async {
    if (state.value != MemoryHostState.connecting) return;
    final Completer<void> done = Completer<void>();
    void look() {
      if (state.value != MemoryHostState.connecting && !done.isCompleted) {
        done.complete();
      }
    }

    state.addListener(look);
    // The host gives up by itself when the computer stays silent.
    await done.future;
    state.removeListener(look);
  }

  @visibleForTesting
  Future<void> reset() async {
    _known.clear();
    _user = null;
    ownerOf = null;
    final StreamSubscription<Map<String, dynamic>>? sub = _changed;
    _changed = null;
    await sub?.cancel();
  }
}
