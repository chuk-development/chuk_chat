// lib/features/chat/voice/chat_voice_binding.dart
//
// The glue between one chat screen and the app-wide voice call:
//
//  * starts and ends a call for the chat on screen, with its title, the
//    agent's name and the last messages as context;
//  * hands the call a delegate that sends spoken tasks through the screen's
//    own send path (voice_task_delegates.dart);
//  * when the call ends, leaves ONE call row in the chat, has it summarized
//    and hands the requests left open to the chat model
//    (voice_call_aftercare.dart, docs/VOICE_CALL_LAYER.md). Spoken turns
//    never enter the chat history;
//  * in an Agents thread, puts each file the host sends during the call
//    (a render, a zip) on the call stage at once, and tells the worker
//    which ones a task produced.
//
// A chat screen creates one binding ONLY when [voiceCallUiEnabled] is true.
// With the flag off nothing here is built, listened to or registered.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/voice/voice_call_aftercare.dart';
import 'package:chuk_chat/features/chat/voice/voice_call_context.dart';
import 'package:chuk_chat/features/chat/voice/voice_task_delegates.dart';
import 'package:chuk_chat/features/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/services/title_generation_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/voice/services/voice_call_summary_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/tools/handlers/notes_tools.dart';
import 'package:chuk_chat/features/voice/voice_call_controller.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_call_service.dart';
import 'package:chuk_chat/features/voice/voice_image_cards.dart';

/// Whether this build shows the voice call at all: the build flag and a
/// configured token server. Everything in this folder is behind it.
bool get voiceCallUiEnabled => VoiceCallService.isAvailable;

/// The mode a call for [chatId] runs in.
VoiceCallMode voiceCallModeFor(String chatId) =>
    ChatOrigin.isAgentsThread(chatId)
    ? VoiceCallMode.agents
    : VoiceCallMode.chat;

/// The stored title of [chatId], or null.
String? storedChatTitle(String chatId) {
  final chat = ChatStorageService.getChatById(chatId);
  if (chat == null) return null;
  final String? name = chat.customName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final String? title = chat.title?.trim();
  return (title == null || title.isEmpty) ? null : title;
}

/// The stored messages of [chatId] as chat rows, for a call started from a
/// page that has no chat screen open (the agent profile).
List<Map<String, String>> storedChatRows(String chatId) {
  final chat = ChatStorageService.getChatById(chatId);
  if (chat == null || !chat.isFullyLoaded) return const <Map<String, String>>[];
  return <Map<String, String>>[
    for (final ChatMessage m in chat.messages)
      <String, String>{
        'sender': m.role == 'user' ? 'user' : 'ai',
        'text': m.text,
        if (m.voicePlayback != null) 'voicePlayback': m.voicePlayback!,
      },
  ];
}

class ChatVoiceBinding {
  ChatVoiceBinding({
    required this.currentChatId,
    required this.isAgentsScreen,
    required this.messages,
    required bool Function() isBusy,
    required VoiceTurnSend send,
    required this.onRecordsChanged,
    this.onVoiceCallRow,
    this.agentName,
    this.systemPrompt,
    this.ensureChatId,
    this.discardChat,
    bool Function()? isOffline,
    VoiceCallController? controller,
    Listenable? liveFiles,
    Iterable<SandboxArtifactPayload> Function(String chatId)? liveFilesOf,
    VoiceCallAftercare? aftercare,
  }) : controller = controller ?? VoiceCallController.instance,
       aftercare = aftercare ?? sharedVoiceCallAftercare,
       _liveFiles =
           liveFiles ?? (isAgentsScreen ? AgentsRunLedger.instance : null),
       _liveFilesOf = liveFilesOf ?? (isAgentsScreen ? _ledgerFilesOf : null) {
    _queue = VoiceTurnQueue(
      send: send,
      isBusy: isBusy,
      currentChatId: currentChatId,
      isOffline: isOffline ?? () => !NetworkStatusService.isOnline,
      // A host task can run for a long time; a hosted turn cannot.
      maxWait: Duration(minutes: isAgentsScreen ? 30 : 10),
      turnTimeout: Duration(minutes: isAgentsScreen ? 60 : 15),
    );
    _endedSub = this.controller.onCallEnded.listen(_onCallEnded);
    this.controller.addListener(_onController);
    _liveFiles?.addListener(_onLiveFiles);
    ChatVoiceSessions.instance._add(this);
  }

