import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/office/chat/office_chat_panel.dart';
import 'package:chuk_chat/app/bootstrap/app_lifecycle_service.dart';
import 'package:chuk_chat/app/bootstrap/tour_key_registry.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/core/share/share_intent_service.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_composer.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/chat/composer/attachment_preview_bar.dart';
import 'package:chuk_chat/features/chat/composer/audio_recording_handler.dart';
import 'package:chuk_chat/features/chat/composer/chat_composer_box.dart';
import 'package:chuk_chat/features/chat/composer/chat_reference_picker.dart';
import 'package:chuk_chat/features/chat/composer/composer_bottom_band.dart';
import 'package:chuk_chat/features/chat/composer/composer_focus_policy.dart';
import 'package:chuk_chat/features/chat/composer/composer_menu.dart';
import 'package:chuk_chat/features/chat/composer/composer_metrics.dart';
import 'package:chuk_chat/features/chat/composer/composer_notice.dart';
import 'package:chuk_chat/features/chat/composer/composer_recording.dart';
import 'package:chuk_chat/features/chat/composer/composer_send_button.dart';
import 'package:chuk_chat/features/chat/composer/composer_trigger_menu.dart';
import 'package:chuk_chat/features/chat/composer/dictation_tracker.dart';
import 'package:chuk_chat/features/chat/composer/file_attachment_handler.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_dispatcher.dart';
import 'package:chuk_chat/features/chat/composer/fullscreen_text_editor.dart';
import 'package:chuk_chat/features/chat/composer/message_composition_service.dart';
import 'package:chuk_chat/features/chat/controllers/chat_message_edit_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_model_selection_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_persistence_handler.dart';
import 'package:chuk_chat/features/chat/controllers/chat_scroll_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_turn_rows.dart';
import 'package:chuk_chat/features/chat/controllers/mobile_workspace_handler.dart';
import 'package:chuk_chat/features/chat/controllers/model_provider_resolution_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/regen_variant_seed.dart';
import 'package:chuk_chat/features/chat/controllers/restore_transcript.dart';
import 'package:chuk_chat/features/chat/models/chat_reply.dart';
import 'package:chuk_chat/features/chat/offline/chat_outbox_mixin.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_bridge.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_coordinator.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_executor.dart';
import 'package:chuk_chat/features/chat/offline/outbox_screen_turn.dart';
import 'package:chuk_chat/features/chat/screens/chat_metrics_observer.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen_common_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen_overlays.dart';
import 'package:chuk_chat/features/chat/screens/chat_session_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_transcript_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/screens/mobile_chat_widgets.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction_runner.dart';
import 'package:chuk_chat/features/chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/features/chat/services/chat_reaction_service.dart';
import 'package:chuk_chat/features/chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/features/chat/services/chat_turn_stats.dart';
import 'package:chuk_chat/features/chat/services/title_generation_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/streaming/stream_window_guard.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_message_handler.dart';
import 'package:chuk_chat/features/chat/streaming/turn_continuation.dart';
import 'package:chuk_chat/features/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/model_selection/services/model_capabilities_service.dart';
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/parsing/tool_history_formatter.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_dock.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/layout/measure_size.dart';
import 'package:chuk_chat/shared/text/selection_copy_area.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// What the plus menu can start.
enum _AttachChoice { camera, photos, files, chatReference, workspace }

/// A row in the workspace menu: a workspace to switch to (null clears it),
/// or the way to make a new one.
class _WorkspaceChoice {
  const _WorkspaceChoice.pick(this.workspaceId) : create = false;
  const _WorkspaceChoice.create() : workspaceId = null, create = true;

  final String? workspaceId;
  final bool create;
}

/// The text a cancelled queue puts back into the composer: the pending
/// message first, then every queued follow-up in the order it was typed,
/// separated by a blank line. With no follow-ups it is [pending] unchanged.
@visibleForTesting
String queuedMessagesForComposer(String pending, List<String> followUps) =>
    followUps.isEmpty ? pending : <String>[pending, ...followUps].join('\n\n');

class ChukChatUIMobile extends ChatScreen {
  final bool messengerMode;

  @override
  bool get isAgentsChat => messengerMode;

  const ChukChatUIMobile({
    super.key,
    required super.onToggleSidebar,
    required super.selectedChatId,
    required super.onChatIdChanged,
    required super.isSidebarExpanded,
    required super.showReasoningTokens,
    required super.showModelInfo,
    required super.showTps,
    required super.autoSendVoiceTranscription,
    super.topInset,
    super.imageGenEnabled,
    super.imageGenDefaultSize,
    super.imageGenCustomWidth,
    super.imageGenCustomHeight,
    super.imageGenUseCustomSize,
    super.includeRecentImagesInHistory,
    super.includeAllImagesInHistory,
    super.includeReasoningInHistory,
    super.includeToolResultsInHistory,
    super.toolCallingEnabled,
    super.toolDiscoveryMode,
    super.showToolCalls,
    this.messengerMode = false,
    super.hostRunActive,
    super.transcriptFooter,
    super.composerAbove,
    super.composerSeat,
    super.agentsTitle,
    super.unreadSince,
    super.onUnreadSeen,
  });

  @override
  State<ChukChatUIMobile> createState() => ChukChatUIMobileState();
}

