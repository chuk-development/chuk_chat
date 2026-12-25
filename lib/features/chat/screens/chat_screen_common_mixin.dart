// lib/features/chat/screens/chat_screen_common_mixin.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_names.dart';
import 'package:chuk_chat/features/chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/features/chat/controllers/chat_debug_snapshot.dart';
import 'package:chuk_chat/features/chat/controllers/chat_message_edit_mixin.dart';
import 'package:chuk_chat/features/chat/composer/audio_recording_handler.dart';
import 'package:chuk_chat/features/chat/composer/file_attachment_handler.dart';
import 'package:chuk_chat/features/chat/messages/row_extent_cache.dart';
import 'package:chuk_chat/features/chat/messages/transcript_row_memo.dart';
import 'package:chuk_chat/features/chat/services/chat_reference_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/composer/composer_draft_store.dart';
import 'package:chuk_chat/features/chat/composer/composer_trigger.dart';
import 'package:chuk_chat/features/chat/composer/composer_draft_carry.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/features/chat/messages/unread_rows.dart';
import 'package:chuk_chat/features/chat/controllers/chat_turn_rows.dart';
import 'package:chuk_chat/features/chat/controllers/turn_prompt.dart';
import 'package:chuk_chat/features/chat/composer/chat_export.dart';
import 'package:chuk_chat/features/chat/composer/composer_trigger_sources.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/features/chat/controllers/chat_model_selection_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_scroll_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/controllers/manual_compaction.dart';
import 'package:chuk_chat/features/chat/streaming/turn_continuation.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_modes.dart'
    show AgentsQuestionRequest;
import 'package:chuk_chat/features/chat/services/chat_compaction.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_queue.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_availability.dart';
import 'package:chuk_chat/features/model_selection/services/model_capabilities_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/app/bootstrap/tour_key_registry.dart';
import 'package:chuk_chat/features/voice/services/tts_audio_service.dart';
import 'package:chuk_chat/features/voice/voice_transcript_migration.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/features/chat/composer/chat_question_seat.dart';
import 'package:chuk_chat/features/chat/composer/continue_dock.dart';