  final VoiceCallController controller;

  /// Records, summarizes and hands over a call once it ended.
  final VoiceCallAftercare aftercare;

  /// The chat on screen right now; null for a new chat that has no id yet.
  final String? Function() currentChatId;

  /// This screen is the Agents thread view (one per app).
  final bool isAgentsScreen;

  /// The rows of the chat on screen, for the call context.
  final List<Map<String, String>> Function() messages;

  /// Called when the records of the chat on screen changed.
  final VoidCallback onRecordsChanged;

  /// Inserts or replaces (by `messageId`) the call row of [chatId] in the
  /// chat on screen and persists it. Returns false when that chat is not on
  /// screen; the row then goes to the store directly. The screen owns
  /// persistence, so the row shares the encrypted store with typed messages.
  final bool Function(String chatId, Map<String, String> row)? onVoiceCallRow;

  /// The agent this screen talks to, when the screen knows it (the
  /// desktop Agents thread is handed the agent's name). A call started
  /// without a name uses it before it falls back to the thread title.
  final String? Function()? agentName;

  /// The resolved prompt for the current chat, including workspace context.
  final Future<String?> Function()? systemPrompt;

  /// Gives a new chat (no id yet) its id, so a call can start before the
  /// first message. The screen assigns the id to itself, the way its first
  /// send does, and returns it; null when it cannot.
  final Future<String?> Function()? ensureChatId;

  /// Gives back a chat id that [ensureChatId] made for a call, once that
  /// call is over and nothing landed in the chat (no message, no call
  /// record), so no empty chat is left behind.
  final Future<void> Function(String chatId)? discardChat;

  /// Fires when a file may have arrived for a running host task (the Agents
  /// run ledger). Null outside an Agents thread.
  final Listenable? _liveFiles;

  /// The files the running task of a chat has sent so far.
  final Iterable<SandboxArtifactPayload> Function(String chatId)? _liveFilesOf;

  /// Live file cards already on the stage (or there before the call).
  final Set<String> _seenLiveFiles = <String>{};

  /// Live file cards since the last finished task, for its result.
  final List<VoiceCard> _taskFileCards = <VoiceCard>[];

  late final VoiceTurnQueue _queue;
  StreamSubscription<VoiceCallRecord>? _endedSub;
  VoiceTurnDelegate? _delegate;
  String? _delegateChatId;
  bool _starting = false;
  bool _disposed = false;

  /// [ensureChatId] runs: one creation at a time.
  bool _creating = false;

  /// The id [ensureChatId] made for a call, until that call is over.
  String? _onDemandChatId;

  /// The call in [_onDemandChatId] left a record in the chat.
  bool _onDemandRecorded = false;
  bool _onDemandSettling = false;

  /// The chat whose call this binding adopted; its end is handled here even
  /// after the screen moved on.
  String? _transcriptChatId;

  // ── Call state ──────────────────────────────────────────────────────

  /// True while a call for [chatId] holds the room.
  bool isLiveFor(String? chatId) =>
      chatId != null && controller.chatId == chatId && controller.isActive;

  /// Whether the call panel belongs on screen for [chatId]: its call is
  /// running, or it just failed and says why.
  bool showsPanelFor(String? chatId) =>
      chatId != null &&
      controller.chatId == chatId &&
      (controller.isActive || controller.phase == VoiceCallPhase.failed);

  /// Starts a call for the chat on screen, or hangs up the one running there.
  /// A new chat with no id yet gets one first ([ensureChatId]).
  Future<void> toggleCall({String? agentName}) async {
    final String? chatId = currentChatId();
    if (chatId != null && chatId.isNotEmpty && isLiveFor(chatId)) {
      await controller.end();
      return;
    }
    await startCall(agentName: agentName);
  }