class ChukChatUIMobileState extends State<ChukChatUIMobile>
    with
        ChatScrollMixin,
        ModelProviderResolutionMixin,
        ChatModelSelectionMixin,
        ChatMessageEditMixin,
        OutboxScreenTurnMixin,
        RegenVariantSeedMixin<ChukChatUIMobile>,
        ChatScreenCommonMixin<ChukChatUIMobile>,
        ChatTranscriptMixin<ChukChatUIMobile>,
        ChatOutboxMixin<ChukChatUIMobile>,
        ChatSessionMixin<ChukChatUIMobile> {
  /// The composer box. The model menu opens above all of it, so it never
  /// covers the text being typed (CHAT-360).
  final GlobalKey _composerFrameKey = GlobalKey(debugLabel: 'composerFrame');

  @override
  FileAttachmentHandler get fileHandler => _fileHandler;
  @override
  AudioRecordingHandler get audioHandler => _audioHandler;
  @override
  ChatApiService get chatApiService => _chatApiService;
  @override
  bool get commonIsStreaming => _isCurrentChatStreaming;
  @override
  Future<String?> commonResolveSystemPrompt() => _resolveSystemPromptForSend();
  @override
  Workspace? commonResolveWorkspace(String chatId) =>
      WorkspaceStorageService.getWorkspaceForChat(chatId);
  @override
  void commonStoreCompaction(String chatId, CompactionOutcome outcome) {
    if (activeChatId == chatId && outcome.writeInto(messages)) {
      setState(() {});
      unawaited(persistChat());
    } else {
      final rows = ChatCompactionRunner.applyToStored(chatId, outcome);
      if (rows != null) {
        unawaited(
          persistenceHandler.persistChat(
            messages: rows,
            chatId: chatId,
            silent: true,
          ),
        );
      }
    }
  }

  @override
  Future<void> commonSendVoiceOrSynthetic(String text) =>
      _sendComposerOrVoice(voiceText: text);
  @override
  Future<void> commonContinueGenerationAt(
    int aiIndex, {
    bool automatic = false,
  }) => _continueGenerationAt(aiIndex, automatic: automatic);
  @override
  void commonOnQuestionSkipped() {}
  // --- Outbox on screen (docs/OFFLINE_SEND.md) ---

  @override
  bool outboxTurnRunningFor(String chatId) =>
      _streamingHandler.isSending ||
      _streamingHandler.isStreaming ||
      commonIsSending ||
      OfflineSendExecutor.isTurnRunning(chatId);

  @override
  final FocusNode composerFocusNode = FocusNode();

  final FocusNode _rawKeyboardListenerFocusNode = FocusNode();
  final Uuid _uuid = const Uuid();
  bool _lastTextWasEmpty = true;
  bool _showFullscreenButton = false;

  // Services and handlers
  late ChatApiService _chatApiService;
  late final AudioRecordingHandler _audioHandler;

  /// Test hook: the recorder, so a benchmark can feed it levels
  /// (`test/bench/mic_level_rebuild_bench.dart`).
  @visibleForTesting
  AudioRecordingHandler get debugAudioHandler => _audioHandler;
  late final FileAttachmentHandler _fileHandler;

  /// Mobile focuses the composer as soon as an edit loads into it.
  @override
  void onEditStarted() => composerFocusNode.requestFocus();

  @override
  String get nothingToResendMessage =>
      AppLocalizations.of(context)!.nothingToResend;
  late final StreamingMessageHandler _streamingHandler;

  /// UI key of the message that was just sent, so its list item plays the
  /// fly-up entrance once. Transient, never persisted.
  String? _flyInKey;

  /// The stable ui key of the message pinned to the top of the viewport.
  /// Null when nothing is pinned. See [ChatScrollMixin.pinMessageToTop].
  String? _pinnedUiKey;

  /// Agents's, kept: keeps the newest message above the composer when the
  /// soft keyboard resizes the chat.
  ///
  /// The keyboard does not pad this subtree, it SHRINKS it (the hosting
  /// Scaffold runs `resizeToAvoidBottomInset: false`). A top-anchored list
  /// keeps its offset when its viewport shrinks, so without this the newest
  /// message walks down behind the composer the moment the keyboard opens.
  /// The pin bails out by itself when the reader has scrolled up into the
  /// history.
  late final ChatMetricsObserver _viewInsetRepin = ChatMetricsObserver(
    pinToBottomDuringStream,
  );

  /// Agents's, kept: may this screen take the composer's focus itself when it
  /// loads a chat?
  ///
  /// Not on a phone. The Agents shell keeps this screen mounted BEHIND the
  /// agent list, because it owns the relay socket
  /// (`messenger_shell.dart`), so a focus grab on mount opens the soft
  /// keyboard while the list is what the reader is looking at. And a
  /// messenger does not open the keyboard just because a thread was opened
  /// either: the keyboard belongs to the tap on the composer. With a hardware
  /// keyboard (a desktop window narrow enough for this layout) the focus
  /// costs nothing and stays.
  bool get _mayAutoFocusComposer => mayAutoFocusComposer();

  /// The same rule for every chat, the plain one included: no phone chat
  /// opens the keyboard by itself (`composer_focus_policy.dart`).
  bool get _mayFocusOnLoad => _mayAutoFocusComposer;

  /// Workspaces are hidden in upstream's chat (Workspaces are off in Settings)
  /// but the Agents composer offers them, as the original app did.
  bool get _workspacesEnabled => workspacesEnabled || widget.messengerMode;

  // Stream subscriptions

  // Network and UI state
  bool _isOffline = false;

  @override
  bool get composerBusy => _isCurrentChatStreaming || commonIsSending;

  /// Lets go of the running work's stream without stopping it, so the new
  /// message can stream its own reply (CHAT-80). The work goes on on the
  /// host and shows in the line at the bottom of the thread; its answer comes
  /// with the replay when it ends. An empty bubble of it is dropped.
  Future<void> _detachForSideSend() async {
    final String? id = activeChatId;
    if (id == null) return;
    await _streamingHandler.detachStream(id);
    commonIsSending = false;
    AgentsChatTransport.markSideSend(id);
    if (messages.isNotEmpty) {
      final Map<String, String> last = messages.last;
      if ((last['sender'] ?? 'ai') != 'user' &&
          (last['text'] ?? '').trim().isEmpty) {
        messages.removeLast();
      }
    }
    if (mounted) setState(() {});
  }

  /// The payload of the send now streaming, per chat. A send that never
  /// reaches the server goes into the offline outbox with it.
  final Map<String, OfflineSendPayload> _sendsInFlight =
      <String, OfflineSendPayload>{};

  /// Messenger mode only: the message the next send quotes, per chat.
  final Map<String, ChatReply> _replyDrafts = <String, ChatReply>{};

  /// Whether the messenger listeners were attached in [initState].
  bool _messengerListening = false;
  bool _isLoadingChat = false; // Loading indicator for chat switching
  bool _isAppInBackground = false;
  late final VoidCallback _networkStatusListener;

  // Workspace state

  // Computed property - checks if CURRENT chat is streaming
  bool get _isCurrentChatStreaming =>
      activeChatId != null && _streamingHandler.isChatStreaming(activeChatId!);

  @override
  double get transcriptPxPerChar => 0.6;

  static const double _kMaxChatContentWidth = 760.0;
  static const double _kHorizontalPaddingSmall = 8.0;

  /// The gap between the composer and the call pill above it (CHAT-299).
  static const double _kVoiceDockGap = 12.0;

  @override
  void initState() {
    super.initState();
    _initializeHandlers();
    _initializeListeners();
    bindChatSession(
      (text, onStarted) =>
          _sendComposerOrVoice(voiceText: text, onVoiceTurnStarted: onStarted),
    );
    AppLifecycleService.instance.addOnResumeCallback(_handleAppResumed);
    AppLifecycleService.instance.addOnPauseCallback(_handleAppPaused);
    // The disclaimer under the composer steps aside while the field has the
    // caret, so the focus change has to repaint it.
    // Composer focus only toggles the disclaimer/stats footer, which listens
    // to composerFocusNode directly via ListenableBuilder.
    WidgetsBinding.instance.addObserver(_metricsObserver);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _onWindowMetricsChanged(),
    );
    if (widget.messengerMode) {
      _messengerListening = true;
      ChatReactionService.instance.addListener(_onMessengerStoreChanged);
      ChatModelSelectionService.instance.addListener(_onChatModelChanged);
      _loadReactions();
    }
    // Mode + its config (model, provider, reasoning) restore once, via
    // loadSavedModelPreference in _loadInitialData's post-frame pass — the
    // single entry point, so startup writes and picked-model refreshes run
    // only once.
    _loadInitialData();
    takeCarriedDraft();
  }

  /// The soft keyboard is on screen. Read from the view, because a parent
  /// already takes the keyboard out of this subtree's MediaQuery insets.
  /// Rebuilds only when it flips, not on every frame of the slide.
  bool _keyboardOpen = false;
  late final _MetricsObserver _metricsObserver = _MetricsObserver(
    _onWindowMetricsChanged,
  );

  void _onWindowMetricsChanged() {
    if (!mounted) return;
    final bool open = View.of(context).viewInsets.bottom > 0;
    if (open != _keyboardOpen) setState(() => _keyboardOpen = open);
  }

  // --- Messenger mode (Agents) ---------------------------------------------
  //
  // Everything below runs only with [ChukChatUIMobile.messengerMode] on.

  /// The chat the reply drafts and reactions are stored under.
  String get _messengerChatKey =>
      widget.selectedChatId ?? activeChatId ?? 'default';

  void _onMessengerStoreChanged() {
    if (mounted) setState(() {});
  }

  void _loadReactions() {
    unawaited(
      ChatReactionService.instance
          .load(_messengerChatKey)
          .catchError((Object _) {}),
    );
  }

  /// The reaction key of message [index]. Undated legacy messages with the
  /// same content count their occurrence, so each keeps its own reaction
  /// without depending on absolute list positions.
  String _reactionKeyAt(int index) {
    final key = ChatReactionService.messageKey(messages[index]);
    if (!key.startsWith('legacy:') ||
        (messages[index]['sentAt']?.isNotEmpty ?? false) ||
        (messages[index]['startedAt']?.isNotEmpty ?? false)) {
      return key;
    }
    var occurrence = 0;
    for (var i = 0; i < index; i++) {
      if (ChatReactionService.messageKey(messages[i]) == key) occurrence++;
    }
    return '$key:$occurrence';
  }

  /// The agent's emoji on message [index] (docs/REACTIONS.md, CHAT-288).
  /// Only the user's messages get one. The newest one shows 👀 while its
  /// answer runs, or the live `react` of that run; older ones keep what the
  /// replay stored on the row.
  String? _agentReactionAt(int index) {
    final Map<String, String> row = messages[index];
    if ((row['sender'] ?? row['role']) != 'user') return null;
    bool newest = true;
    for (int i = index + 1; i < messages.length; i++) {
      if ((messages[i]['sender'] ?? messages[i]['role']) == 'user') {
        newest = false;
        break;
      }
    }
    if (newest) {
      final String? live = ChatReactionService.instance.liveAgentReaction(
        _messengerChatKey,
      );
      if (live != null) return live;
      if (_isCurrentChatStreaming) return ChatReactionService.kWorkingReaction;
    }
    final String? stored = row[ChatReactionService.kAgentReactionKey];
    return (stored == null || stored.isEmpty) ? null : stored;
  }

  /// [feedbackText]: the text of an agent message. A reaction on it is
  /// queued for the agent's next turn (docs/REACTIONS.md).
  Future<void> _toggleReaction(
    String messageId,
    String emoji, {
    String? feedbackText,
  }) async {
    try {
      await ChatReactionService.instance.toggle(
        _messengerChatKey,
        messageId,
        emoji,
        feedbackText: feedbackText,
      );
    } catch (_) {
      if (mounted) showSnackBar('Could not save reaction. Please try again.');
    }
  }

  /// Quote message [index] in the composer. The quote travels as ordinary
  /// text ([ChatReply.compose]), so the host and replay keep it.
  void _replyToMessage(int index) {
    if (index < 0 || index >= messages.length) return;
    final message = messages[index];
    final text = (message['text'] ?? '').trim();
    if (text.isEmpty) return;
    setState(() {
      messageActionsHandler.cancelEdit();
      _replyDrafts[_messengerChatKey] = ChatReply(
        author: message['sender'] == 'user' ? 'You' : 'AI',
        text: text,
      );
    });
    composerFocusNode.requestFocus();
  }

  /// Agents keeps one model per chat. Upstream's composer keeps one per
  /// mode, account-wide; with messenger mode off this returns null and the
  /// resolution mixin keeps that behaviour.
  @override
  String? get modelSelectionChatId =>
      widget.messengerMode ? (widget.selectedChatId ?? activeChatId) : null;

  void _onChatModelChanged() {
    if (mounted) unawaited(_hydrateChatModel().catchError((Object _) {}));
  }

  /// Put this chat's own model and provider into the composer, if it has one.
  Future<void> _hydrateChatModel() async {
    final chatId = modelSelectionChatId;
    if (chatId == null) return;
    final choice = await ChatModelSelectionService.instance.load(chatId);
    if (!mounted || modelSelectionChatId != chatId || choice == null) return;
    if (selectedModelId == choice.modelId &&
        selectedProviderSlug == choice.providerSlug) {
      return;
    }
    setState(() {
      selectedModelId = choice.modelId;
      selectedProviderSlug = choice.providerSlug;
    });
    unawaited(refreshSelectedModelName(choice.modelId));
  }

  /// The chat's own pair goes in first, so it never waits behind the mode
  /// restore's catalogue work, and again after it, because that restore
  /// writes the mode's account-wide model into the same fields.
  @override
  Future<void> restoreChatMode() async {
    if (widget.messengerMode) await _hydrateChatModel();
    await super.restoreChatMode();
    if (widget.messengerMode) await _hydrateChatModel();
  }

  void _initializeHandlers() {
    _chatApiService = ChatApiService(
      onUploadStatusUpdate: _handleFileUploadUpdate,
    );

    _audioHandler = AudioRecordingHandler();

    _fileHandler = FileAttachmentHandler()
      ..isAgentsThread = (() =>
          ChatOrigin.isAgentsThread(activeChatId ?? widget.selectedChatId))
      ..initialize(_chatApiService)
      ..onError = showSnackBar
      // Also while the microphone is open: the screen used to rebuild on
      // every level then and picked the change up that way (CHAT-246).
      ..onUpdate = () {
        if (mounted) setState(() {});
      };

    _streamingHandler = StreamingMessageHandler()
      ..onShowSnackBar = showSnackBar
      ..onUpdateUI = () {
        if (mounted) setState(() {});
      }
      ..onMessageUpdate = updateAiMessage
      ..onMessageFinalize = _finalizeAiMessage
      // The turn ended on an error after its retries: only this answer
      // offers Retry (MessageActionsHandler.buildActionsForMessage).
      ..onTurnError = (String chatId, int index, String _, String? code) {
        if (!mounted || activeChatId != chatId) return;
        if (index < 0 || index >= messages.length) return;
        // A new map, so the row memo sees a changed row. The code decides
        // whether the composer offers Continue (turn_continuation.dart).
        setState(() {
          messages[index] = TurnContinuation.withFailureCode(
            messages[index],
            code,
          )..[kTurnErrorKey] = '1';
        });
      }
      ..onToolCallsUpdate = _updateToolCallsForMessage
      ..onToolImagesProcessed = _handleToolImagesProcessed
      ..onContentBlocksUpdate = _updateContentBlocksForMessage
      ..onRequestPayloadUpdate = _updateRequestPayloadForMessage
      ..onBackgroundUpdate = (chatId, index, content, reasoning) {
        if (activeChatId != chatId || _isAppInBackground) {
          unawaited(
            persistenceHandler
                .updateBackgroundChatMessage(
                  chatId: chatId,
                  messageIndex: index,
                  content: content,
                  reasoning: reasoning,
                  immediate: _isAppInBackground,
                )
                .catchError((error) {
                  if (kDebugMode) {
                    debugPrint(
                      'updateBackgroundChatMessage (onBackgroundUpdate) failed: ${error.runtimeType}',
                    );
                  }
                }),
          );
        }
      }
      ..onStreamInterrupted = _markAssistantMessageInterrupted
      ..onStreamTick = _persistStreamTick
      ..onPaymentRequired = _showPaymentRequiredDialog
      ..onSendNotAccepted = _onSendNotAccepted
      ..onCompactionStored = _storeCompactionSummary;
  }

  /// A turn compacted a copy of the chat's rows: put the summary on this
  /// screen's row too, so the turn's save keeps it. Only when the screen
  /// still shows [chatId] and the row at [index] is the summarized message
  /// ([row]); otherwise the turn's own snapshot carries it to storage.
  void _storeCompactionSummary(
    String chatId,
    int index,
    Map<String, String> row,
  ) {
    if (!mounted || activeChatId != chatId) return;
    final String? record = row[ChatCompaction.fieldKey];
    if (record == null || index < 0 || index >= messages.length) return;
    if (!ChatCompaction.sameMessage(messages[index], row)) return;
    setState(() {
      messages[index] = Map<String, String>.from(messages[index])
        ..[ChatCompaction.fieldKey] = record;
    });
  }

  /// Periodic snapshot persistence — writes the current streamed body of
  /// the assistant message directly to storage every ~500ms (and on
  /// lifecycle pause). Used to defend against the OS suspending the app
  /// mid-stream and losing the tail of a response.
  ///
  /// We pipe through [persistenceHandler.updateBackgroundChatMessage]
  /// regardless of whether the chat is foregrounded — the handler
  /// debounces writes per (chatId, messageIndex) so per-tick overhead
  /// stays low.
  void _persistStreamTick(
    String chatId,
    int index,
    String content,
    String reasoning,
    String? contentBlocksJson,
    bool forceImmediate,
  ) {
    if (index < 0) return;
    unawaited(
      persistenceHandler
          .updateBackgroundChatMessage(
            chatId: chatId,
            messageIndex: index,
            content: content,
            reasoning: reasoning,
            contentBlocksJson: contentBlocksJson,
            // Force-write on app-background OR when the handler explicitly
            // asked for an immediate flush (lifecycle pause / dispose /
            // cancel). Otherwise let the debounce coalesce per-token churn.
            immediate: forceImmediate || _isAppInBackground,
          )
          .catchError((error) {
            if (kDebugMode) {
              debugPrint('persistStreamTick failed: ${error.runtimeType}');
            }
          }),
    );
  }

  /// Tag an assistant message with `interrupted` status when its stream was
  /// torn down before the final-answer event ran (app suspended, widget
  /// disposed mid-stream, user-cancel, etc). The UI uses this flag to show
  /// the "Continue generation" button.
  void _markAssistantMessageInterrupted(String chatId, int index) {
    voiceBinding?.failTurn(chatId, index);
    if (index < 0) return;
    if (activeChatId == chatId && mounted && index < messages.length) {
      setState(() {
        final message = Map<String, String>.from(messages[index]);
        message['status'] = 'interrupted';
        messages[index] = message;
      });
    }
    // Always pipe through the debounced background persistence path so the
    // status hits storage even during widget dispose (where setState +
    // persistChat may race the tear-down). The persistence handler also
    // coalesces with any concurrent snapshot tick into a single write.
    unawaited(
      persistenceHandler
          .updateBackgroundChatMessage(
            chatId: chatId,
            messageIndex: index,
            status: 'interrupted',
            immediate: true,
          )
          .catchError((error) {
            if (kDebugMode) {
              debugPrint(
                'updateBackgroundChatMessage (markInterrupted) failed: ${error.runtimeType}',
              );
            }
          }),
    );
  }

  void _handleAppResumed() {
    _isAppInBackground = false;
  }

  void _handleAppPaused() {
    _isAppInBackground = true;
    // The app may be killed in the background: the draft goes to disk now.
    if (draftsOn) unawaited(draftAutosave.flush());

    // Snapshot active chat state so streaming/tool loops can persist updates
    // while the app is backgrounded or the device is locked.
    if (activeChatId != null &&
        _streamingHandler.isChatStreaming(activeChatId!)) {
      final messagesCopy = messages
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      _streamingHandler.setBackgroundMessages(activeChatId!, messagesCopy);
    }
  }

  void _showPaymentRequiredDialog() {
    if (!mounted) return;
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            AppIcon(
              Icons.chat_bubble_outline,
              color: theme.colorScheme.primary,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(l.freeMessagesUsed)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You\'ve used all your free messages.',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  AppIcon(
                    Icons.computer,
                    color: theme.colorScheme.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Visit Chuk Chat on desktop to subscribe and get €16 in monthly AI credits.',
                      style: TextStyle(
                        fontSize: 14,
                        color: theme.textTheme.bodyMedium?.color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l.ok),
          ),
        ],
      ),
    );
  }

  void _initializeListeners() {
    // Agents's, kept: re-pin the newest message when the keyboard resizes the
    // chat. See [_viewInsetRepin].
    WidgetsBinding.instance.addObserver(_viewInsetRepin);

    composerController.addListener(_onControllerChanged);

    // Request focus if sidebar closed — never on a phone, see
    // [_mayAutoFocusComposer] in the Agents thread. Agents's rule, kept.
    if (_mayFocusOnLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!widget.isSidebarExpanded) {
          composerFocusNode.requestFocus();
        }
      });
    }

    // Model selection listener
    listenForModelSelection();
    // Provider changes from the model screen: ChatModelSelectionMixin.

    // Network status listener
    _networkStatusListener = () {
      final bool isOnline = NetworkStatusService.isOnline;
      if (_isOffline != !isOnline) {
        setState(() {
          _isOffline = !isOnline;
        });
        showSnackBar(isOnline ? 'Back online' : 'You are offline');
      }
    };
    NetworkStatusService.isOnlineListenable.addListener(_networkStatusListener);
  }

  void _onControllerChanged() {
    final bool currentTextIsEmpty = composerController.text.trim().isEmpty;
    final String text = composerController.text;
    // The draft of this chat survives a switch and an app kill.
    if (draftsOn) draftAutosave.typed(activeChatId, text);

    final int newlineCount = '\n'.allMatches(text).length;
    final bool shouldShowFullscreen = text.length > 66 || newlineCount >= 2;

    if (currentTextIsEmpty != _lastTextWasEmpty ||
        shouldShowFullscreen != _showFullscreenButton) {
      setState(() {
        _lastTextWasEmpty = currentTextIsEmpty;
        _showFullscreenButton = shouldShowFullscreen;
      });
    }
  }

  void _loadInitialData() {
    // Load chat synchronously (uses microtask internally)
    _loadChatById(widget.selectedChatId);
    unawaited(restoreDraft(widget.selectedChatId));

    // Defer all network-dependent loading to after first frame
    // This ensures the UI renders immediately
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Load model preference first (needed for sending)
      unawaited(loadSavedModelPreference());
      // These can load in parallel after UI is shown
      unawaited(loadSystemPrompt());
      unawaited(NetworkStatusService.quickCheck());
      // Load projects for workspace selection feature
      if (_workspacesEnabled) {
        unawaited(WorkspaceStorageService.loadFromCache());
      }
    });
  }

  @override
  void didUpdateWidget(covariant ChukChatUIMobile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // While the sidebar covers the chat the composer must not hold or take
    // focus. Otherwise a menu, dialog or page that closes over the sidebar
    // hands focus back to the composer and the keyboard pops up unasked.
    // The composer TextField also refuses focus while the sidebar is open.
    if (widget.isSidebarExpanded && !oldWidget.isSidebarExpanded) {
      composerFocusNode.unfocus();
    }
    // ID-BASED: Only react when the actual chat ID changes
    if (widget.selectedChatId != oldWidget.selectedChatId) {
      if (_messengerListening) _loadReactions();
      if (!shouldSwitchChat(loading: _isLoadingChat)) return;
      // BACKGROUND STREAMING: If current chat is streaming, snapshot messages
      // to StreamingManager before clearing. This ensures the stream can
      // continue in background and persist correctly when complete.
      if (!_isLoadingChat &&
          activeChatId != null &&
          _streamingHandler.isChatStreaming(activeChatId!)) {
        final messagesCopy = messages
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        _streamingHandler.setBackgroundMessages(activeChatId!, messagesCopy);
      }

      // Keep the draft of the chat being left before the composer clears.
      if (draftsOn) {
        unawaited(draftAutosave.leave(activeChatId, composerController.text));
      }
      setState(() {
        messages.clear();
        messageRenderCache.clear();
        rowMemo.clear();
        rowExtents.clear();
        _fileHandler.clearAll();
        composerController.clear();
        messageActionsHandler.cancelEdit();
        if (widget.messengerMode) _resetThreadTransientState();
        // Follow-ups typed in the chat being left stay parked under it and
        // go out from there (FollowUpDispatcher), never into the next chat.
        followUps.leaveChat(activeChatId);
      });
      FollowUpDispatcher.instance.kick();

      _loadChatById(widget.selectedChatId);
      unawaited(restoreDraft(widget.selectedChatId));
      if (widget.messengerMode) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => takeAgentsPrefill(),
        );
      }

      final bool newChatIsStreaming =
          activeChatId != null &&
          _streamingHandler.isChatStreaming(activeChatId!);

      if (newChatIsStreaming != _streamingHandler.isStreaming) {
        setState(() {});
      }
    }
  }

  @override
  bool get loadingAgentThread => _isLoadingChat;

  @override
  void onPersistedId(String chatId) => adoptChatId(chatId, notifyParent: false);

  @override
  void takeSharedAttachments(String? shareChat) {
    // Ready files of the screen this one replaced (a remount).
    final List<AttachedFile> carried = AgentsThreadComposer.takeCarriedFiles(
      shareChat,
    );
    for (final AttachedFile f in carried) {
      _fileHandler.addReadyFile(f);
    }
    final List<SharedFile> files = ShareIntentService.instance.takeParkedFiles(
      shareChat,
    );
    if (files.isNotEmpty) _attachSharedFiles(files, chatId: shareChat);
  }

  /// Content shared into the app (system share sheet) goes into the
  /// composer of the chat on screen: the text replaces the draft, the files
  /// are attached. Nothing is sent; the user adds a question and sends.
  void applySharedContent(SharedContent share) {
    if (!mounted) return;
    final String text = share.composerText;
    if (text.isNotEmpty) {
      composerController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    if (share.files.isNotEmpty) _attachSharedFiles(share.files);
    composerFocusNode.requestFocus();
  }

  /// Shared files waiting for their chat ([_flushSharedFiles]).
  List<SharedFile> _pendingSharedFiles = const <SharedFile>[];

  /// The chat they belong to; null for the chat on screen (a new chat).
  String? _pendingSharedChatId;

  /// Files are attached only once their chat is on screen and loaded. A
  /// thread switch clears the composer's files while it loads, and until it
  /// lands the screen still counts as the old chat, so an Agents thread
  /// would be judged by the old chat's model ("images not supported").
  void _attachSharedFiles(List<SharedFile> files, {String? chatId}) {
    _pendingSharedFiles = files;
    _pendingSharedChatId = chatId;
    _flushSharedFiles();
  }

  void _flushSharedFiles() {
    if (!mounted || _pendingSharedFiles.isEmpty || _isLoadingChat) return;
    final String? target = _pendingSharedChatId;
    // A thread with no stored transcript yet loads as a "new chat": no
    // active id, the selected one is the thread.
    if (target != null && (activeChatId ?? widget.selectedChatId) != target) {
      return;
    }
    final List<SharedFile> files = _pendingSharedFiles;
    _pendingSharedFiles = const <SharedFile>[];
    _pendingSharedChatId = null;
    unawaited(
      _fileHandler.attachLocalFiles(<({String path, String name})>[
        for (final SharedFile f in files) (path: f.path, name: f.name),
      ], supportsImages: modelSupportsImageInput),
    );
  }

  /// AGENTS: the thread view remounts this screen when the host's replay
  /// lands, about a second after a thread opens. What the composer holds
  /// then (typed text, a share, attachments) goes to the screen that
  /// replaces this one instead of being lost.
  void _carryDraftAcrossRemount() {
    final String? chatId = activeChatId ?? widget.selectedChatId;
    if (chatId == null || !AgentsThreadComposer.takeRemount(chatId)) return;
    if (commonIsSending) return;
    final List<AttachedFile> attached = _fileHandler.attachedFiles;
    final List<AttachedFile> ready = <AttachedFile>[
      for (final AttachedFile f in attached)
        if (!f.isUploading) f,
    ];
    // An upload in flight belongs to this screen's handler: attach the
    // local file again on the next screen.
    final List<SharedFile> again = <SharedFile>[
      for (final AttachedFile f in attached)
        if (f.localPath case final String path when f.isUploading)
          SharedFile(path: path, name: f.fileName),
      ..._pendingSharedFiles,
    ];
    final String text = composerController.text;
    if (text.trim().isEmpty && ready.isEmpty && again.isEmpty) return;
    AgentsThreadComposer.carryFiles(chatId, ready);
    if (again.isNotEmpty) ShareIntentService.instance.parkFiles(chatId, again);
    // A prefill no screen took yet is newer than this draft.
    if (!AgentsThreadComposer.hasPrefill(chatId)) {
      AgentsThreadComposer.prefill(
        chatId,
        text.trim().isEmpty ? '' : text,
        notify: false,
      );
    }
  }

  @override
  void dispose() {
    if (widget.messengerMode) _carryDraftAcrossRemount();
    WidgetsBinding.instance.removeObserver(_viewInsetRepin);
    AppLifecycleService.instance.removeOnResumeCallback(_handleAppResumed);
    AppLifecycleService.instance.removeOnPauseCallback(_handleAppPaused);
    if (activeChatId != null) {
      _streamingHandler.cancelStream(activeChatId);
    }
    // Tear down the streaming handler so its lifecycle observer
    // unregisters and the periodic snapshot timer is cancelled. Without
    // this each rebuild of the chat State leaks a registered pause
    // callback — and `dispose()` is also our last chance to flush the
    // in-flight snapshot to disk.
    _streamingHandler.dispose();

    NetworkStatusService.isOnlineListenable.removeListener(
      _networkStatusListener,
    );
    composerController.removeListener(_onControllerChanged);
    WidgetsBinding.instance.removeObserver(_metricsObserver);
    if (_messengerListening) {
      ChatReactionService.instance.removeListener(_onMessengerStoreChanged);
      ChatModelSelectionService.instance.removeListener(_onChatModelChanged);
    }

    _rawKeyboardListenerFocusNode.dispose();
    _audioHandler.onLevelsChanged = null;
    unawaited(_audioHandler.dispose());
    super.dispose();
  }

  // --- CHAT MANAGEMENT ---

  void _loadChatById(String? chatId) {
    // The pin belongs to the chat we are leaving, and so does the room it
    // reserved: carried into another chat it would open that one on a screen
    // of blank space.
    hasTopPin = false;
    pinnedExtraSpace = 0;
    _pinnedUiKey = null;

    // The regenerate seed belongs to the chat we are leaving. If its turn is
    // still running it keeps going in the background, so hand the seed over
    // instead of dropping it — otherwise the background completion cannot fold
    // and the previous answer is lost from the pager.
    stashVariantSeedForBackground();

    // Capture sidebar state NOW - before any async operations
    final bool sidebarWasExpanded = widget.isSidebarExpanded;

    void apply(StoredChat chat) {
      activeChatId = chat.id;
      restoreVariantSeedForChat(chat.id);
      openChatSession(chat.id);
      _applyLoadedChat(chat, sidebarWasExpanded);
    }

    unawaited(
      chatLoader.select(
        chatId,
        onCached: apply,
        onLoading: () => setState(() => _isLoadingChat = true),
        onFetched: (chat, _) => apply(chat),
        onEmpty: () {
          setState(() {
            messages.clear();
            messageRenderCache.clear();
            rowMemo.clear();
            rowExtents.clear();
            _fileHandler.clearAll();
            messageActionsHandler.cancelEdit();
            activeChatId = null;
            _isLoadingChat = false;
            showScrollToBottom = false;
          });
          _settleChat(sidebarWasExpanded);
        },
      ),
    );
  }

  void _applyLoadedChat(StoredChat chat, bool sidebarWasExpanded) {
    migrateLegacyVoiceHistory(chat.id);

    // Use the shared ChatMessage->raw-map bridge so mobile and desktop stay in
    // lockstep (it carries modelId/provider/images/attachments/toolCalls/
    // contentBlocks AND the local-only messageId/status/queueId needed to keep
    // stable bubble identity + the "Continue generation" affordance on reload).
    final List<Map<String, String>> newMessages = chat.messages
        .map(ChatUiHelpers.messageToRawMap)
        .toList();

    final recoveredStaleCalls = restoreTranscript(
      newMessages,
      streams: StreamingManager(),
      chatId: chat.id,
      turnRunning: _streamingHandler.isChatStreaming(chat.id),
    );

    setState(() {
      messages
        ..clear()
        ..addAll(newMessages);
      _isLoadingChat = false;
      showScrollToBottom = false;
    });
    // Files shared into this chat while it loaded.
    WidgetsBinding.instance.addPostFrameCallback((_) => _flushSharedFiles());

    if (recoveredStaleCalls) {
      unawaited(
        persistenceHandler
            .persistChat(
              messages: messages
                  .map((m) => Map<String, String>.from(m))
                  .toList(),
              chatId: activeChatId,
              waitForCompletion: false,
              isOffline: _isOffline,
              silent: true,
            )
            .catchError((error) {
              if (kDebugMode) {
                debugPrint(
                  'persistChat (recover stale) failed: ${error.runtimeType}',
                );
              }
              return null;
            }),
      );
    }

    _settleChat(sidebarWasExpanded);
    unawaited(restoreParkedFollowUps(chat.id));
  }

  void _settleChat(bool sidebarWasExpanded) {
    scrollChatToBottom(force: true, animate: false);
    if (_mayFocusOnLoad && !sidebarWasExpanded && !widget.isSidebarExpanded) {
      composerFocusNode.requestFocus();
    }
  }

  @override
  String? get variantActiveChatId => activeChatId;

  @override
  void newChat() {
    chatLoader.cancel();
    _isLoadingChat = false;
    // Preserve the seed for a still-running turn on the chat we are leaving so
    // its background completion can still fold (mirrors _loadChatById).
    stashVariantSeedForBackground();

    // Capture current chat data for background persistence
    final chatIdToSave = activeChatId;
    final messagesToSave = messages.isNotEmpty
        ? messages.map((m) => Map<String, String>.from(m)).toList()
        : null;
    // A turn still running in the chat being left writes the cloud itself
    // when it ends; the save below is then a local checkpoint.
    final bool oldChatTurnRunning =
        chatIdToSave != null &&
        (_streamingHandler.isChatStreaming(chatIdToSave) ||
            (ChatRuntimeRegistry.instance
                    .lookup(chatIdToSave)
                    ?.isSending
                    .value ??
                false));

    // Nothing is pinned in an empty chat, and the room the pin reserved must
    // go with it or the fresh chat opens with a screen of blank space.
    hasTopPin = false;
    pinnedExtraSpace = 0;
    _pinnedUiKey = null;

    if (draftsOn) {
      unawaited(draftAutosave.leave(activeChatId, composerController.text));
    }
    // Clear UI immediately for instant response
    setState(() {
      messages.clear();
      messageRenderCache.clear();
      rowMemo.clear();
      rowExtents.clear();
      activeChatId = null;
      voiceChatId = null;
      _fileHandler.clearAll();
      composerController.clear();
      messageActionsHandler.cancelEdit();
    });

    // Notify parent that we're now on a new chat (null ID)
    widget.onChatIdChanged(null);
    scrollChatToBottom(force: true);
    if (_mayFocusOnLoad && !widget.isSidebarExpanded) {
      composerFocusNode.requestFocus();
    }

    savePreviousChat(
      chatIdToSave,
      messagesToSave,
      turnRunning: oldChatTurnRunning,
      offline: _isOffline,
    );
  }

  @override
  Future<String?> transcriptionToken() async =>
      (await _streamingHandler.getSessionSafely())?.accessToken;

  @override
  bool get saveQueuedVoiceOffline => true;

  // --- FILE HANDLERS ---

  /// The attachment menu, anchored to the plus button in the same style as
  /// the mode menu. It used to be a sheet sliding up from the bottom edge,
  /// which looked like a different app every time it appeared.
  Future<void> _handleAddAttachmentTap(BuildContext anchorContext) async {
    if (!mounted) return;
    final bool supportsImages = modelSupportsImageInput;
    final Color iconFg = Theme.of(context).resolvedIconColor;
    final l10n = AppLocalizations.of(context)!;

    final choice = await showAnchoredComposerMenu<_AttachChoice>(
      anchorContext: anchorContext,
      outlined: true,
      items: <PopupMenuEntry<_AttachChoice>>[
        composerMenuRow(
          value: _AttachChoice.camera,
          iconFg: iconFg,
          icon: Icons.photo_camera_outlined,
          label: l10n.camera,
          isEnabled: supportsImages,
        ),
        composerMenuRow(
          value: _AttachChoice.photos,
          iconFg: iconFg,
          icon: Icons.photo_library_outlined,
          label: l10n.photos,
          isEnabled: supportsImages,
        ),
        composerMenuRow(
          value: _AttachChoice.files,
          iconFg: iconFg,
          icon: Icons.attach_file,
          label: l10n.files,
        ),
        composerMenuRow(
          value: _AttachChoice.chatReference,
          iconFg: iconFg,
          icon: Icons.chat_bubble_outline,
          label: l10n.chatReferenceAction,
        ),
        if (_workspacesEnabled)
          composerMenuRow(
            value: _AttachChoice.workspace,
            iconFg: iconFg,
            icon: Icons.folder_outlined,
            label: selectedWorkspaceId == null
                ? 'Workspace'
                : 'Change workspace',
          ),
      ],
    );

    if (!mounted || choice == null) return;

    switch (choice) {
      case _AttachChoice.camera:
        if (!supportsImages) return;
        unawaited(
          _fileHandler.pickImageFromSource(
            ImageSource.camera,
            supportsImages: supportsImages,
          ),
        );
      case _AttachChoice.photos:
        if (!supportsImages) return;
        unawaited(
          _fileHandler.pickImagesFromGallery(supportsImages: supportsImages),
        );
      case _AttachChoice.files:
        unawaited(_fileHandler.uploadFiles(supportsImages: supportsImages));
      case _AttachChoice.chatReference:
        final file = await pickChatReference(
          context,
          currentChatId: activeChatId,
        );
        if (file != null && mounted) _fileHandler.addReadyFile(file);
      case _AttachChoice.workspace:
        if (!anchorContext.mounted) return;
        await _openWorkspaceMenu(anchorContext);
    }
  }

  /// The workspace in use, shown beside the mode pill — not floating over
  /// the middle of the chat, where it covered the conversation. Tapping it
  /// opens the same workspace menu the plus button does.
  Widget _buildWorkspaceChip(Color iconFg) {
    final workspace = WorkspaceStorageService.getWorkspace(
      selectedWorkspaceId!,
    );
    if (workspace == null) return const SizedBox.shrink();

    return Builder(
      builder: (anchorContext) => InkWell(
        onTap: () => _openWorkspaceMenu(anchorContext),
        borderRadius: BorderRadius.circular(19),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: iconFg.withValues(alpha: 0.3),
              width: 1.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                Icons.folder_outlined,
                size: 17,
                color: workspace.displayColor,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  workspace.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: iconFg,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The workspace picker: the same anchored menu one level deeper, not a
  /// sheet from the bottom of the screen.
  Future<void> _openWorkspaceMenu(BuildContext anchorContext) async {
    final Color iconFg = Theme.of(anchorContext).resolvedIconColor;
    final workspaces = WorkspaceStorageService.activeProjects;

    final choice = await showAnchoredComposerMenu<_WorkspaceChoice>(
      anchorContext: anchorContext,
      outlined: true,
      items: <PopupMenuEntry<_WorkspaceChoice>>[
        composerMenuRow(
          value: const _WorkspaceChoice.pick(null),
          iconFg: iconFg,
          icon: Icons.close,
          label: 'No workspace',
          isSelected: selectedWorkspaceId == null,
        ),
        for (final workspace in workspaces)
          composerMenuRow(
            value: _WorkspaceChoice.pick(workspace.id),
            iconFg: iconFg,
            icon: Icons.folder_outlined,
            label: workspace.name,
            isSelected: workspace.id == selectedWorkspaceId,
          ),
        composerMenuRow(
          value: const _WorkspaceChoice.create(),
          iconFg: iconFg,
          icon: Icons.add,
          label: 'New workspace',
        ),
      ],
    );

    if (!mounted || choice == null) return;

    if (choice.create) {
      await MobileWorkspaceHandler.createNewProject(
        context: context,
        onShowSnackBar: showSnackBar,
        onOpenWorkspaceManagement: _openProjectManagement,
      );
      return;
    }

    final String? id = choice.workspaceId;
    setState(() => selectedWorkspaceId = id);
    showSnackBar(
      id == null
          ? 'Workspace cleared'
          : 'Workspace selected: '
                '${WorkspaceStorageService.getWorkspace(id)?.name ?? id}',
    );
  }

  void _openProjectManagement(String workspaceId) {
    MobileWorkspaceHandler.openProjectManagement(
      context: context,
      workspaceId: workspaceId,
      onStartNewChat: _startNewChatWithProject,
    );
  }

  /// Public entry point for starting a new chat with a workspace context.
  void startNewChatWithWorkspace(String workspaceId) =>
      _startNewChatWithProject(workspaceId);

  void _startNewChatWithProject(String? workspaceId) {
    chatLoader.cancel();
    _isLoadingChat = false;
    // Clear current chat and set workspace
    setState(() {
      activeChatId = null;
      voiceChatId = null;
      messages.clear();
      messageRenderCache.clear();
      rowMemo.clear();
      rowExtents.clear();
      messageActionsHandler.cancelEdit();
      selectedWorkspaceId = workspaceId;
      composerController.clear();
    });
    widget.onChatIdChanged(null);
    if (workspaceId != null) {
      final workspace = WorkspaceStorageService.getWorkspace(workspaceId);
      if (workspace != null) {
        showSnackBar('New chat with workspace: ${workspace.name}');
      }
    }
  }

  /// Build the slim floating pill shown at the top of the chat while a
  /// workspace is selected.
  void _handleFileUploadUpdate(
    String fileId,
    String? markdownContent,
    bool isUploading,
    String? snackBarMessage, {
    List<String>? pageImages,
  }) {
    if (!mounted) return;
    _fileHandler.handleUploadStatusUpdate(
      fileId,
      markdownContent,
      isUploading,
      pageImages: pageImages,
    );
    if (snackBarMessage != null) {
      showSnackBar(snackBarMessage);
    }
    scrollChatToBottom();
  }

  // --- MESSAGE HANDLERS ---

  void _updateToolCallsForMessage(
    int index,
    List<ToolCall> toolCalls,
    String chatId,
  ) {
    final String toolCallsJson = ChatUiHelpers.encodeToolCalls(toolCalls);

    final bool isActiveChat = activeChatId == chatId;
    // Never into a row that is not the answer (stream_window_guard.dart).
    if (mounted && isActiveChat && _streamRowReady(chatId, index)) {
      setState(() {
        ChatUiHelpers.replaceMessageField(
          messages,
          index,
          'toolCalls',
          toolCallsJson,
        );
      });
      unawaited(persistChat(commit: false));
      voiceBinding?.noteTurnTools(chatId, toolCallsJson);
      return;
    }

    if (!isActiveChat) {
      voiceBinding?.noteTurnTools(chatId, toolCallsJson);
      final bool hasInFlightCalls = toolCalls.any(
        (call) =>
            call.status == ToolCallStatus.running ||
            call.status == ToolCallStatus.pending,
      );
      unawaited(
        persistenceHandler
            .updateBackgroundChatMessage(
              chatId: chatId,
              messageIndex: index,
              toolCallsJson: toolCallsJson,
              immediate: !hasInFlightCalls,
            )
            .catchError((error) {
              if (kDebugMode) {
                debugPrint(
                  'updateBackgroundChatMessage (toolCalls) failed: ${error.runtimeType}',
                );
              }
            }),
      );
    }
  }

  void _handleToolImagesProcessed(
    int index,
    List<String> imagePaths,
    String imageMetasJson,
    String? imageCostEur,
    String? imageGeneratedAt,
    String toolCallsJson,
    String chatId,
  ) {
    if (imagePaths.isEmpty) return;

    final isActiveChat = activeChatId == chatId;
    final Map<String, String> images = <String, String>{
      'images': jsonEncode(imagePaths),
      'imageMetas': imageMetasJson,
      'toolCalls': toolCallsJson,
    };
    if (imageCostEur != null) images['imageCostEur'] = imageCostEur;
    if (imageGeneratedAt != null) images['imageGeneratedAt'] = imageGeneratedAt;
    if (mounted && isActiveChat && index >= 0 && index < messages.length) {
      final Map<String, String> message = Map<String, String>.from(
        messages[index],
      )..addAll(images);
      setState(() {
        messages[index] = message;
      });
      unawaited(persistChat(commit: false));
      voiceBinding?.noteTurnImages(chatId, message);
    } else if (!isActiveChat) {
      voiceBinding?.noteTurnImages(chatId, images);
      unawaited(
        persistenceHandler
            .updateBackgroundChatMessage(
              chatId: chatId,
              messageIndex: index,
              toolCallsJson: toolCallsJson,
              images: jsonEncode(imagePaths),
              imageMetas: imageMetasJson,
              imageCostEur: imageCostEur,
              imageGeneratedAt: imageGeneratedAt,
              immediate: true,
            )
            .catchError((error) {
              if (kDebugMode) {
                debugPrint(
                  'updateBackgroundChatMessage (toolImages) failed: ${error.runtimeType}',
                );
              }
            }),
      );
    }
  }

  void _updateContentBlocksForMessage(
    int index,
    String contentBlocksJson,
    String chatId,
  ) {
    final bool isActiveChat = activeChatId == chatId;
    if (mounted && isActiveChat && _streamRowReady(chatId, index)) {
      setState(() {
        final message = Map<String, String>.from(messages[index]);
        message['contentBlocks'] = contentBlocksJson;
        messages[index] = message;
      });
      return;
    }

    if (!isActiveChat) {
      unawaited(
        persistenceHandler
            .updateBackgroundChatMessage(
              chatId: chatId,
              messageIndex: index,
              contentBlocksJson: contentBlocksJson,
            )
            .catchError((error) {
              if (kDebugMode) {
                debugPrint(
                  'updateBackgroundChatMessage (contentBlocks) failed: ${error.runtimeType}',
                );
              }
            }),
      );
    }
  }

  void _updateRequestPayloadForMessage(
    int index,
    String requestPayloadJson,
    String chatId,
  ) {
    final bool isActiveChat = activeChatId == chatId;
    if (!(mounted && isActiveChat && index >= 0 && index < messages.length)) {
      return;
    }

    setState(() {
      ChatUiHelpers.replaceMessageField(
        messages,
        index,
        'debugRequests',
        ChatUiHelpers.appendDebugRequest(
          messages[index]['debugRequests'],
          requestPayloadJson,
        ),
      );
    });
  }

  Future<void> _finalizeAiMessage(
    int index,
    String content,
    String reasoning,
    String chatId,
    double? tps,
  ) async {
    voiceBinding?.completeTurn(chatId, index, content);
    // The turn is over (done, cut, stopped, failed): its payload must not
    // be queued later by another send of this chat.
    _sendsInFlight.remove(chatId);

    // CRITICAL: Clear flags now that streaming is complete
    // This allows realtime updates and didUpdateWidget to proceed
    if (commonIsSending) {
      commonIsSending = false;
    }
    // RELEASE GLOBAL LOCK when streaming completes
    if (ChatStorageService.isMessageOperationInProgress) {
      ChatStorageService.isMessageOperationInProgress = false;
    }

    // Streaming ended: drop the per-token live snapshot so the finalized
    // bubble renders from the persisted message text, not a stale live value.
    ChatRuntimeRegistry.instance.lookup(chatId)?.streamingLive.value = null;

    // Check if this is the active chat (for UI updates)
    final bool isActiveChat = activeChatId == chatId;

    if (mounted && isActiveChat) {
      // Only check bounds for active chat (where messages belongs to this chat)
      if (index < 0 || index >= messages.length) return;

      // Update UI only for active chat
      setState(() {
        final Map<String, String> message = Map<String, String>.from(
          messages[index],
        );
        message['text'] = content;
        message['reasoning'] = reasoning;
        if (tps != null) message['tps'] = tps.toString();
        final String? usage = ChatTurnStats.instance.usageOf(chatId)?.encode();
        if (usage != null) message['usage'] = usage;
        // The answer's signed reasoning (reasoning_replay.dart).
        ChatTurnStats.instance.stampSignedReasoning(message, chatId);
        // Clear any prior `interrupted` flag — a clean finalize means the
        // assistant body is complete now, so we drop the Continue button.
        if (message['status'] == 'interrupted') {
          message.remove('status');
        }
        // A new finalize starts clean; `onTurnError` marks a failed turn
        // right after this.
        markTurnError(message, failed: false);
        // Answer-version pager: on a regenerate, append this fresh answer as a
        // new variant. Content blocks / tool calls / images are written into
        // the message before finalize on mobile, so the snapshot is complete.
        foldRegenVariantOnto(message);
        messages[index] = message;
      });

      settleScrollToBottomIfSticky();
      unawaited(persistChat());
      if (_isAppInBackground) {
        unawaited(
          persistenceHandler
              .updateBackgroundChatMessage(
                chatId: chatId,
                messageIndex: index,
                content: content,
                reasoning: reasoning,
                tps: tps?.toString(),
                status: 'sent',
                immediate: true,
              )
              .catchError((error) {
                if (kDebugMode) {
                  debugPrint(
                    'updateBackgroundChatMessage (background-final) failed: ${error.runtimeType}',
                  );
                }
              }),
        );
      }

      // Drain the message queue — if the user typed while AI was responding.
      drainPendingMessage();
    } else if (!isActiveChat) {
      // User switched to a different chat - messages belongs to the OTHER chat!
      // DO NOT check messages.length - it's the wrong chat's message list.
      //
      // Persist the FULL message list from the streaming snapshot (captured at
      // send start, with the live buffer overlaid) and inject the final answer.
      // This reliably inserts/updates the chat even if it was never persisted
      // yet — the previous single-index update silently dropped the answer when
      // the chat (or its placeholder row) wasn't in storage at flush time,
      // which is exactly the race when you start a NEW chat mid-stream.
      final List<Map<String, dynamic>>? bgMessages = _streamingHandler
          .getBackgroundMessages(chatId);
      if (bgMessages != null && index >= 0 && index < bgMessages.length) {
        final fullMessages = bgMessages.map(transcriptRow).toList();
        fullMessages[index]['text'] = content;
        fullMessages[index]['reasoning'] = reasoning;
        if (tps != null) fullMessages[index]['tps'] = tps.toString();
        final String? usage = ChatTurnStats.instance.usageOf(chatId)?.encode();
        if (usage != null) fullMessages[index]['usage'] = usage;
        ChatTurnStats.instance.stampSignedReasoning(
          fullMessages[index],
          chatId,
        );
        if (fullMessages[index]['status'] == 'interrupted') {
          fullMessages[index].remove('status');
        }
        // Answer-version pager: fold the previous answer into this background
        // turn's row from the seed stashed when the user switched away, so a
        // regenerate that finishes off-screen keeps its pager (writes the
        // variants directly into fullMessages[index]).
        foldBackgroundVariantOnto(chatId, fullMessages[index]);
        unawaited(
          persistenceHandler
              .persistChat(
                messages: fullMessages,
                chatId: chatId,
                isOffline: _isOffline,
                silent: true,
              )
              .catchError((error) {
                if (kDebugMode) {
                  debugPrint(
                    'persistChat (chat-switched full) failed: ${error.runtimeType}',
                  );
                }
                return null;
              }),
        );
      } else {
        // Fallback: no snapshot available — best-effort single-index update.
        unawaited(
          persistenceHandler
              .updateBackgroundChatMessage(
                chatId: chatId,
                messageIndex: index,
                content: content,
                reasoning: reasoning,
                status: 'sent',
                immediate: true,
                // The turn ends here: this patch writes the cloud.
                commit: true,
              )
              .catchError((error) {
                if (kDebugMode) {
                  debugPrint(
                    'updateBackgroundChatMessage (chat-switched) failed: ${error.runtimeType}',
                  );
                }
              }),
        );
      }
    }
  }

  /// Agents only: the state that belongs to the thread being left, dropped
  /// on a thread switch. The Agents screen is no longer remounted per thread,
  /// so without this a queued follow-up would go out into the NEXT thread and
  /// the fly-in / edit bookkeeping would point at rows that are not there.
  /// The original app remounted, which dropped all of it. Reply drafts stay:
  /// they are keyed by chat and cannot leak.
  void _resetThreadTransientState() {
    restoredAttachmentIds.clear();
    _flyInKey = null;
  }

  /// Puts [payload] into the outbox, marks the bubble at [userIdx] as
  /// waiting and drops the placeholder, then saves the chat on this device.
  Future<bool> _queueForLater(
    OfflineSendPayload payload, {
    required int userIdx,
    required int placeholderIdx,
    bool kick = false,
  }) async {
    var ok = true;
    try {
      final queueId = await OfflineSendCoordinator.enqueue(payload, kick: kick);
      void mark() => OfflineSendBridge.markQueued(
        messages,
        userIdx: userIdx,
        placeholderIdx: placeholderIdx,
        queueId: queueId,
      );
      mounted ? setState(mark) : mark();
    } catch (e) {
      ok = false;
      if (kDebugMode) {
        debugPrint('[Mobile-Send] enqueue failed: ${e.runtimeType}');
      }
      void fail() => OfflineSendBridge.markEnqueueFailed(
        messages,
        userIdx: userIdx,
        placeholderIdx: placeholderIdx,
        error: e.toString(),
      );
      mounted ? setState(fail) : fail();
    }
    unawaited(
      persistenceHandler.persistChat(
        messages: messages,
        chatId: payload.chatId,
        isOffline: true,
      ),
    );
    return ok;
  }

  /// The streaming handler's hook: the send failed on the network before
  /// the server accepted it. Queue it instead of showing an error.
  Future<bool> _onSendNotAccepted(String chatId, int placeholderIndex) async {
    final payload = _sendsInFlight.remove(chatId);
    if (payload == null || activeChatId != chatId) return false;
    final userIdx = placeholderIndex - 1;
    if (userIdx < 0 ||
        userIdx >= messages.length ||
        messages[userIdx]['sender'] != 'user') {
      return false;
    }
    final ok = await _queueForLater(
      // The re-send keeps this turn's `client_request_id`s: the server may
      // have taken the first pass even though no frame came back.
      payload.withRequestBase(_streamingHandler.turnRequestBase),
      userIdx: userIdx,
      placeholderIdx: placeholderIndex,
      kick: true,
    );
    if (!ok) return false;
    commonIsSending = false;
    ChatStorageService.isMessageOperationInProgress = false;
    drainPendingMessage();
    return true;
  }

  /// Whether a stream update for row [index] can be written now, after a
  /// rebuild of the window when the row moved (stream_window_guard.dart).
  bool _streamRowReady(String chatId, int index) =>
      StreamWindowGuard.canApply(messages, index) ||
      (rebuildStreamWindow(chatId, index) &&
          StreamWindowGuard.canApply(messages, index));

  @override
  bool rebuildStreamWindow(String chatId, int index) {
    if (!mounted ||
        !StreamWindowGuard.mayRebuild(
          chatId,
          'row $index of ${messages.length} is not the answer',
        )) {
      return false;
    }
    final List<Map<String, String>>? rows = StreamWindowGuard.rebuildFrom(
      _streamingHandler.getBackgroundMessages(chatId),
      index,
    );
    if (rows == null) return false;
    setState(() {
      messages
        ..clear()
        ..addAll(rows);
      messageRenderCache.clear();
      rowMemo.clear();
      rowExtents.clear();
    });
    return true;
  }

  @override
  Future<void> sendMessage() => _sendComposerOrVoice();

  /// The send. [voiceText] is a task a voice call hands to this chat: sent
  /// as this user message, with no attachments and no reply quote, without
  /// touching the composer; its turn is reported through
  /// [onVoiceTurnStarted] (voice/voice_turn_queue.dart).
  Future<void> _sendComposerOrVoice({
    String? voiceText,
    VoiceTurnStarted? onVoiceTurnStarted,
  }) async {
    // CHAT-80: the agent still works on the last message. This one is
    // answered next to it, at once: no queue in an Agents thread.
    if (voiceText == null &&
        sendsNextToWork &&
        (_isCurrentChatStreaming || commonIsSending) &&
        composerController.text.trim().isNotEmpty) {
      await _detachForSideSend();
    }
    // Prevent double-send on slow network (user tapping send repeatedly)
    if (commonIsSending) return;

    // SET GLOBAL LOCK IMMEDIATELY - before any async operations or early returns
    // This prevents didUpdateWidget from loading a different chat during send
    ChatStorageService.isMessageOperationInProgress = true;

    if (_isCurrentChatStreaming) {
      // A voice task never queues here: the voice queue waits for the chat.
      if (voiceText != null) return;
      // AI is still streaming — queue the message instead of cancelling.
      final text = composerController.text.trim();
      if (text.isNotEmpty) {
        if (mounted) {
          setState(() => followUps.enqueue(text));
        } else {
          followUps.enqueue(text);
        }
        composerController.clear();
      }
      // Do NOT release the global lock — the original streaming operation
      // is still in progress and will release it upon completion.
      return;
    }

    // Offline check happens after the user message is added below so we can
    // enqueue + reflect "pending" in the UI.

    if (voiceText == null && _fileHandler.hasUploading) {
      showSnackBar('Upload in progress');
      ChatStorageService.isMessageOperationInProgress = false;
      return;
    }

    // Check if a model is selected
    if (selectedModelId.isEmpty) {
      showSnackBar('Please select a model first');
      ChatStorageService.isMessageOperationInProgress = false;
      return;
    }

    // Set flag to block realtime updates during send operation
    commonIsSending = true;

    // CRITICAL FIX: Sync activeChatId with widget.selectedChatId if out of sync
    // This handles cases where activeChatId was cleared but user is still on existing chat
    if (activeChatId == null && widget.selectedChatId != null) {
      activeChatId = widget.selectedChatId;
      // May be a return to a chat with a background regenerate still running.
      restoreVariantSeedForChat(widget.selectedChatId);
    }

    // Credit/free message checks are handled server-side (API returns 402)

    final String typedInput = voiceText ?? composerController.text.trim();
    final bool hasAttachments =
        voiceText == null && _fileHandler.getUploadedFiles().isNotEmpty;
    final ChatReply? replyForSend = widget.messengerMode && voiceText == null
        ? _replyDrafts[_messengerChatKey]
        : null;
    final String originalUserInput =
        replyForSend != null && (typedInput.isNotEmpty || hasAttachments)
        ? replyForSend.compose(typedInput)
        : typedInput;

    if (originalUserInput.isEmpty && !hasAttachments) {
      commonIsSending = false;
      ChatStorageService.isMessageOperationInProgress = false;
      return;
    }

    // Validate message using MessageCompositionService
    final List<Map<String, dynamic>> apiHistory = _buildApiHistory();
    final MessageCompositionResult validationResult =
        await MessageCompositionService.prepareMessage(
          userInput: originalUserInput,
          attachedFiles: voiceText == null
              ? _fileHandler.attachedFiles
              : const <AttachedFile>[],
          selectedModelId: selectedModelId,
          apiHistory: apiHistory,
          systemPrompt: systemPrompt,
          getProviderSlug: ensureProviderSlugForCurrentModel,
        );

    if (!validationResult.isValid) {
      commonIsSending = false;
      ChatStorageService.isMessageOperationInProgress = false;
      showSnackBar(validationResult.errorMessage ?? 'Invalid message');
      return;
    }

    // Check if widget was disposed during async operation
    if (!mounted) {
      commonIsSending = false;
      ChatStorageService.isMessageOperationInProgress = false;
      return;
    }

    // Generate chat ID if new chat and capture it immediately
    // CRITICAL: Capture the chatId in a local variable to prevent race conditions.
    // activeChatId could be changed by callbacks during async operations below.
    // An id a voice call made for a new chat is still a new chat here: it
    // is not stored yet and has no title.
    final bool isNewChat = activeChatId == null || activeChatId == voiceChatId;
    voiceChatId = null;
    activeChatId ??= _uuid.v4();
    final String chatIdForThisMessage = activeChatId!;

    // Extract prepared values from validation result
    final String displayMessageText = validationResult.displayMessageText!;
    final List<String>? imageDataUrls = validationResult.images;

    // CRITICAL: Capture attached files BEFORE clearing them
    // These need to be passed to the streaming handler for the API call
    final List<AttachedFile> attachedFilesForApi = voiceText == null
        ? List.from(_fileHandler.attachedFiles)
        : <AttachedFile>[];

    final userMessage = userTurnRow(
      text: displayMessageText,
      modelId: selectedModelId,
      provider: selectedProviderSlug ?? '',
      files: attachedFilesForApi,
      images: imageDataUrls,
      fromComposer: voiceText == null,
    );
    setState(() {
      if (replyForSend != null) _replyDrafts.remove(_messengerChatKey);
      messages.add(userMessage);
      // Mark this message so its list item flies up on entrance, and pin it:
      // the question goes to the top of the viewport and the answer arrives
      // underneath it, instead of the list staying glued to the bottom and
      // scrolling the question away after the first few lines.
      _flyInKey = ChatUiHelpers.stableUiKey(userMessage, _uuid);
      _pinnedUiKey = _flyInKey;

      // A voice task leaves the reader's draft and attachments alone.
      if (voiceText == null) {
        composerController.clear();
        // The text is a message now. A send the outbox refuses puts it
        // back, and the composer listener keeps it as the draft again.
        if (draftsOn) unawaited(draftAutosave.sent(activeChatId));
        // Always clear attachments after sending (not just uploaded ones)
        // Clear directly without relying on callback since we're already in setState
        if (_fileHandler.attachedFiles.isNotEmpty) {
          _fileHandler.attachedFiles.clear();
        }
      }
      messages.add({
        'sender': 'ai',
        'text': 'Thinking...',
        'reasoning': '',
        'modelId': selectedModelId,
        'provider': selectedProviderSlug ?? '',
        'startedAt': DateTime.now().toIso8601String(),
      });
    });

    final int placeholderIndex = messages.length - 1;
    // A phone closes the keyboard after a send, so the answer has the
    // screen; a hardware keyboard keeps the focus for the next message.
    if (voiceText == null) {
      if (_mayAutoFocusComposer) {
        composerFocusNode.requestFocus();
      } else {
        composerFocusNode.unfocus();
      }
    }
    pinMessageToTop();

    // ── Offline outbox (docs/OFFLINE_SEND.md) ──────────────────────
    // Offline, behind rows that already wait in this chat, or with an
    // image that is only in the offline store: the send goes into the
    // outbox. The user bubble shows "waiting", the AI placeholder goes,
    // the chat is saved, and the outbox sends it once it can.
    OfflineSendPayload payloadFor(String? prompt) => OfflineSendPayload(
      chatId: chatIdForThisMessage,
      messageText: validationResult.aiPromptContent ?? displayMessageText,
      modelId: selectedModelId,
      providerSlug: selectedProviderSlug ?? '',
      systemPrompt: prompt,
      imagesJson: userMessage['images'],
      attachmentsJson: userMessage['attachments'],
      attachedFilesJson: userMessage['attachedFilesJson'],
      maxTokens: validationResult.maxResponseTokens,
      reasoningEffort: clampedReasoningEffort(
        selectedModelId,
        selectedProviderSlug,
      ),
    );
    if (OfflineSendBridge.mustQueue(
      chatIdForThisMessage,
      imagePaths: imageDataUrls,
    )) {
      // Resolve the system prompt the same way the online path does, so the
      // replay later behaves identically (workspace context, etc.).
      final resolvedSystemPrompt = await _resolveSystemPromptForSend();
      final payload = payloadFor(resolvedSystemPrompt);
      final bool queued = await _queueForLater(
        payload,
        userIdx: placeholderIndex - 1,
        placeholderIdx: placeholderIndex,
        kick: NetworkStatusService.isOnline,
      );
      // Not accepted anywhere: the draft comes back (idea 67, the draft
      // clears only once the send is accepted).
      if (!queued &&
          voiceText == null &&
          mounted &&
          composerController.text.trim().isEmpty) {
        setState(() {
          composerController.text = typedInput;
          composerController.selection = TextSelection.collapsed(
            offset: typedInput.length,
          );
        });
      }
      // Propagate the new chat ID to the parent so chat-switch behavior
      // stays consistent. Without this the parent thinks selection is
      // still null while this widget already owns chatIdForThisMessage.
      if (isNewChat) {
        widget.onChatIdChanged(chatIdForThisMessage);
      }
      commonIsSending = false;
      ChatStorageService.isMessageOperationInProgress = false;
      return;
    }

    // Save the chat before the turn starts, for a reliable chat ID. On this
    // device only: the cloud gets the chat once, when the turn ends.
    // Use the captured chatIdForThisMessage to ensure consistency
    final storedChat = await persistenceHandler.persistChat(
      messages: messages,
      chatId: chatIdForThisMessage,
      waitForCompletion: true,
      isOffline: _isOffline,
      commit: false,
    );

    // Check if widget was disposed during persist operation
    if (!mounted) {
      commonIsSending = false;
      ChatStorageService.isMessageOperationInProgress = false;
      return;
    }

    // Verify the stored chat ID matches what we expected
    if (storedChat != null) {
      if (storedChat.id != chatIdForThisMessage) {
        ChatTurnStats.instance.rename(chatIdForThisMessage, storedChat.id);
      }
      activeChatId = storedChat.id;

      // ID-BASED: Notify parent when a new chat is created
      if (isNewChat) {
        widget.onChatIdChanged(storedChat.id);

        // Auto-generate title for new chats (fire and forget)
        unawaited(
          TitleGenerationService.generateAndApplyTitle(
            storedChat.id,
            displayMessageText,
          ).catchError((error) {
            if (kDebugMode) {
              debugPrint('Title generation failed: ${error.runtimeType}');
            }
          }),
        );
      }
    }

    // Resolve system prompt with workspace context (if any)
    final resolvedSystemPrompt = await _resolveSystemPromptForSend();

    // Send with streaming handler using the CAPTURED chatId, not activeChatId
    // This prevents race conditions where activeChatId could be changed by callbacks
    _sendsInFlight[chatIdForThisMessage] = payloadFor(resolvedSystemPrompt);
    // The turn is under way: a voice task learns which row answers it.
    onVoiceTurnStarted?.call(chatIdForThisMessage, placeholderIndex);
    // NOTE: commonIsSending is cleared in _finalizeAiMessage() when streaming completes,
    // NOT here. This prevents race conditions where didUpdateWidget fires while streaming.
    await _streamingHandler.sendMessage(
      userInput: originalUserInput,
      attachedFiles: attachedFilesForApi,
      selectedModelId: selectedModelId,
      selectedProviderSlug: selectedProviderSlug,
      messages: messages,
      systemPrompt: resolvedSystemPrompt,
      activeChatId: chatIdForThisMessage,
      placeholderIndex: placeholderIndex,
      getProviderSlug: ensureProviderSlugForCurrentModel,
      isOffline: _isOffline,
      includeRecentImagesInHistory: widget.includeRecentImagesInHistory,
      includeAllImagesInHistory: widget.includeAllImagesInHistory,
      includeReasoningInHistory: widget.includeReasoningInHistory,
      includeToolResultsInHistory: widget.includeToolResultsInHistory,
      toolCallingEnabled: widget.toolCallingEnabled,
      toolDiscoveryMode: widget.toolDiscoveryMode,
      reasoningEffort: clampedReasoningEffort(
        selectedModelId,
        selectedProviderSlug,
      ),
    );
  }

  List<Map<String, dynamic>> _buildApiHistory() {
    final List<Map<String, dynamic>> history = <Map<String, dynamic>>[];
    for (final Map<String, String> message in messages) {
      final String? sender = message['sender'];
      final String? text = message['text'];

      if (sender == 'user') {
        if (text == null || text.trim().isEmpty || text == 'Thinking...') {
          continue;
        }
        history.add({'role': 'user', 'content': text});
      } else if (sender == 'ai' || sender == 'assistant') {
        // Include prior tool calls + results so the model can reuse data
        // it already fetched on a follow-up question.
        final assistantContent = formatAssistantContent(
          message,
          includeReasoning: widget.includeReasoningInHistory,
          includeToolResults: widget.includeToolResultsInHistory,
        );
        if (assistantContent == null) continue;
        history.add({'role': 'assistant', 'content': assistantContent});
      }
    }
    return history;
  }

  Future<String?> _resolveSystemPromptForSend() => resolveChatPrompt(
    workspaceId: _workspacesEnabled ? selectedWorkspaceId : null,
  );

  void _updateCancelledMessage() {
    // Clear flags since stream was cancelled
    if (commonIsSending) {
      commonIsSending = false;
    }
    // RELEASE GLOBAL LOCK when stream is cancelled
    if (ChatStorageService.isMessageOperationInProgress) {
      ChatStorageService.isMessageOperationInProgress = false;
    }

    if (mounted) {
      setState(() => markAnswerCancelled(messages));
      unawaited(persistChat());
    }
  }

  /// Cancel any ongoing operation (streaming or sending)
  Future<void> _cancelCurrentOperation() async {
    // An explicit stop does not send the queue on its own: the waiting
    // messages go back into the composer. Nothing typed is lost.
    cancelPendingMessage();

    if (_isCurrentChatStreaming) {
      // Stream is active - cancel via handler
      await _streamingHandler.cancelStream(activeChatId);
      _updateCancelledMessage();
    } else if (commonIsSending) {
      // Only sending flag is set (stream not yet started) - reset state
      _streamingHandler.resetState();
      commonIsSending = false;
      if (ChatStorageService.isMessageOperationInProgress) {
        ChatStorageService.isMessageOperationInProgress = false;
      }
      if (mounted) {
        setState(() {});
        showSnackBar('Cancelled');
      }
    }
  }

  @override
  Future<void> submitEditedMessage(
    int index,
    String newText, {
    bool removeFollowingAssistant = true,
    bool clearMessagesBelow = false,
    List<AttachedFile>? attachedFilesOverride,
    bool isRegenerate = false,
    bool applyDictation = false,
  }) async {
    // One at a time. The artifact rollback below awaits the network, so a
    // second tap on Retry got past the streaming guard, cut the list, and the
    // first run came back with a stale index: a RangeError, or two sends.
    // Per chat: an edit waiting in chat A must not swallow a Retry in chat B.
    final String? chatId = activeChatId;
    if (!_submittingEdits.add(chatId)) return;
    try {
      await _submitEditedMessage(
        index,
        newText,
        removeFollowingAssistant: removeFollowingAssistant,
        clearMessagesBelow: clearMessagesBelow,
        attachedFilesOverride: attachedFilesOverride,
        isRegenerate: isRegenerate,
        applyDictation: applyDictation,
      );
    } finally {
      _submittingEdits.remove(chatId);
    }
  }

  final Set<String?> _submittingEdits = <String?>{};

  Future<void> _submitEditedMessage(
    int index,
    String newText, {
    required bool removeFollowingAssistant,
    required bool clearMessagesBelow,
    required List<AttachedFile>? attachedFilesOverride,
    required bool isRegenerate,
    required bool applyDictation,
  }) async {
    if (index < 0 || index >= messages.length) return;
    if (_streamingHandler.isStreaming || _streamingHandler.isSending) {
      showSnackBar('Please wait');
      return;
    }
    final String? chatIdAtStart = activeChatId;
    // An edit, resend or outbox send is not the fresh send whose payload
    // may still be recorded: it must never queue that one.
    if (chatIdAtStart != null) _sendsInFlight.remove(chatIdAtStart);

    setState(() {
      // Past the guard: the edit goes through. Voice keys first, they
      // compare against the old text.
      if (applyDictation) {
        DictationTracker.instance.applyToEdit(messages[index], newText);
      }
      messages[index]['text'] = newText;
      // Reflect the attachment set chosen during editing (the user may have
      // removed images) so the saved bubble and any future edit match it.
      if (attachedFilesOverride != null) {
        ChatUiHelpers.writeAttachmentsToMessage(
          messages[index],
          attachedFilesOverride,
        );
      }
    });

    // Answer-version pager: on a regenerate, archive the answer being
    // discarded so the fresh answer can be appended as a new variant. Must run
    // BEFORE the tail is removed below.
    final List<Map<String, dynamic>>? regenVariantSeed = isRegenerate
        ? captureRegenSeed(index)
        : null;

    final discarded = DiscardedTurns.cut(
      messages,
      index,
      clearMessagesBelow: clearMessagesBelow,
      removeFollowingAssistant: removeFollowingAssistant,
    );

    if (discarded.needsRollback) {
      final target = EditTarget(chatIdAtStart, index, messages);
      await rollbackEdit(target, discarded, isOffline: _isOffline);
      if (!mounted || !target.stillCurrent(activeChatId, messages)) return;
    }

    // Resend with new text
    final String originalUserInput = newText;
    late int placeholderIndex;

    // Always use the currently selected model and provider for resend
    // This allows users to switch models and resend with the new selection
    final String modelIdToUse = selectedModelId;
    final String? providerToUse = selectedProviderSlug;

    // Update the user message with the new model/provider
    messages[index]['modelId'] = modelIdToUse;
    messages[index]['provider'] = providerToUse ?? '';

    final List<AttachedFile> attachedFilesForResend =
        attachedFilesOverride ??
        ChatUiHelpers.reconstructAttachedFilesForResend(messages[index], _uuid);
    if (kDebugMode) {
      debugPrint(
        '[ResendDebug] Reconstructed ${attachedFilesForResend.length} attached files for resend',
      );
    }

    // Generate chat ID if needed BEFORE persisting
    activeChatId ??= _uuid.v4();
    final String chatId = activeChatId!;

    // Keep builtin tools (artifact_manager, typst_compile) pointing at
    // this chat even if widget.selectedChatId is transiently null
    // during the async resend flow. Without this, the tool handler
    // aborts with "No active chat. Start or select a chat first."
    ChatStorageService.activeMessageChatId = chatId;
    ChatStorageService.selectedChatId ??= chatId;

    // Stamp the new assistant turn with a stable messageId so any
    // artifact versions it produces (create / rewrite / inline tag) are
    // tied to this turn for future regenerate rollbacks. Mirrors the
    // desktop resend path.
    final String assistantMessageId = _uuid.v4();
    ArtifactStorageService.currentMessageId = assistantMessageId;
    // Arm the variant fold for this turn (keyed by the new messageId), or
    // clear it when this is not a regenerate.
    armVariantSeed(regenVariantSeed, assistantMessageId);
    setState(() {
      messages.add({
        'sender': 'ai',
        'text': 'Thinking...',
        'reasoning': '',
        'modelId': modelIdToUse,
        'provider': providerToUse ?? '',
        'messageId': assistantMessageId,
        'startedAt': DateTime.now().toIso8601String(),
      });
      placeholderIndex = messages.length - 1;
    });

    // Persist immediately after editing - chat ID is now guaranteed to exist.
    // On this device only: the resend's turn writes the cloud when it ends.
    unawaited(persistChat(commit: false));
    scrollChatToBottom(force: true);

    // Resolve system prompt with workspace context (if any)
    final resolvedSystemPrompt = await _resolveSystemPromptForSend();
    _sendsInFlight.remove(chatId);

    // Send using streaming handler with preserved model/provider and attached files
    await _streamingHandler.sendMessage(
      userInput: originalUserInput,
      attachedFiles: attachedFilesForResend,
      selectedModelId: modelIdToUse,
      selectedProviderSlug: providerToUse,
      messages: messages,
      systemPrompt: resolvedSystemPrompt,
      activeChatId: chatId,
      placeholderIndex: placeholderIndex,
      getProviderSlug: () async => providerToUse,
      isOffline: _isOffline,
      includeRecentImagesInHistory: widget.includeRecentImagesInHistory,
      includeAllImagesInHistory: widget.includeAllImagesInHistory,
      includeReasoningInHistory: widget.includeReasoningInHistory,
      includeToolResultsInHistory: widget.includeToolResultsInHistory,
      toolCallingEnabled: widget.toolCallingEnabled,
      toolDiscoveryMode: widget.toolDiscoveryMode,
      reasoningEffort: clampedReasoningEffort(modelIdToUse, providerToUse),
    );
  }

  /// Continue an interrupted assistant message — appends new tokens onto the
  /// existing message instead of creating a fresh placeholder.
  ///
  /// Triggered by the "Continue generation" affordance the bubble renders on
  /// any AI message whose persisted status is [ChatMessageStatus.interrupted].
  Future<void> _continueGenerationAt(
    int aiIndex, {
    bool automatic = false,
  }) async {
    // [automatic]: an Agents turn that goes on by itself. It shows no snack
    // bar and does not scroll (this path never scrolls).
    if (_streamingHandler.isStreaming || _streamingHandler.isSending) {
      if (!automatic) showSnackBar('Please wait');
      return;
    }
    final request = ChatUiHelpers.prepareContinuation(
      messages: messages,
      messageIndex: aiIndex,
      fallbackModelId: selectedModelId,
      fallbackProvider: selectedProviderSlug,
      chatId: activeChatId,
    );
    if (request == null) {
      if (!automatic) showSnackBar('Nothing to continue from');
      return;
    }

    // Persist the active chat id even if widget.selectedChatId is null
    // during this async flow — same protection as resend.
    activeChatId ??= _uuid.v4();
    final String chatId = activeChatId!;
    final runtime = ChatRuntimeRegistry.instance.get(chatId);
    if (runtime.isSending.value || _streamingHandler.isChatStreaming(chatId)) {
      if (!automatic) showSnackBar('Please wait');
      return;
    }
    runtime.isSending.value = true;
    ChatStorageService.activeMessageChatId = chatId;
    ChatStorageService.selectedChatId ??= chatId;
    // A continue is never queued; no older payload may be either.
    _sendsInFlight.remove(chatId);

    final continuationKey = ChatUiHelpers.stableUiKey(
      messages[request.messageIndex],
      _uuid,
    );
    final originalStatus = messages[request.messageIndex]['status'];
    var handedToStreamingHandler = false;
    setState(() {
      // Flip the status off immediately so the Continue button doesn't
      // double-trigger while the new stream is running.
      final m = Map<String, String>.from(messages[request.messageIndex]);
      m.remove('status');
      messages[request.messageIndex] = m;
    });

    try {
      final resolvedSystemPrompt = await _resolveSystemPromptForSend();
      if (!mounted ||
          activeChatId != chatId ||
          _streamingHandler.isStreaming ||
          _streamingHandler.isSending ||
          request.messageIndex != messages.length - 1 ||
          messages[request.messageIndex]['sender'] != 'ai' ||
          ChatUiHelpers.stableUiKey(messages[request.messageIndex], _uuid) !=
              continuationKey) {
        return;
      }

      handedToStreamingHandler = true;
      await _streamingHandler.sendMessage(
        userInput: TurnContinuation.inputFor(chatId),
        attachedFiles: const <AttachedFile>[],
        selectedModelId: request.modelId,
        selectedProviderSlug: request.provider,
        messages: request.historyMessages,
        systemPrompt: resolvedSystemPrompt,
        activeChatId: chatId,
        // Stream into the EXISTING assistant message instead of creating a
        // new one — the prior text is seeded into the accumulator below.
        placeholderIndex: request.messageIndex,
        getProviderSlug: () async => request.provider,
        isOffline: _isOffline,
        includeRecentImagesInHistory: widget.includeRecentImagesInHistory,
        includeAllImagesInHistory: widget.includeAllImagesInHistory,
        includeReasoningInHistory: widget.includeReasoningInHistory,
        includeToolResultsInHistory: widget.includeToolResultsInHistory,
        toolCallingEnabled: widget.toolCallingEnabled,
        toolDiscoveryMode: widget.toolDiscoveryMode,
        reasoningEffort: clampedReasoningEffort(
          request.modelId,
          request.provider,
        ),
        continuePriorText: request.priorText,
        continuePriorContentBlocksJson: request.priorContentBlocksJson,
      );
    } finally {
      runtime.isSending.value = false;
      if (!handedToStreamingHandler &&
          mounted &&
          activeChatId == chatId &&
          request.messageIndex < messages.length) {
        setState(() {
          final message = Map<String, String>.from(
            messages[request.messageIndex],
          );
          if (originalStatus == null) {
            message.remove('status');
          } else {
            message['status'] = originalStatus;
          }
          messages[request.messageIndex] = message;
        });
      }
    }

    if (kDebugMode) {
      debugPrint(
        '🔁 [Continue] resumed AI message ${request.messageIndex} '
        '(priorText chars=${request.priorText.length})',
      );
    }
  }

  // --- FULLSCREEN EDITOR ---

  Future<void> _openFullscreenEditor() async {
    final result = await showFullscreenComposer(
      context,
      initialText: composerController.text,
    );
    if (!mounted) return;
    if (result != null) {
      setState(() {
        composerController.text = result;
        composerController.selection = TextSelection.fromPosition(
          TextPosition(offset: result.length),
        );
      });
    }
  }

  // --- UTILITY METHODS ---

  /// [commit] false: a checkpoint inside a running turn, saved on this
  /// device only. See [ChatPersistenceHandler.persistChat].
  @override
  Future<StoredChat?> persistChat({
    bool waitForCompletion = false,
    bool commit = true,
  }) async {
    return await persistenceHandler.persistChat(
      messages: messages,
      chatId: activeChatId,
      waitForCompletion: waitForCompletion,
      isOffline: _isOffline,
      commit: commit,
    );
  }

  @override
  Widget build(BuildContext context) => OfficeChatHostBinding(
    // The chat's Office page opens over it, full screen (docs/OFFICE.md).
    chatId: activeChatId ?? widget.selectedChatId,
    child: _buildChat(context),
  );

  Widget _buildChat(BuildContext context) {
    final theme = Theme.of(context);
    final Color iconFg = theme.resolvedIconColor;

    // No LayoutBuilder here. The hosting Scaffold resizes its body while the
    // keyboard slides up, so a screen-wide LayoutBuilder re-ran this whole
    // subtree — composer, list, mode selector — during the layout phase of
    // every animation frame, for a value (the width) that never changes.
    //
    // sizeOf/viewPaddingOf subscribe to one aspect each; MediaQuery.of would
    // subscribe to viewInsets too and bring the per-frame rebuild back.
    //
    // Not paddingOf: `padding.bottom` falls from the gesture bar to 0 over
    // the first frames of the keyboard, and each step would rebuild this
    // screen. [_keyboardOpen] says the same thing once, and the composer's
    // own SafeArea still follows the padding frame by frame.
    //
    // Not the focus either: the field keeps the caret with the keyboard
    // closed (autofocus on a new chat, the back key hides the keyboard).
    // Then the gesture bar was left out of the reserved room and the last
    // message's actions sat under the composer.
    final double availableWidth = MediaQuery.sizeOf(context).width;
    final double bottomPadding = _keyboardOpen
        ? 0
        : MediaQuery.viewPaddingOf(context).bottom;

    const double effectiveHorizontalPadding = _kHorizontalPaddingSmall;
    final double maxPossibleChatContentWidth = math.max(
      0.0,
      availableWidth - (effectiveHorizontalPadding * 2),
    );
    final double constrainedChatContentWidth = math.min(
      _kMaxChatContentWidth,
      maxPossibleChatContentWidth,
    );

    return _buildChatContent(
      context: context,
      bottomPadding: bottomPadding,
      theme: theme,
      iconFg: iconFg,
      expandedInputWidth: constrainedChatContentWidth,
      effectiveHorizontalPadding: effectiveHorizontalPadding,
    );
  }

  Widget _buildChatContent({
    required BuildContext context,
    required double bottomPadding,
    required ThemeData theme,
    required Color iconFg,
    required double expandedInputWidth,
    required double effectiveHorizontalPadding,
  }) {
    final bool hasAttachments = _fileHandler.hasAttachments;
    final bool hasMessages = messages.isNotEmpty;
    // Messenger mode: the agent's run on the host outlives this screen's
    // own stream (a remount, a reconnect), so its typing bubble follows
    // [ChukChatUIMobile.hostRunActive] — unless the local stream already
    // shows the answer being written.
    final showHostTyping = showsHostTyping;
    final double composerEstimate =
        // 46 pill + 8 gap + ~10 disclaimer. Was 153 while the composer was the
        // tall boxed variant; leaving it there over-reserved the first frame.
        64.0 +
        (hasAttachments ? 80.0 : 0.0) +
        40.0 * followUps.queue.length +
        bottomPadding;
    // Distance from the bottom edge to the top of the composer, plus a small
    // gap so the last message never sits flush against the input box. The
    // composer is offset `effectiveHorizontalPadding` from the bottom edge.
    // The measured height stops at the composer's own column: the SafeArea
    // that lifts it above the gesture bar sits outside MeasureSize, so its
    // inset has to be added here. Without it the last card of a message
    // ends up behind the input box.
    // The top of the composer, measured from the bottom edge.
    final double composerTop =
        effectiveHorizontalPadding +
        (composerHeight > 0
            ? composerHeight + bottomPadding
            : composerEstimate);
    // The call pill over the chat (CHAT-299): the transcript makes room for
    // it, so the last message can scroll clear of it.
    final double voiceDockSpace = (voiceDock?.shown ?? false)
        ? VoiceCallDock.height + _kVoiceDockGap
        : 0;
    final double composerReservedSpace =
        composerTop +
        voiceDockSpace +
        ComposerMetrics.transcriptGap +
        // Room for the pinned question to reach the top. Zero when nothing
        // is pinned, and dropped again once the reader has read to the end.
        pinnedExtraSpace;
    final EdgeInsets listPadding = EdgeInsets.fromLTRB(
      effectiveHorizontalPadding,
      10 + widget.topInset,
      effectiveHorizontalPadding,
      composerReservedSpace,
    );

    final Color accent = theme.colorScheme.primary;
    final Color bg = theme.scaffoldBackgroundColor;

    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // No manual keyboard padding: the hosting Scaffold already strips
          // viewInsets from this subtree and resizes the body, so the old
          // EdgeInsets.only(bottom: keyboardInset) was always zero — it only
          // forced this widget to depend on an animating value.
          Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                // Unfocus the node itself, not the scope: a scope unfocus
                // keeps the composer in the route's focus history, and the
                // next closing menu or dialog gives it focus back.
                FocusManager.instance.primaryFocus?.unfocus();
              },
              child: Stack(
                children: [
                  (hasMessages ||
                          showHostTyping ||
                          widget.transcriptFooter != null)
                      ? Align(
                          alignment: Alignment.center,
                          child: Container(
                            constraints: BoxConstraints(
                              maxWidth: expandedInputWidth,
                            ),
                            child: SelectionCopyArea(
                              // Layout can change the metrics without a user
                              // scroll — a finishing answer shrinks
                              // maxScrollExtent, an image sizes itself. A plain
                              // controller listener stays silent then, so the
                              // follow and the scroll-to-bottom button hold a
                              // stale state. Desktop already listens; mobile
                              // needs it more, because it recycles bubbles.
                              child:
                                  NotificationListener<
                                    ScrollMetricsNotification
                                  >(
                                    onNotification: (_) {
                                      scheduleScrollMetricsChanged();
                                      return false;
                                    },
                                    child: buildChatTranscript(
                                      cacheExtent:
                                          const ScrollCacheExtent.pixels(400),
                                      uuid: _uuid,
                                      flyInKey: _flyInKey,
                                      pinnedUiKey: _pinnedUiKey,
                                      messenger: widget.messengerMode
                                          ? (
                                              reactionAt: (i) =>
                                                  ChatReactionService.instance
                                                      .peek(
                                                        _messengerChatKey,
                                                        _reactionKeyAt(i),
                                                      ),
                                              agentReactionAt: _agentReactionAt,
                                              react: (i, emoji, feedback) =>
                                                  unawaited(
                                                    _toggleReaction(
                                                      _reactionKeyAt(i),
                                                      emoji,
                                                      feedbackText: feedback,
                                                    ),
                                                  ),
                                              reply: _replyToMessage,
                                            )
                                          : null,
                                      padding: listPadding,
                                      expandedInputWidth: expandedInputWidth,
                                      showHostTyping: showHostTyping,
                                    ),
                                  ),
                            ),
                          ),
                        )
                      : SizedBox.expand(
                          // Dead centre of the screen. Not offset upwards by
                          // a guess (-0.3), and not centred in what is left
                          // above the composer either: the mark belongs in
                          // the middle of the window, which is where the eye
                          // looks for it.
                          child: Align(
                            alignment: Alignment.center,
                            // The bare mark (assets/logo.svg), not the app
                            // icon: Icon-512.png is an opaque rounded plate
                            // since CHAT-241, and a srcIn tint turns the
                            // whole plate into one grey square. The alpha
                            // lives in the tint colour instead of an Opacity
                            // widget: Opacity pushes an offscreen save layer
                            // on every paint. On an empty chat this
                            // watermark is the only thing on screen while
                            // the keyboard animates.
                            child: RepaintBoundary(
                              child: SvgPicture.asset(
                                'assets/logo.svg',
                                width: 180,
                                height: 180,
                                colorFilter: ColorFilter.mode(
                                  theme.colorScheme.onSurface.withValues(
                                    alpha: 0.08,
                                  ),
                                  BlendMode.srcIn,
                                ),
                              ),
                            ),
                          ),
                        ),
                  // "N new": jumps to the first unread row (bead
                  // chuk_chat-f5wd).
                  if (unreadPillCount > 0) buildUnreadPill(),
                  // The band from the composer's top down to the screen
                  // edge: the transcript scrolls behind it and is not seen
                  // there, so the composer, the chips above it and the
                  // disclaimer line stay clear of message text.
                  if (hasMessages ||
                      showHostTyping ||
                      widget.transcriptFooter != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: composerTop + ComposerBottomBand.fadeHeight,
                      child: ComposerBottomBand(color: bg),
                    ),
                  // Scroll-to-bottom button (centered above input). It
                  // listens on its own: showing it must not rebuild the
                  // screen in the middle of a scroll (ChatScrollMixin).
                  if (hasMessages)
                    Positioned(
                      bottom: composerReservedSpace + 12,
                      left: 0,
                      right: 0,
                      child: ChatScrollToBottomButton(
                        visible: scrollToBottomVisible,
                        onTap: () => scrollChatToBottom(force: true),
                      ),
                    ),
                  // The call pill, centred just above the composer
                  // (CHAT-299). Only there while this chat's call runs.
                  if (voiceDock != null)
                    Positioned(
                      key: const ValueKey<String>('mobile-voice-dock'),
                      top: MediaQuery.paddingOf(context).top + 8,
                      left: 0,
                      right: 0,
                      bottom: composerTop + _kVoiceDockGap,
                      child: VoiceCallDockSlot(chatId: activeChatId),
                    ),
                  Positioned(
                    left: effectiveHorizontalPadding,
                    right: effectiveHorizontalPadding,
                    bottom: effectiveHorizontalPadding,
                    // SafeArea OUTSIDE MeasureSize: opening the keyboard drives
                    // MediaQuery.padding.bottom to 0, so with SafeArea inside
                    // the measured height changed on every keyboard-animation
                    // frame, and each change ran setState over the whole chat
                    // screen. That is what made the composer lag behind the
                    // keyboard instead of rising with it.
                    child: SafeArea(
                      top: false,
                      child: MeasureSize(
                        onChange: onComposerHeightChanged,
                        child: Center(
                          child: SizedBox(
                            width: expandedInputWidth,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // AGENTS: mode bar, then the composer or the
                                // card that takes its seat.
                                ?widget.composerAbove,
                                widget.composerSeat ??
                                    buildSharedQuestionSeat(
                                      padding: const EdgeInsets.fromLTRB(
                                        8,
                                        0,
                                        8,
                                        8,
                                      ),
                                    ) ??
                                    _buildComposer(
                                      theme: theme,
                                      iconFg: iconFg,
                                    ),
                                // Gone while the keyboard is up: with half
                                // the screen taken by keys, the line is one
                                // more thing between the field and the
                                // conversation, and it has already been read.
                                //
                                // The focus decides, not the view insets: by
                                // the time the composer is built, a parent
                                // has already taken the keyboard out of the
                                // insets, so reading them here always said
                                // "no keyboard".
                                // Isolated in its own ListenableBuilder so
                                // focus changes and MediaQuery viewInsets
                                // only rebuild this footer, never the whole
                                // chat screen or message list.
                                ListenableBuilder(
                                  listenable: composerFocusNode,
                                  builder: (BuildContext footerCtx, _) {
                                    if (composerFocusNode.hasFocus ||
                                        MediaQuery.viewInsetsOf(footerCtx)
                                                .bottom >=
                                            80) {
                                      return const SizedBox.shrink();
                                    }
                                    return ChatDisclaimerFooter(
                                      showStats:
                                          !widget.messengerMode &&
                                          messages.isNotEmpty,
                                      chatId: activeChatId,
                                      modelId: selectedModelId,
                                      providerSlug: selectedProviderSlug,
                                      textColor: iconFg,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Loading indicator when switching chats
          if (_isLoadingChat)
            Positioned.fill(
              child: Container(
                color: bg.withValues(alpha: 0.7),
                child: Center(
                  child: CircularProgressIndicator(
                    color: accent,
                    strokeWidth: 3,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The composer: one rounded box, two rows.
  ///
  /// Row one is the text, row two the actions — the same shape the desktop
  /// composer has, so the two platforms stop looking like different apps.
  /// The mode control shows only its icon here; the words live in its menu,
  /// where there is room for them.
  ///
  /// Height is driven by the number of text lines and nothing else. An
  /// earlier version of this box measured itself through SafeArea, so every
  /// keyboard-animation frame re-measured and rebuilt the whole screen and
  /// the composer lagged behind the keyboard. SafeArea stays outside the
  /// MeasureSize at the call site — do not move it back in.
  Widget _buildComposer({required ThemeData theme, required Color iconFg}) {
    final Color accent = theme.colorScheme.primary;
    final bool hasAttachments = _fileHandler.hasAttachments;
    // The Agents thread never turns send into a red stop: working is said by
    // the typing line in the thread, and a send while it works is queued.
    // That is the original app's composer.
    final bool showStopAction =
        !widget.messengerMode && (_isCurrentChatStreaming || commonIsSending);
    final bool hasTypedText = composerController.text.trim().isNotEmpty;
    final bool isRecording = _audioHandler.isMicActive;

    final Color borderColor = isRecording
        ? Colors.red.withValues(alpha: 0.4)
        : iconFg.withValues(alpha: 0.25);

    return ChatComposerFrame(
      key: _composerFrameKey,
      borderColor: borderColor,
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Everything above the action row keeps clear of the pinned
              // target, as on the desktop.
              Padding(
                padding: EdgeInsets.only(
                  // Wider while the voice target stands beside stop.
                  right: sendTargetInset(busy: showStopAction),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: ComposerSendButton.chatHeight,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (hasAttachments)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6, right: 6),
                          child: AttachmentPreviewBar(
                            files: _fileHandler.attachedFiles,
                            onRemove: removeComposerAttachment,
                          ),
                        ),
                      if (messageActionsHandler.isEditing)
                        ComposerNotice(
                          icon: Icons.edit,
                          label: 'Editing message',
                          actionLabel: 'Cancel',
                          onAction: cancelEditMessage,
                        ),
                      // Messenger mode: the message the next send quotes, on the same
                      // one-line notice as an edit or a queued message.
                      if (widget.messengerMode)
                        if (_replyDrafts[_messengerChatKey] case final reply?)
                          ComposerNotice(
                            icon: Icons.reply_rounded,
                            label:
                                'Reply to ${reply.author}: '
                                '"${reply.text.replaceAll(RegExp(r'\s+'), ' ').trim()}"',
                            actionLabel: AppLocalizations.of(context)!.cancel,
                            onAction: () => setState(
                              () => _replyDrafts.remove(_messengerChatKey),
                            ),
                          ),
                      // The `/` and `@` menu, while a trigger is open.
                      ComposerTriggerMenu(controller: composerTrigger),
                      // "Continue generating" after a transient failure.
                      buildSharedContinueDock(),
                      // The queue dock: messages sent while the reply runs.
                      buildQueueDock(),

                      // ── Row one: what you are saying ──
                      //
                      // The waveform is drawn over the text field, not in place of it:
                      // the field keeps its slot in the layout, so the composer is
                      // exactly as tall while recording as it is at rest and the thread
                      // does not jump the moment the microphone opens.
                      ComposerInputRow(
                        isRecording: isRecording,
                        audioLevels: _audioHandler.audioLevels,
                        levelsListenable: _audioHandler.levelsListenable,
                        accentColor: theme.colorScheme.primary,
                        timeColor: theme.colorScheme.onSurface.withValues(
                          alpha: 0.7,
                        ),
                        child: buildKeyboardListener(
                          focusNode: _rawKeyboardListenerFocusNode,
                          controller: composerController,
                          onSend: () {
                            // A hardware Enter picks from the open menu.
                            if (composerTrigger.isOpen &&
                                composerTrigger.visible.isNotEmpty) {
                              composerTrigger.pick(
                                composerTrigger.visible[composerTrigger
                                    .highlight],
                              );
                              return;
                            }
                            unawaited(
                              sendOrSubmitEdit(
                                alternate:
                                    HardwareKeyboard
                                        .instance
                                        .isControlPressed ||
                                    HardwareKeyboard.instance.isMetaPressed,
                              ),
                            );
                          },
                          child: KeyedSubtree(
                            key: TourKeyRegistry.instance.anchorFor(
                              TourSlots.chatInput,
                            ),
                            // Hidden composer scrollbar (reads as clutter); the field grows
                            // to ~8 lines before it scrolls.
                            child: ScrollConfiguration(
                              behavior: ScrollConfiguration.of(context)
                                  .copyWith(scrollbars: false),
                              child: Semantics(
                                identifier: 'message_input',
                                child: TextField(
                                  controller: composerController,
                                  focusNode: composerFocusNode,
                                  // No focus while the sidebar covers the chat. Set here,
                                  // not on the node: TextField writes this value back to
                                  // its node on every rebuild.
                                  canRequestFocus: !widget.isSidebarExpanded,
                                  selectionControls:
                                      ComposerSelectionControls.instance,
                                  autofocus: false,
                                  keyboardType: TextInputType.multiline,
                                  textInputAction: TextInputAction.newline,
                                  scrollController: composerScrollController,
                                  style: TextStyle(
                                    color: theme.colorScheme.onSurface,
                                    fontSize: composerFontSize(),
                                    height: 1.35,
                                  ),
                                  minLines: 1,
                                  maxLines: 8,
                                  decoration: InputDecoration(
                                    hintText: messageActionsHandler.isEditing
                                        ? AppLocalizations.of(context)!
                                              .editYourMessage
                                        : AppLocalizations.of(context)!
                                              .askMeAnything,
                                    hintStyle: TextStyle(
                                      color: theme.colorScheme.onSurface
                                          .withValues(alpha: 0.5),
                                      fontSize: composerFontSize(),
                                    ),
                                    filled: false,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    contentPadding: const EdgeInsets.only(
                                      left: 8,
                                      top: 6,
                                      bottom: 6,
                                      right: 6,
                                    ),
                                    isDense: true,
                                  ),
                                  cursorColor: accent,
                                  cursorWidth: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 4),

              // ── Row two: what you can do about it ──
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Rebuilds when model capabilities load, so the attach menu
                  // reflects image support live on cold start without a second tap.
                  ValueListenableBuilder<int>(
                    valueListenable: ModelCapabilitiesService.revision,
                    builder: (context, _, _) => Builder(
                      builder: (anchorContext) => buildTinyIconButton(
                        icon: Icons.add_rounded,
                        iconSize: 22,
                        buttonSize: ComposerMetrics.targetSize,
                        // Round, so the tap ink is a circle and not a square
                        // patch behind a round icon.
                        cornerRadius: ComposerMetrics.targetSize / 2,
                        onTap: () => _handleAddAttachmentTap(anchorContext),
                        isActive: hasAttachments,
                        color: iconFg,
                      ),
                    ),
                  ),
                  const SizedBox(width: ComposerMetrics.targetGap),
                  buildSharedModelControl(
                    height: ComposerMetrics.targetSize,
                    showLabel: false,
                    menuAbove: _composerFrameKey,
                  ),
                  if (_workspacesEnabled && selectedWorkspaceId != null) ...[
                    const SizedBox(width: ComposerMetrics.targetGap),
                    Flexible(child: _buildWorkspaceChip(iconFg)),
                  ],
                  const Spacer(),
                  if (isRecording) ...[
                    buildTinyIconButton(
                      icon: Icons.stop_rounded,
                      iconSize: 20,
                      buttonSize: ComposerMetrics.targetSize,
                      cornerRadius: ComposerMetrics.targetSize / 2,
                      onTap: handleMicTap,
                      isActive: true,
                      color: Colors.red,
                      semanticsId: 'mic_button',
                    ),
                  ] else if (!hasTypedText && !showStopAction) ...[
                    buildTinyIconButton(
                      icon: Icons.mic,
                      iconSize: 20,
                      buttonSize: ComposerMetrics.targetSize,
                      cornerRadius: ComposerMetrics.targetSize / 2,
                      onTap: handleMicTap,
                      isActive: false,
                      color: iconFg,
                      semanticsId: 'mic_button',
                    ),
                  ] else if (_showFullscreenButton && !showStopAction) ...[
                    // Takes the microphone's slot: the microphone only shows with
                    // an empty field and this only with a long one, so the two
                    // never want the place at the same time. Out here instead of
                    // inside the field, the typed text keeps the full width.
                    buildTinyIconButton(
                      icon: Icons.open_in_full_rounded,
                      iconSize: 18,
                      buttonSize: ComposerMetrics.targetSize,
                      cornerRadius: ComposerMetrics.targetSize / 2,
                      onTap: _openFullscreenEditor,
                      isActive: false,
                      color: iconFg,
                      semanticsId: 'fullscreen_composer_button',
                    ),
                  ],
                ],
              ),
            ],
          ),
          buildSendButton(
            hasAttachments: hasAttachments,
            busy: showStopAction,
            onStop: _cancelCurrentOperation,
            semanticsId: 'send_button',
          ),
        ],
      ),
    );
  }
}

/// Forwards window metric changes (the keyboard sliding in or out) without
/// making the chat state itself a [WidgetsBindingObserver].
class _MetricsObserver with WidgetsBindingObserver {
  _MetricsObserver(this._onChange);

  final VoidCallback _onChange;

  @override
  void didChangeMetrics() => _onChange();
}