/// Shared behavior and reusable composer/turn builders for both
/// `ChukChatUIDesktop` and `ChukChatUIMobile`.
mixin ChatScreenCommonMixin<T extends ChatScreen>
    on
        State<T>,
        ChatScrollMixin<T>,
        ChatModelSelectionMixin<T>,
        ChatMessageEditMixin<T>
    implements ChatDebugSnapshot {
  FollowUpQueue get commonFollowUpQueue;
  bool get commonIsStreaming;

  /// Per-chat send-in-flight flag, backed by the ChatRuntime for the
  /// currently visible chat. Reads return false for chats with no runtime
  /// yet (no send ever attempted). Writes are no-ops when there is no
  /// active chat (the caller has nowhere to record state).
  ///
  /// Per-chat semantics are required for multi-chat parallel sends: a
  /// send in chat A must not block a send in chat B.
  bool get commonIsSending {
    final cid = activeChatId;
    if (cid == null) return false;
    return ChatRuntimeRegistry.instance.lookup(cid)?.isSending.value ?? false;
  }

  set commonIsSending(bool value) {
    final cid = activeChatId;
    if (cid == null) return;
    ChatRuntimeRegistry.instance.get(cid).isSending.value = value;
  }

  final Set<String> commonSkippedQuestionIds = {};
  Future<String?> commonResolveSystemPrompt();
  Workspace? commonResolveWorkspace(String chatId);
  void commonStoreCompaction(String chatId, CompactionOutcome outcome);
  Future<void> commonSendVoiceOrSynthetic(String text);

  /// Goes on with the interrupted answer at [aiIndex]. [automatic]: no one
  /// asked for it (an Agents turn that goes on by itself): it moves neither
  /// the scroll position nor the focus, and shows no snack bar.
  Future<void> commonContinueGenerationAt(
    int aiIndex, {
    bool automatic = false,
  });
  void commonOnQuestionSkipped();
  String? voiceChatId;

  void newChat();
  FileAttachmentHandler get fileHandler;
  AudioRecordingHandler get audioHandler;
  ChatApiService get chatApiService;
  Future<String?> transcriptionToken();
  bool get reportMissingSession => false;
  Future<void> queueVoiceRecording(String path, int? durationMs);
  String? selectedWorkspaceId;
  String? systemPrompt;
  late final MessageRenderCache messageRenderCache = MessageRenderCache(
    shared: widget.isAgentsChat,
  );
  final TranscriptRowMemo rowMemo = TranscriptRowMemo();
  final RowExtentCache rowExtents = RowExtentCache();

  /// Height of row [i]: measured, else estimated. Rows past the messages
  /// (host typing, the transcript footer) count as one short row.
  double rowExtentOf(int i) {
    if (i < 0 || i >= messages.length) return 48;
    final Map<String, String> row = messages[i];
    return rowExtents.extentOr(
      row[ChatUiHelpers.kUiKeyField],
      estimateChatRowExtent(row),
    );
  }

  /// What the `/` and `@` menu lists for this chat.
  ComposerTriggerSource buildTriggerSource() {
    final AppLocalizations l = chatStrings;
    return buildComposerTriggerSource(
      l: l,
      chatId: activeChatId,
      messages: messages,
      workspaceId: selectedWorkspaceId,
      onCompact: widget.isAgentsChat || messages.isEmpty
          ? null
          : () => unawaited(compactChatNow()),
      onModel: openModelScreen,
      onNewChat: widget.isAgentsChat ? null : newChat,
      onExport: messages.isEmpty
          ? null
          : () => unawaited(
              copyChatAsMarkdown(
                context,
                List<Map<String, String>>.of(messages),
                doneLabel: l.copiedToClipboard,
              ),
            ),
      onReferenceChat: (String chatId) async {
        final AttachedFile? file = await ChatReferenceService.loadAttachment(
          chatId,
        );
        if (file != null && mounted) fileHandler.addReadyFile(file);
      },
      onSelectWorkspace: workspacesEnabled
          ? (String id) => setState(() => selectedWorkspaceId = id)
          : null,
    );
  }

  /// The composer draft per chat, kept on disk (composer_draft_store.dart).
  /// Not in the Agents messenger: its threads carry their own prefill.
  final ComposerDraftAutosave draftAutosave = ComposerDraftAutosave();
  bool get draftsOn => !widget.isAgentsChat;

  /// Puts the stored draft of [chatId] into an empty composer once the
  /// chat is on screen.
  Future<void> restoreDraft(String? chatId) async {
    if (!draftsOn) return;
    draftAutosave.enter(chatId);
    final String? draft = await ComposerDraftStore.load(chatId);
    if (draft == null || draft.isEmpty || !mounted) return;
    if (ComposerDraftStore.chatKey(widget.selectedChatId) !=
        ComposerDraftStore.chatKey(chatId)) {
      return;
    }
    if (composerController.text.isNotEmpty) return;
    composerController.restoreText(draft);
  }

  /// The draft of the screen this one replaced in the same frame (a
  /// split-screen window crossed the phone breakpoint), see
  /// [ComposerDraftCarry].
  void takeCarriedDraft() {
    final TextEditingValue? draft = ComposerDraftCarry.take(
      widget.selectedChatId,
    );
    if (draft == null) return;
    // After the first frame: the composer's listeners read inherited
    // widgets, which initState must not do.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && composerController.text.isEmpty) {
        composerController.value = draft;
      }
    });
  }

  @override
  void deactivate() {
    // The screen that may replace this one in this frame takes it.
    ComposerDraftCarry.stash(
      activeChatId ?? widget.selectedChatId,
      composerController.value,
    );
    super.deactivate();
  }

  /// Returns the current messages list for debug export.
  @override
  List<Map<String, String>> get debugMessages =>
      messages.map((m) => Map<String, String>.from(m)).toList();

  /// Current model id used for outgoing requests. Debug only.
  @override
  String get debugModelId => selectedModelId;

  /// Current provider slug used for outgoing requests. Debug only.
  @override
  String? get debugProviderSlug => selectedProviderSlug;

  /// Current workspace id, if any. Debug only.
  @override
  String? get debugWorkspaceId => selectedWorkspaceId;

  /// Effort actually sent with each request — shown in the debug export,
  /// where "true/false" hid which of the two modes was running.
  @override
  String get debugReasoningEffort => reasoningEffort;

  /// Current active chat id. Debug only.
  @override
  String? get debugActiveChatId => activeChatId;

  /// The open ask_user question of a plain chat: the last answer asked it,
  /// no turn runs, and the reader did not skip it. Agents threads bring
  /// their own card ([ChatScreen.composerSeat]).
  AgentsQuestionRequest? commonOpenChatQuestion() {
    if (widget.isAgentsChat || messages.isEmpty) return null;
    if (composerBusy) return null;
    if (messageActionsHandler.isEditing) return null;
    final int index = messages.length - 1;
    final String sender = messages[index]['sender'] ?? '';
    if (sender != 'ai' && sender != 'assistant') return null;
    final MessageRenderData data = messageRenderCache.build(
      messages: messages,
      index: index,
      isStreaming: false,
    );
    final ToolCall? call = lastCompletedAskUser(
      data.toolCalls,
      data.contentBlocks,
    );
    if (call == null || commonSkippedQuestionIds.contains(call.id)) return null;
    return askUserRequestFor(call);
  }

  final GlobalKey firstUnreadKey = GlobalKey(debugLabel: 'first unread row');

  /// The [ChatScreen.unreadSince] whose first new row was on screen.
  DateTime? _unreadSeenFor;

  bool get _unreadActive =>
      widget.unreadSince != null && _unreadSeenFor != widget.unreadSince;

  int get firstUnreadMessageIndex =>
      _unreadActive ? firstUnreadRowIndex(messages, widget.unreadSince) : -1;

  int get unreadPillCount =>
      _unreadActive ? unreadRowCount(messages, widget.unreadSince) : 0;

  void markUnreadSeen() {
    if (!mounted) return;
    setState(() => _unreadSeenFor = widget.unreadSince);
    widget.onUnreadSeen?.call();
  }

  AppLocalizations get chatStrings =>
      AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

  /// The names of the Sidekick whose chat this is; null in every other chat.
  Future<String?> _dictationNames() =>
      SidekickNames.instance.promptFor(activeChatId);

  Future<void> handleMicTap() async {
    // The level meter listens to `audioHandler.levelsListenable` and
    // repaints alone; the screen rebuilds only on start and stop (CHAT-246).
    final change = await audioHandler.toggleRecording(
      accessToken: SupabaseService.auth.currentSession?.accessToken,
      prompt: _dictationNames,
    );
    if (!mounted) return;
    setState(() {});

    if (change == AudioRecordingChange.failed) {
      showSnackBar(chatStrings.micAccessFailed);
    }
  }

  Future<void> handleAudioSend() async {
    if (!audioHandler.isMicActive || audioHandler.isTranscribingAudio) {
      return;
    }
    final l = chatStrings;

    bool sessionLookupFailed = false;
    final result = await audioHandler.stopAndTranscribe(
      apiService: chatApiService,
      prompt: _dictationNames,
      getAccessToken: () async {
        final token = await transcriptionToken();
        sessionLookupFailed = token == null;
        return token;
      },
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );

    if (!mounted || result == null) return;

    if (!result.success) {
      // Offline or the transcription could not connect: the recording is
      // on disk. It waits in the outbox and is transcribed and sent later.
      final String? saved = result.savedPath;
      if (result.queueable && saved != null) {
        await queueVoiceRecording(saved, result.durationMs);
        return;
      }
      if (sessionLookupFailed && reportMissingSession) {
        showSnackBar(l.sessionExpired);
      } else if (!sessionLookupFailed) {
        showSnackBar(result.error ?? l.transcriptionFailed);
      }
      return;
    }

    final text = result.text;
    if (text != null && text.isNotEmpty) {
      composerController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );

      // If auto-send is enabled, send the message immediately.
      // Do NOT set _isSendingMessage here — sendMessage() guards on that flag
      // at its top and would bail before doing any work. sendMessage() sets
      // the flag itself once it passes the guard.
      // Route through sendOrSubmitEdit so a transcription produced while
      // editing replaces the edited message (and truncates below) instead of
      // being appended as a brand-new message at the end.
      if (widget.autoSendVoiceTranscription) {
        await sendOrSubmitEdit();
      } else {
        // Otherwise, focus the text field so user can review before sending
        composerFocusNode.requestFocus();
      }
    }
  }

  Future<void> loadSystemPrompt() async {
    try {
      final loaded = await UserPreferencesService.loadSystemPromptForMount(
        reuseCached: widget.isAgentsChat,
      );
      if (!mounted) return;
      setState(() {
        systemPrompt = loaded;
      });
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading system prompt: $e');
      }
    }
  }

  /// Evaluate both IDs before any async work. A late preference lookup
  /// must not pick up a different chat's workspace or artifacts.
  Future<String?> resolveChatPrompt({
    String? overridePrompt,
    required String? workspaceId,
  }) => resolveTurnPrompt(
    chatId: activeChatId ?? ChatStorageService.selectedChatId,
    workspaceId: workspaceId,
    overridePrompt: overridePrompt,
    cachedPrompt: systemPrompt,
    onLoaded: (value) => systemPrompt = value,
  );

  /// Rollback may outlive this screen. Save the original edit silently
  /// on navigation, but never overwrite a newer edit in the same chat.
  Future<void> rollbackEdit(
    EditTarget target,
    DiscardedTurns discarded, {
    bool isOffline = false,
  }) async {
    final snapshot = messages
        .map(Map<String, String>.from)
        .toList(growable: false);
    await discarded.rollback();
    final id = target.chatId;
    if (id == null || (mounted && activeChatId == id)) return;
    await persistenceHandler.persistChat(
      messages: snapshot,
      chatId: id,
      waitForCompletion: true,
      silent: true,
      isOffline: isOffline,
    );
  }

  // ── Shared listenables ────────────────────────────────────────────────

  late final Listenable _sharedContinueDockListenable = Listenable.merge(
    <Listenable>[composerController, commonFollowUpQueue],
  );

  // ── Shared UI builders ────────────────────────────────────────────────

  /// Shared mode/model selector pill used by both desktop and mobile composers.
  Widget buildSharedModelControl({
    required double height,
    bool showLabel = true,
    ValueChanged<double?>? onDropdownLift,
    GlobalKey? menuAbove,
  }) {
    if (widget.isAgentsChat) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: ModelCapabilitiesService.revision,
      builder: (context, _, _) => KeyedSubtree(
        key: TourKeyRegistry.instance.anchorFor(TourSlots.modelDropdown),
        child: ChatModeSelector(
          mode: chatMode,
          showLabel: showLabel,
          height: height,
          onDropdownLift: onDropdownLift,
          menuAbove: menuAbove,
          // A retired id is shown as the model that serves it now.
          selectedModelId: menuModelId(selectedModelId),
          modelLabel:
              selectedModelName ??
              (selectedModelId.isEmpty ? null : selectedModelId),
          customModelId: switch (customModelId) {
            final String id => menuModelId(id),
            null => null,
          },
          standardDetail: standardDetail,
          pickedModels: pickedModels,
          otherModels: otherModels,
          reasoningEffort: ChatModeService.sanitizeReasoningForModel(
            reasoningEffort,
            modelId: selectedModelId,
            providerSlug: selectedProviderSlug ?? '',
          ),
          reasoningLevels: ChatModeService.reasoningLevelsForModel(
            modelId: selectedModelId,
            providerSlug: switch (selectedProviderSlug) {
              final String slug when slug.isNotEmpty => slug,
              _ => ChatModeService.defaultConfig(chatMode).providerSlug,
            },
          ),
          onReasoningEffortChanged: setReasoningEffort,
          onModeChanged: setChatMode,
          onModelSelected: applyModelSelection,
          onModelWithEffort: (id, effort) =>
              applyModelSelection(id, effort: effort),
          onOpenModelScreen: openModelScreen,
        ),
      ),
    );
  }

  /// Shared Continue dock above the composer.
  Widget buildSharedContinueDock({double trailingInset = 0}) {
    return ListenableBuilder(
      listenable: _sharedContinueDockListenable,
      builder: (BuildContext context, _) => ContinueDock(
        trailingInset: trailingInset,
        visible: TurnContinuation.eligible(
          messages: messages,
          busy: composerBusy,
          hasDraft: composerController.text.trim().isNotEmpty,
          hasAttachments: composerAttachedFiles.isNotEmpty,
          hasQueued: commonFollowUpQueue.items.isNotEmpty,
          agentsThread: ChatOrigin.isAgentsThread(activeChatId),
        ),
        onContinue: () => commonContinueGenerationAt(messages.length - 1),
      ),
    );
  }

  /// Shared ask_user question card in the composer's seat, or null.
  Widget? buildSharedQuestionSeat({
    bool dense = false,
    EdgeInsetsGeometry? padding,
  }) {
    final AgentsQuestionRequest? request = commonOpenChatQuestion();
    if (request == null) return null;
    final Widget card = ChatQuestionSeat(
      request: request,
      dense: dense,
      onAnswer: (String text) {
        unawaited(commonSendVoiceOrSynthetic(text));
      },
      onSkip: () {
        setState(() => commonSkippedQuestionIds.add(request.questionId));
        commonOnQuestionSkipped();
      },
    );
    if (padding != null) {
      return Padding(padding: padding, child: card);
    }
    return card;
  }

  // ── Interactive turn callbacks ────────────────────────────────────────

  ValueChanged<String>? askUserCallbackForMessage(
    int index,
    MessageRenderData data,
  ) {
    if (data.isUser ||
        data.isStreamingMessage ||
        commonIsStreaming ||
        commonIsSending) {
      return null;
    }
    if (index != messages.length - 1) return null;
    if (!ChatUiHelpers.hasCompletedTool(data, 'ask_user')) return null;
    if (commonOpenChatQuestion() != null) return null;

    return (String answer) {
      composerController.text = answer;
      unawaited(sendMessage());
    };
  }

  void sendOpenUiMessage(String text) {
    if (text.trim().isEmpty) return;
    if (composerBusy) {
      final l10n = AppLocalizations.of(context);
      if (l10n != null) showSnackBar(l10n.openUiPleaseWait);
      return;
    }
    unawaited(commonSendVoiceOrSynthetic(text));
  }

  ValueChanged<String>? connectMcpCallbackForMessage(
    int index,
    MessageRenderData data,
  ) {
    if (data.isUser ||
        data.isStreamingMessage ||
        commonIsStreaming ||
        commonIsSending) {
      return null;
    }
    if (index != messages.length - 1) return null;
    if (!ChatUiHelpers.hasCompletedTool(data, 'request_mcp_server')) {
      return null;
    }

    return (String id) {
      final name = catalogueEntryById(id)?.name ?? 'the';
      composerController.text =
          'Connected the $name server — its tools are now available. '
          'Continue with what I asked.';
      unawaited(sendMessage());
    };
  }

  // ── TTS & voice history ───────────────────────────────────────────────

  void onSpeechPlaybackChanged() {
    if (mounted) setState(() {});
  }

  Future<void> speakMessage(String text) async {
    try {
      await TtsAudioService.speak(text);
    } on Object catch (error, stack) {
      logUserError(error, stack, 'read aloud');
      if (mounted) {
        showSnackBar(
          errorMessageFor(
            context,
            error,
            what: 'The message was not read aloud.',
          ),
        );
      }
    }
  }

  void migrateLegacyVoiceHistory(String chatId) {
    unawaited(
      Future<void>(() async {
        if (!mounted || activeChatId != chatId) return;
        final migrated = await VoiceTranscriptMigration.shared.migrate(chatId);
        if (!mounted || activeChatId != chatId || migrated == null) {
          return;
        }
        setState(() {
          final ids = {for (final row in messages) row['messageId']};
          for (final message in migrated.messages) {
            final id = message.messageId;
            if (id == null || !id.startsWith('voice:') || !ids.add(id)) {
              continue;
            }
            messages.add(ChatUiHelpers.messageToRawMap(message));
          }
        });
      }),
    );
  }

  /// Inserts or replaces (by `messageId`) the one row a finished voice call
  /// leaves in [chatId] (docs/VOICE_CALL_LAYER.md) and persists the chat.
  /// False when [chatId] is not the chat on screen.
  bool upsertVoiceCallRow(String chatId, Map<String, String> row) {
    if (!mounted || activeChatId != chatId) return false;
    final String? id = row['messageId'];
    final int existing = id == null
        ? -1
        : messages.indexWhere((r) => r['messageId'] == id);
    setState(() {
      if (existing < 0) {
        messages.add(row);
      } else {
        messages[existing] = {...messages[existing], ...row};
      }
    });
    if (voiceChatId == chatId) voiceChatId = null;
    if (existing < 0) scrollChatToBottom(force: true);
    unawaited(persistChat());
    return true;
  }

  // ── Manual compaction ─────────────────────────────────────────────────

  Future<void> compactChatNow() async {
    final AppLocalizations l = chatStrings;
    final String? chatId = activeChatId;
    if (chatId == null || messages.isEmpty) return;
    if (commonIsSending || commonIsStreaming) {
      showSnackBar(l.composerCompactBusy);
      return;
    }
    showSnackBar(l.composerCompactRunning);
    final String? provider = await ensureProviderSlugForCurrentModel();
    final String? systemPrompt = await commonResolveSystemPrompt();
    if (!mounted || activeChatId != chatId) return;
    final Workspace? workspace = commonResolveWorkspace(chatId);
    final CompactionOutcome outcome = await runManualCompaction(
      ManualCompactionRequest(
        messages: messages,
        chatId: chatId,
        modelId: selectedModelId,
        providerSlug: provider ?? 'openai',
        baseSystemPrompt: systemPrompt,
        workspace: workspace,
        toolCallingEnabled: widget.toolCallingEnabled,
        discoveryMode: widget.toolDiscoveryMode,
        skipIdentity: workspace != null && !workspace.memoryEnabled,
        includeRecentImages: widget.includeRecentImagesInHistory,
        includeAllImages: widget.includeAllImagesInHistory,
        includeReasoning: widget.includeReasoningInHistory,
        includeToolResults: widget.includeToolResultsInHistory,
      ),
    );
    if (!mounted) return;
    if (outcome.compacted) commonStoreCompaction(chatId, outcome);
    showSnackBar(switch (outcome.status) {
      CompactionStatus.compacted => l.composerCompactDone,
      CompactionStatus.notNeeded =>
        outcome.reason == 'busy'
            ? l.composerCompactBusy
            : l.composerCompactNothing,
      CompactionStatus.failed => l.composerCompactFailed,
    });
  }
}