  /// Starts a call for the chat on screen.
  ///
  /// [callId], [callReason] and [initiatedByAgent] describe a call the agent
  /// started and the user accepted (spec §6.3, lib/features/voice/incoming/); a call
  /// the user starts leaves them out.
  ///
  /// A new chat with no id yet gets one from [ensureChatId] first. While
  /// that runs, a second start (a double tap) is dropped.
  Future<void> startCall({
    String? agentName,
    String? callId,
    String? callReason,
    bool initiatedByAgent = false,
  }) async {
    if (_disposed || _creating || _starting) return;
    if (isLiveFor(currentChatId())) return;
    final String? onScreen = currentChatId();
    final bool needsChat = onScreen == null || onScreen.isEmpty;
    if (needsChat && ensureChatId == null) return;
    _starting = true;
    try {
      final String? chatId = needsChat ? await _createChat() : onScreen;
      if (_disposed || chatId == null) return;
      final VoiceCallMode mode = voiceCallModeFor(chatId);
      // Hang up first, so the old call's teardown cannot take the new
      // delegate down with it.
      if (controller.isActive) await controller.end();
      _endCallTasks();
      final VoiceTurnDelegate delegate = _adopt(chatId, mode);
      _resetLiveFiles(chatId);
      final String? title = storedChatTitle(chatId);
      final String? name = mode == VoiceCallMode.agents
          ? (_nonEmpty(agentName) ?? _nonEmpty(this.agentName?.call()) ?? title)
          : null;
      debugOnVoiceCallStart?.call((
        chatId: chatId,
        mode: mode,
        agentName: name,
        callId: callId,
        callReason: callReason,
        initiatedByAgent: initiatedByAgent,
        hasDelegate: true,
      ));
      final String voiceInstructions = await _voiceInstructions();
      await controller.start(
        chatId: chatId,
        mode: mode,
        chatTitle: title,
        agentName: name,
        context: buildVoiceCallContext(messages()),
        voiceInstructions: voiceInstructions,
        delegate: delegate,
        callId: callId,
        callReason: callReason,
        initiatedByAgent: initiatedByAgent,
      );
    } finally {
      _starting = false;
      _onController();
    }
  }

  Future<String> _voiceInstructions() async {
    final parts = <String>[];
    try {
      final prompt = await systemPrompt?.call();
      if (prompt != null && prompt.trim().isNotEmpty) {
        parts.add('Chat system instructions:\n${prompt.trim()}');
      }
    } catch (_) {
      // Voice should still start if optional prompt loading is unavailable.
    }
    try {
      if (await isIdentityEnabled()) {
        final soul = await loadSoulText();
        final user = await loadUserInfoText();
        final memory = await loadMemoryText();
        final identity = <String>[];
        if (soul.trim().isNotEmpty) identity.add('SOUL:\n${soul.trim()}');
        if (user.trim().isNotEmpty) identity.add('USER:\n${user.trim()}');
        if (memory.trim().isNotEmpty) identity.add('MEMORY:\n${memory.trim()}');
        if (identity.isNotEmpty) parts.add(identity.join('\n\n'));
      }
      final auth = SupabaseService.isInitialized
          ? SupabaseService.auth.currentUser
          : null;
      if (auth != null) {
        String? name = auth.userMetadata?['display_name'] as String?;
        try {
          final row = await SupabaseService.client
              .from('profiles')
              .select('display_name')
              .eq('id', auth.id)
              .maybeSingle();
          name = row?['display_name'] as String? ?? name;
        } catch (_) {
          // Profile display name can fall back to the auth metadata.
        }
        if (name != null && name.trim().isNotEmpty) {
          parts.add('The user\'s name is ${name.trim()}.');
        }
      }
    } catch (_) {
      // Identity is optional; do not block a voice call on a profile read.
    }
    return parts.join('\n\n');
  }

  /// Runs [ensureChatId] once and remembers the id it made, so the chat can
  /// be given back if the call leaves it empty.
  Future<String?> _createChat() async {
    _creating = true;
    try {
      final String? id = (await ensureChatId!())?.trim();
      if (id == null || id.isEmpty) return null;
      _onDemandChatId = id;
      _onDemandRecorded = false;
      return id;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ChatVoice] chat not created: ${e.runtimeType}');
      }
      return null;
    } finally {
      _creating = false;
    }
  }

  /// The call in the chat [ensureChatId] made is over (its panel is gone):
  /// give the chat back when it is still empty. The ended call's record, if
  /// any, arrives on its stream just after the phase change, so the check
  /// waits one turn of the event loop for it.
  void _settleOnDemandChat() {
    final String? id = _onDemandChatId;
    if (_disposed || id == null || _onDemandSettling || showsPanelFor(id)) {
      return;
    }
    _onDemandSettling = true;
    unawaited(
      Future<void>.delayed(Duration.zero, () {
        _onDemandSettling = false;
        if (_disposed || _onDemandChatId != id || showsPanelFor(id)) return;
        _onDemandChatId = null;
        final bool recorded = _onDemandRecorded;
        _onDemandRecorded = false;
        final Future<void> Function(String chatId)? discard = discardChat;
        if (discard == null || recorded) return;
        if (currentChatId() != id || messages().isNotEmpty) return;
        unawaited(
          discard(id).catchError((Object e) {
            if (kDebugMode) {
              debugPrint(
                '[ChatVoice] empty chat not removed: ${e.runtimeType}',
              );
            }
          }),
        );
      }),
    );
  }

  /// A fresh delegate for a call in [chatId], held as the current one. Each
  /// task carries its call (the delegate) as its tag, so a hang-up cancels
  /// exactly the tasks of that call that have not started.
  VoiceTurnDelegate _adopt(String chatId, VoiceCallMode mode) {
    late final VoiceTurnDelegate delegate;
    aftercare.beginCall(chatId);
    Future<VoiceTurnOutcome> send(String text) {
      final Future<VoiceTurnOutcome> outcome = _queue.enqueue(
        chatId,
        text,
        tag: delegate,
      );
      // The summary after the call says what was handed over and how it
      // ended.
      aftercare.logTask(
        chatId,
        text.startsWith(kVoiceTaskMarker)
            ? text.substring(kVoiceTaskMarker.length)
            : text,
        outcome.then((VoiceTurnOutcome o) => (o.ok, o.text)),
      );
      return outcome;
    }

    delegate = mode == VoiceCallMode.agents
        ? AgentsVoiceDelegate(send)
        : ChatVoiceDelegate(send);
    _delegate = delegate;
    _delegateChatId = chatId;
    _transcriptChatId = chatId;
    return delegate;
  }

  /// Test seam: holds a delegate for the chat on screen as if its call had
  /// started, without a room.
  @visibleForTesting
  VoiceTurnDelegate debugAdoptDelegate() {
    final String chatId = currentChatId()!;
    final VoiceTurnDelegate delegate = _adopt(chatId, voiceCallModeFor(chatId));
    _resetLiveFiles(chatId);
    return delegate;
  }

  static String? _nonEmpty(String? s) {
    final String? t = s?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  void _onController() {
    if (_starting) return;
    _settleOnDemandChat();
    if (_disposed && !controller.isActive) {
      unawaited(Future<void>.delayed(Duration.zero, _stopTranscriptListening));
    }
    if (_delegate == null) return;
    final bool ours =
        controller.chatId == _delegateChatId && controller.isActive;
    if (!ours) _endCallTasks();
  }

  /// The call of [_delegate] is over (hung up, dropped, failed, or replaced
  /// by another call). Its tasks that have not started are cancelled as
  /// failed; tasks already running finish in the chat. The controller has
  /// already let go of the delegate, so it is only closed.
  void _endCallTasks() {
    final VoiceTurnDelegate? old = _delegate;
    _delegate = null;
    _delegateChatId = null;
    if (old == null) return;
    _queue.cancelPending(old, kVoiceTaskCallEnded);
    unawaited(old.close());
  }

  // ── Files the host sends during a call ─────────────────────────────

  static Iterable<SandboxArtifactPayload> _ledgerFilesOf(String chatId) sync* {
    final AgentsRunLedger ledger = AgentsRunLedger.instance;
    for (final String key in <String>[chatId, agentsSideLedgerKey(chatId)]) {
      final List<ContentBlock> blocks =
          ledger.runFor(key)?.blocks ?? const <ContentBlock>[];
      for (final ContentBlock block in blocks) {
        final SandboxArtifactPayload? file = block.sandboxArtifact;
        if (file != null) yield file;
      }
    }
  }

  /// A new call: the files already in the ledger belong to earlier work and
  /// do not jump onto the stage.
  void _resetLiveFiles(String chatId) {
    _seenLiveFiles.clear();
    _taskFileCards.clear();
    final Iterable<SandboxArtifactPayload> Function(String)? of = _liveFilesOf;
    if (of == null) return;
    for (final VoiceCard card in voiceCardsFromArtifacts(of(chatId))) {
      _seenLiveFiles.add(card.id);
    }
  }

  void _onLiveFiles() {
    final Iterable<SandboxArtifactPayload> Function(String)? of = _liveFilesOf;
    final String? chatId = _delegateChatId;
    if (_disposed || of == null || chatId == null || !isLiveFor(chatId)) {
      return;
    }
    for (final VoiceCard card in voiceCardsFromArtifacts(of(chatId))) {
      if (!_seenLiveFiles.add(card.id)) continue;
      _taskFileCards.add(card);
      controller.addCard(card);
    }
  }

  // ── Turn hooks (called by the chat screen) ──────────────────────────

  /// The screen finalized assistant row [index] of [chatId] with [text].
  void completeTurn(String? chatId, int index, String text) {
    if (chatId == null) return;
    final bool ours = chatId == _delegateChatId;
    final List<VoiceCard> cards = <VoiceCard>[
      ..._publishVoiceImages(chatId, index),
      if (ours) ..._taskFileCards,
    ];
    if (ours) {
      _taskFileCards.clear();
      for (final VoiceCard card in cards) {
        _seenLiveFiles.add(card.id);
      }
    }
    _queue.complete(chatId, index, resultWithCards(text, cards));
  }

  /// A streaming turn wrote new [toolCallsJson]. Running `generate_image`
  /// becomes the loading stage; a finished `IMAGE:` becomes the picture.
  void noteTurnTools(String? chatId, String? toolCallsJson) {
    if (chatId == null || !isLiveFor(chatId)) return;
    _addVoiceCards(voiceCardsFromToolCallsJson(toolCallsJson));
  }

  /// Tool images landed on the assistant row. Show them in the call.
  void noteTurnImages(String? chatId, Map<String, String> message) {
    if (chatId == null || !isLiveFor(chatId)) return;
    _addVoiceCards(voiceCardsFromChatMessage(message));
  }

  List<VoiceCard> _publishVoiceImages(String chatId, int index) {
    if (!isLiveFor(chatId)) return const <VoiceCard>[];
    final List<Map<String, String>> rows = messages();
    if (index < 0 || index >= rows.length) return const <VoiceCard>[];
    return _addVoiceCards(voiceCardsFromChatMessage(rows[index]));
  }

  List<VoiceCard> _addVoiceCards(List<VoiceCard> cards) {
    for (final VoiceCard card in cards) {
      controller.addCard(card);
    }
    return cards;
  }

  /// `IMAGE:{…}` / `SHOWN:{…}` lines, then the spoken answer. The worker
  /// draws a URL picture again and learns what is on the screen. The lines
  /// go first: a long answer is cut at its end on the way to the worker.
  @visibleForTesting
  static String resultWithCards(String text, List<VoiceCard> cards) {
    final List<String> lines = voiceShownLines(cards);
    if (lines.isEmpty) return text;
    return '${lines.join('\n')}\n$text';
  }

  /// The turn at row [index] of [chatId] was torn down without an answer.
  void failTurn(String? chatId, int index) {
    if (chatId == null) return;
    _queue.fail(chatId, index, 'The answer was interrupted.');
  }

  // ── The end of a call ───────────────────────────────────────────────

  void _onCallEnded(VoiceCallRecord record) {
    if (record.chatId == _onDemandChatId) _onDemandRecorded = true;
    final bool ours =
        record.chatId == _transcriptChatId ||
        record.chatId == _onDemandChatId ||
        (!_disposed && currentChatId() == record.chatId);
    if (ours) unawaited(aftercare.handle(record));
    if (_disposed) _stopTranscriptListening();
  }

  /// Sends [text] into [chatId] through this screen's send path, after the
  /// turn running there. True when it went out (or waits offline); false
  /// when this screen does not show [chatId] or the send did not start.
  Future<bool> sendIntoChat(String chatId, String text) async {
    if (_disposed || currentChatId() != chatId) return false;
    final VoiceTurnOutcome outcome = await _queue.enqueue(chatId, text);
    return !voiceOutcomeNeverStarted(outcome);
  }

  /// The card's "Hand to chat": sends the open requests of [record] now.
  Future<bool> takeOverCall(VoiceCallRecord record) =>
      aftercare.sendTakeover(record, sender: sendIntoChat);

  void _stopTranscriptListening() {
    _liveFiles?.removeListener(_onLiveFiles);
    controller.removeListener(_onController);
    unawaited(_endedSub?.cancel());
    _endedSub = null;
  }

  /// Writes a call row: into the screen that shows [chatId], else into the
  /// store.
  bool _writeOnScreen(String chatId, Map<String, String> row) {
    if (_disposed || currentChatId() != chatId) return false;
    return onVoiceCallRow?.call(chatId, row) ?? false;
  }

  /// The screen goes away. A call that is still running keeps going, but
  /// without this screen's delegate: every open task is reported failed
  /// while the result stream is still open, the controller lets go of the
  /// delegate (a later task gets an error, not silence), and only then is
  /// the delegate closed.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // Retain only transcript persistence until the active call ends. The
    // disposed screen is never called, and task delegates are detached now.
    if (!controller.isActive || controller.chatId != _transcriptChatId) {
      _stopTranscriptListening();
    }
    final VoiceTurnDelegate? delegate = _delegate;
    _delegate = null;
    _delegateChatId = null;
    if (delegate != null) {
      delegate.failOpenTasks(kVoiceTaskChatClosed);
      controller.detachDelegate(delegate);
    }
    _queue.dispose();
    if (delegate != null) unawaited(delegate.close());
    ChatVoiceSessions.instance._remove(this);
  }
}

/// The chat screens that can hold a call, so a header drawn outside a
/// screen (the Agents thread header, the phone chat chrome, the agent
/// profile) can reach the screen that owns the chat.
class ChatVoiceSessions extends ChangeNotifier {
  ChatVoiceSessions._();

  static final ChatVoiceSessions instance = ChatVoiceSessions._();

  final List<ChatVoiceBinding> _bindings = <ChatVoiceBinding>[];

  void _add(ChatVoiceBinding binding) {
    _bindings.add(binding);
    notifyListeners();
  }

  void _remove(ChatVoiceBinding binding) {
    if (_bindings.remove(binding)) notifyListeners();
  }

  /// The Agents thread screen, or the normal chat screen. The newest one
  /// when a relayout briefly mounts two.
  ChatVoiceBinding? forRole({required bool agents}) {
    for (int i = _bindings.length - 1; i >= 0; i--) {
      if (_bindings[i].isAgentsScreen == agents) return _bindings[i];
    }
    return null;
  }

  /// The screen that has [chatId] open, if any.
  ChatVoiceBinding? forChat(String chatId) {
    for (int i = _bindings.length - 1; i >= 0; i--) {
      if (_bindings[i].currentChatId() == chatId) return _bindings[i];
    }
    return null;
  }
}

/// The thread a call with [agent] runs in: the one open on the Agents
/// screen when it is one of the agent's, else its first (the permanent
/// session). Null when it has none.
String? voiceThreadKeyFor(AgentsAgent agent) {
  if (agent.threads.isEmpty) return null;
  final String? open = ChatVoiceSessions.instance
      .forRole(agents: true)
      ?.currentChatId();
  for (final AgentsThreadInfo t in agent.threads) {
    if (t.key == open) return t.key;
  }
  return agent.threads.first.key;
}

/// Starts a call with [agent] from a page that is not its thread (the
/// agent profile, the phone "more" sheet). See
/// [startAgentsThreadVoiceCall].
Future<void> startAgentVoiceCall(
  AgentsAgent agent, {
  Duration waitForThread = Duration.zero,
}) async {
  final String? key = voiceThreadKeyFor(agent);
  if (key == null) return;
  await startAgentsThreadVoiceCall(
    threadKey: key,
    agentName: agent.name,
    waitForThread: waitForThread,
  );
}

/// Starts a call for an Agents thread from a page that is not the thread.
/// When the thread is open on its screen (or opens within [waitForThread],
/// for a caller that has just navigated to it) the call gets the full task
/// delegate; otherwise it is a voice call with the stored context and no
/// delegate.
///
/// [callId], [callReason] and [initiatedByAgent] go through to
/// [ChatVoiceBinding.startCall] (or the plain start) for a call the agent
/// started (lib/features/voice/incoming/). [enabled] is a test seam and defaults to
/// [voiceCallUiEnabled].
Future<void> startAgentsThreadVoiceCall({
  required String threadKey,
  String? agentName,
  Duration waitForThread = Duration.zero,
  VoiceCallController? controller,
  String? callId,
  String? callReason,
  bool initiatedByAgent = false,
  bool? enabled,
}) async {
  if (!(enabled ?? voiceCallUiEnabled) || threadKey.isEmpty) return;
  ChatVoiceBinding? binding = ChatVoiceSessions.instance.forChat(threadKey);
  final DateTime until = DateTime.now().add(waitForThread);
  while (binding == null && DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    binding = ChatVoiceSessions.instance.forChat(threadKey);
  }
  if (binding != null) {
    await binding.startCall(
      agentName: agentName,
      callId: callId,
      callReason: callReason,
      initiatedByAgent: initiatedByAgent,
    );
    return;
  }
  final VoiceCallController c = controller ?? VoiceCallController.instance;
  final String? title = storedChatTitle(threadKey);
  debugOnVoiceCallStart?.call((
    chatId: threadKey,
    mode: VoiceCallMode.agents,
    agentName: agentName ?? title,
    callId: callId,
    callReason: callReason,
    initiatedByAgent: initiatedByAgent,
    hasDelegate: false,
  ));
  await c.start(
    chatId: threadKey,
    mode: VoiceCallMode.agents,
    chatTitle: title,
    agentName: agentName ?? title,
    context: buildVoiceCallContext(storedChatRows(threadKey)),
    callId: callId,
    callReason: callReason,
    initiatedByAgent: initiatedByAgent,
  );
}

/// What a start from this file hands to `VoiceCallController.start`, for a
/// test to read: the agent-call fields, and whether the chat screen's task
/// delegate rides along.
typedef VoiceCallStartProbe = ({
  String chatId,
  VoiceCallMode mode,
  String? agentName,
  String? callId,
  String? callReason,
  bool initiatedByAgent,
  bool hasDelegate,
});

/// Test seam: sees every [VoiceCallStartProbe] just before the start.
@visibleForTesting
void Function(VoiceCallStartProbe probe)? debugOnVoiceCallStart;

/// Stable identity also preserved by the ordinary encrypted message model.
String voiceTurnMessageId(VoiceTurn turn) =>
    'voice:${turn.role}:${turn.segmentId ?? turn.at.microsecondsSinceEpoch}';

/// The app's one [VoiceCallAftercare]: writes into the screen that shows the
/// chat, else into the encrypted store; summarizes with DeepSeek;
/// hands over through the screen that shows the chat.
final VoiceCallAftercare sharedVoiceCallAftercare = VoiceCallAftercare(
  writeRow: _writeVoiceCallRow,
  summarize: VoiceCallSummaryService.summarize,
  onSummary: (record) {
    final screen = ChatVoiceSessions.instance.forChat(record.chatId);
    final firstId = screen != null
        ? (screen.messages().firstOrNull?['messageId'])
        : ChatStorageService.getChatById(record.chatId)
              ?.messagesOrNull
              ?.firstOrNull
              ?.messageId;
    if (firstId != voiceCallMessageId(record)) return;
    unawaited(
      TitleGenerationService.generateAndApplyTitle(
        record.chatId,
        record.summary ?? '',
      ),
    );
  },
  takeOver: (String chatId, String text) async {
    final ChatVoiceBinding? screen = ChatVoiceSessions.instance.forChat(chatId);
    return screen == null ? false : screen.sendIntoChat(chatId, text);
  },
);

Future<void> _storeWrites = Future<void>.value();

Future<void> _writeVoiceCallRow(String chatId, Map<String, String> row) {
  final ChatVoiceBinding? screen = ChatVoiceSessions.instance.forChat(chatId);
  if (screen != null && screen._writeOnScreen(chatId, row)) {
    return Future<void>.value();
  }
  // No screen shows the chat: write through the same encrypted store as an
  // ordinary save, one write at a time.
  final Future<void> write = _storeWrites.then((_) async {
    final StoredChat? chat = await ChatStorageService.loadFullChat(chatId);
    if (chat == null) return;
    final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[
      for (final ChatMessage message in chat.messages) message.toJson(),
    ];
    final Map<String, dynamic> stored = <String, dynamic>{
      'role': 'user',
      'text': row['text'] ?? '',
      'voiceCall': row['voiceCall'],
      'messageId': row['messageId'],
      'sentAt': row['sentAt'],
    };
    final int index = rows.indexWhere(
      (Map<String, dynamic> r) => r['messageId'] == row['messageId'],
    );
    if (index < 0) {
      rows.add(stored);
    } else {
      rows[index] = <String, dynamic>{...rows[index], ...stored};
    }
    await ChatStorageService.updateChat(chatId, rows);
  });
  _storeWrites = write.catchError((Object error) {
    if (kDebugMode) {
      debugPrint('[ChatVoice] call record save: ${error.runtimeType}');
    }
  });
  return _storeWrites;
}
