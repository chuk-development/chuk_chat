import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/office/chat/office_chat_panel.dart';
import 'package:chuk_chat/app/bootstrap/tour_key_registry.dart';
import 'package:chuk_chat/app/shell/shortcut_registry.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';
import 'package:chuk_chat/core/network/client_request_ids.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/core/network/retry_backoff.dart';
import 'package:chuk_chat/core/platform/desktop_drop_stub.dart'
    if (dart.library.io) 'package:desktop_drop/desktop_drop.dart';
import 'package:chuk_chat/core/platform/shift_key_tracker.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_transport.dart';
import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/chat/composer/attachment_preview_bar.dart';
import 'package:chuk_chat/features/chat/composer/audio_recording_handler.dart';
import 'package:chuk_chat/features/chat/composer/chat_reference_picker.dart';
import 'package:chuk_chat/features/chat/composer/composer_bottom_band.dart';
import 'package:chuk_chat/features/chat/composer/composer_draft_store.dart';
import 'package:chuk_chat/features/chat/composer/composer_menu.dart';
import 'package:chuk_chat/features/chat/composer/composer_recording.dart';
import 'package:chuk_chat/features/chat/composer/composer_trigger_menu.dart';
import 'package:chuk_chat/features/chat/composer/desktop_clipboard_handler.dart';
import 'package:chuk_chat/features/chat/composer/dictation_tracker.dart';
import 'package:chuk_chat/features/chat/composer/file_attachment_handler.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_dispatcher.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_queue.dart';
import 'package:chuk_chat/features/chat/composer/message_composition_service.dart';
import 'package:chuk_chat/features/chat/controllers/chat_message_edit_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_model_selection_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_persistence_handler.dart';
import 'package:chuk_chat/features/chat/controllers/chat_scroll_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/chat_turn_rows.dart';
import 'package:chuk_chat/features/chat/controllers/model_provider_resolution_mixin.dart';
import 'package:chuk_chat/features/chat/controllers/regen_variant_seed.dart';
import 'package:chuk_chat/features/chat/controllers/restore_transcript.dart';
import 'package:chuk_chat/features/chat/controllers/turn_prompt.dart';
import 'package:chuk_chat/features/chat/messages/chat_turn_rail.dart';
import 'package:chuk_chat/shared/widgets/scroll_fallback_listener.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart'
    show StreamErrorCodes;
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/offline/chat_outbox_mixin.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_bridge.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_coordinator.dart';
import 'package:chuk_chat/features/chat/offline/offline_send_executor.dart';
import 'package:chuk_chat/features/chat/offline/outbox_screen_turn.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen_common_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen_overlays.dart';
import 'package:chuk_chat/features/chat/screens/chat_session_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_transcript_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/services/chat_api_service.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction_runner.dart';
import 'package:chuk_chat/features/chat/services/chat_history_builder.dart';
import 'package:chuk_chat/features/chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/features/chat/services/chat_turn_stats.dart';
import 'package:chuk_chat/features/chat/services/round_content_block_service.dart';
import 'package:chuk_chat/features/chat/services/title_generation_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';
import 'package:chuk_chat/features/chat/streaming/desktop_answer.dart';
import 'package:chuk_chat/features/chat/streaming/desktop_turn.dart';
import 'package:chuk_chat/features/chat/streaming/stream_window_guard.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager.dart';
import 'package:chuk_chat/features/chat/streaming/turn_continuation.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:chuk_chat/features/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/model_selection/services/model_capabilities_service.dart';
import 'package:chuk_chat/features/payments/screens/pricing_page.dart';
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';
import 'package:chuk_chat/features/settings/widgets/shortcuts_dialog.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/tools/services/tool_image_result_service.dart';
import 'package:chuk_chat/features/tools/services/tool_result_cache_registry.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_dock.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/features/workspaces/widgets/workspace_panel.dart';
import 'package:chuk_chat/features/workspaces/widgets/workspace_selection_dropdown.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/layout/measure_size.dart';
import 'package:chuk_chat/shared/text/selection_copy_area.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

part 'desktop_send_logic.dart';

class ChukChatUIDesktop extends ChatScreen {
  final bool isCompactMode;
  final String? workspaceId;
  final VoidCallback? onExitProject;

  /// Opens the model section of the new settings modal. When set, the
  /// composer's "More models" uses it instead of pushing the standalone model
  /// screen, so both paths land in the same redesigned settings surface.
  final Future<void> Function()? onOpenModelSettings;

  /// The Agents thread hosts this screen (agents_thread_view). The look is
  /// chuk_chat's either way. On, the thread keeps its behaviour: the
  /// transcript opens at its bottom, Up in an empty composer edits the last
  /// own message, a thread switch drops the draft, and the screen measures
  /// its pane instead of the window.
  final bool agentsThread;

  /// What stands in the message rail's column besides the rail, from the
  /// top and the bottom of this screen: the folded sidebar's icons and its
  /// settings gear, which the root draws over this screen's left edge. The
  /// rail is centred in the part of the column they leave free. Zero when
  /// nothing stands there (the sidebar is open, or another pane).
  final double railColumnTop;
  final double railColumnBottom;

  @override
  bool get isAgentsChat => agentsThread;

  const ChukChatUIDesktop({
    super.key,
    required super.onToggleSidebar,
    required super.selectedChatId,
    required super.onChatIdChanged,
    required super.isSidebarExpanded,
    required this.isCompactMode,
    required super.showReasoningTokens,
    required super.showModelInfo,
    required super.showTps,
    this.workspaceId,
    this.onExitProject,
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
    super.autoSendVoiceTranscription,
    this.onOpenModelSettings,
    this.agentsThread = false,
    super.agentsTitle,
    super.topInset,
    this.railColumnTop = 0,
    this.railColumnBottom = 0,
    super.transcriptFooter,
    super.hostRunActive,
    super.composerAbove,
    super.composerSeat,
    super.unreadSince,
    super.onUnreadSeen,
  });

  @override
  State<ChukChatUIDesktop> createState() => ChukChatUIDesktopState();
}

class ChukChatUIDesktopState extends State<ChukChatUIDesktop>
    with
        ChatScrollMixin,
        ModelProviderResolutionMixin,
        ChatModelSelectionMixin,
        ChatMessageEditMixin,
        OutboxScreenTurnMixin,
        RegenVariantSeedMixin<ChukChatUIDesktop>,
        ChatScreenCommonMixin<ChukChatUIDesktop>,
        ChatTranscriptMixin<ChukChatUIDesktop>,
        ChatOutboxMixin<ChukChatUIDesktop>,
        ChatSessionMixin<ChukChatUIDesktop> {
  void _onComposerDraftChanged() {
    if (draftsOn) draftAutosave.typed(activeChatId, composerController.text);
  }

  // --- Outbox on screen (docs/OFFLINE_SEND.md) ---

  @override
  bool outboxTurnRunningFor(String chatId) =>
      commonIsSending ||
      _isStreaming ||
      OfflineSendExecutor.isTurnRunning(chatId);

  late ChatApiService _chatApiService;
  @override
  late final FocusNode composerFocusNode;
  late final VoidCallback _unbindPreviewDraft;
  double? _modelMenuLift;

  void _setModelMenuLift(double? lift) {
    if (mounted) setState(() => _modelMenuLift = lift);
  }

  /// Focus of the message-list selection region. Held here so a pointer down on
  /// the message list can hand the focus to the selection instead of leaving it
  /// on the composer.
  final FocusNode _messageSelectionFocusNode = FocusNode(
    debugLabel: 'chat-message-selection',
  );

  /// UI key of the message that was just sent, so its list item plays the
  /// fly-up entrance once. Transient, never persisted.
  String? _flyInKey;

  late final AudioRecordingHandler _audioHandler;

  /// Test hook: the recorder, so a benchmark can feed it levels
  /// (`test/bench/mic_level_rebuild_bench.dart`).
  @visibleForTesting
  AudioRecordingHandler get debugAudioHandler => _audioHandler;

  /// Desktop hands focus back to the composer after an attachment goes.
  @override
  void onComposerAttachmentRemoved() {
    Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
  }

  // The real send/submit live in desktop_send_logic.dart as extension methods,
  // which cannot implement an abstract mixin member. Forward to them.
  @override
  Future<void> sendMessage() => _sendMessage();

  @override
  Future<void> submitEditedMessage(
    int index,
    String newText, {
    bool removeFollowingAssistant = true,
    bool clearMessagesBelow = false,
    List<AttachedFile>? attachedFilesOverride,
    bool isRegenerate = false,
    bool applyDictation = false,
  }) => _submitEditedMessage(
    index,
    newText,
    removeFollowingAssistant: removeFollowingAssistant,
    clearMessagesBelow: clearMessagesBelow,
    attachedFilesOverride: attachedFilesOverride,
    isRegenerate: isRegenerate,
    applyDictation: applyDictation,
  );

  int _sendOperationCounter = 0;
  int? _activeSendOperationId;
  int? _cancelledSendOperationId;

  /// Add a file, a chat reference, or open a page alongside the conversation.
  Future<void> _handleAddTap(BuildContext anchorContext) async {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final Color iconFg = Theme.of(context).resolvedIconColor;
    final openBrowser = WebPreviewScope.maybeOf(context)?.openBrowser;
    final String? choice = await showAnchoredComposerMenu<String>(
      anchorContext: anchorContext,
      items: <PopupMenuEntry<String>>[
        composerMenuRow<String>(
          value: 'files',
          iconFg: iconFg,
          icon: Icons.attach_file,
          label: l.files,
        ),
        composerMenuRow<String>(
          value: 'chat',
          iconFg: iconFg,
          icon: Icons.chat_bubble_outline,
          label: l.chatReferenceAction,
        ),
        if (openBrowser != null)
          composerMenuRow<String>(
            value: 'browser',
            iconFg: iconFg,
            icon: Icons.language,
            label: Localizations.localeOf(context).languageCode == 'de'
                ? 'Webvorschau'
                : 'Web preview',
          ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'browser') {
      openBrowser?.call();
      return;
    }
    if (choice == 'files') {
      _fileHandler.modelSupportsImageInput = modelSupportsImageInput;
      unawaited(_fileHandler.uploadFiles());
      return;
    }
    final AttachedFile? file = await pickChatReference(
      context,
      currentChatId: activeChatId,
    );
    if (file != null && mounted) {
      setState(() => _fileHandler.addReadyFile(file));
    }
  }

  @override
  FileAttachmentHandler get fileHandler => _fileHandler;
  @override
  AudioRecordingHandler get audioHandler => _audioHandler;
  @override
  ChatApiService get chatApiService => _chatApiService;
  @override
  bool get commonIsStreaming => _isStreaming;
  @override
  Future<String?> commonResolveSystemPrompt() => _resolveSystemPromptForSend();
  @override
  Workspace? commonResolveWorkspace(String chatId) =>
      _resolveWorkspaceForCurrentChat();
  @override
  void commonStoreCompaction(String chatId, CompactionOutcome outcome) =>
      _storeCompaction(chatId, outcome);
  @override
  Future<void> commonSendVoiceOrSynthetic(String text) =>
      _sendMessage(voiceText: text);
  @override
  Future<void> commonContinueGenerationAt(
    int aiIndex, {
    bool automatic = false,
  }) => _continueGenerationAt(aiIndex, automatic: automatic);
  @override
  void commonOnQuestionSkipped() => composerFocusNode.requestFocus();

  /// Two Esc presses within 500 ms stop the running reply.
  final DoubleEscapeDetector _escapeStop = DoubleEscapeDetector();

  @override
  bool get deferFollowUp => _isStreaming || _activeSendOperationId != null;

  @override
  bool get composerBusy =>
      _isStreaming || commonIsSending || _activeSendOperationId != null;

  bool _isLoadingChat = false; // Loading indicator for chat switching
  final StreamingManager _streamingManager = StreamingManager();

  // Computed property - checks if CURRENT chat is streaming
  bool get _isStreaming =>
      activeChatId != null && _streamingManager.isStreaming(activeChatId!);

  Timer? _autoSaveTimer;

  late final FileAttachmentHandler _fileHandler;

  final Uuid _uuid = Uuid();
  late final DesktopClipboardHandler _clipboardHandler;
  bool get _isLinuxDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  static const double _kMaxChatContentWidth = 760.0;
  static const double _kSearchBarContentHeight = 135.0;
  static const double _kAttachmentBarHeight = 40.0;
  static const double _kAttachmentBarMarginBottom =
      8.0; // Margin between attachment bar and search bar
  static const double _kQueuedBannerHeight =
      40.0; // One queue-dock row (36 px row + 4 px gap)
  static const double _kHorizontalPaddingLarge = 16.0;
  static const double _kHorizontalPaddingSmall = 8.0;
  static const double _kMessageListBottomLift = 40.0;

  /// The gap between the composer and the call pill above it (CHAT-299).
  static const double _kVoiceDockGap = 12.0;

  Widget _buildComposerContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) => _clipboardHandler.buildComposerContextMenu(context, editableTextState);

  Widget _buildMessageContextMenu(
    BuildContext context,
    SelectableRegionState selectableRegionState,
  ) =>
      _clipboardHandler.buildMessageContextMenu(context, selectableRegionState);

  @override
  void initState() {
    super.initState();
    initShiftKeyTracker();
    _audioHandler = AudioRecordingHandler();
    _unbindPreviewDraft = PreviewActions.bindDraft((id, reference, {selector}) {
      if (!mounted ||
          (activeChatId ?? widget.selectedChatId ?? '') != id ||
          !TickerMode.valuesOf(context).enabled) {
        return false;
      }
      if (selector != null) {
        composerController.appendElementReference(reference, selector);
      } else {
        final draft = composerController.text;
        final next = draft.isEmpty ? reference : '$draft\n$reference';
        composerController.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
      }
      composerFocusNode.requestFocus();
      return true;
    });
    composerFocusNode = FocusNode(
      onKeyEvent: (node, event) {
        // The `/` and `@` menu takes the arrows, Tab, Enter and Esc first.
        if (composerTrigger.handleKey(event)) return KeyEventResult.handled;
        if (event is! KeyDownEvent) return KeyEventResult.ignored;

        // Note: Cmd+V / Ctrl+V is NOT intercepted here. It's handled via an
        // `Actions` override of `PasteTextIntent` wrapped around the TextField
        // below. That routes through Flutter's normal text-input pipeline, so
        // external text-insertion tools (macOS dictation, WhisperFlow, etc.)
        // keep working whether they simulate Cmd+V or use NSTextInputClient
        // directly.

        // Ctrl+/ (Cmd+/): the shortcut list.
        if (AppShortcuts.matches(AppShortcuts.showShortcuts, event)) {
          unawaited(showShortcutsDialog(context));
          return KeyEventResult.handled;
        }

        // Escape: cancel editing mode
        if (AppShortcuts.matches(AppShortcuts.cancelEdit, event) &&
            messageActionsHandler.isEditing) {
          cancelEditMessage();
          return KeyEventResult.handled;
        }

        // Esc twice within 500 ms stops the running reply.
        if (event.logicalKey == LogicalKeyboardKey.escape && composerBusy) {
          if (_escapeStop.press()) unawaited(_cancelCurrentOperation());
          return KeyEventResult.handled;
        }

        // Up in an empty composer edits the last own message (the Agents
        // desktop, docs/DESIGN.md §14.7).
        if (widget.agentsThread &&
            AppShortcuts.matches(AppShortcuts.editLast, event) &&
            composerController.text.isEmpty &&
            !messageActionsHandler.isEditing &&
            !_isStreaming) {
          final int last = messages.lastIndexWhere(
            (Map<String, String> m) => (m['sender'] ?? '') == 'user',
          );
          if (last >= 0) {
            editMessageAt(last);
            return KeyEventResult.handled;
          }
        }

        if (event.logicalKey != LogicalKeyboardKey.enter) {
          return KeyEventResult.ignored;
        }

        // Shift+Enter: insert newline manually
        if (isShiftKeyPressed) {
          final text = composerController.text;
          final sel = composerController.selection;
          final newText = text.replaceRange(sel.start, sel.end, '\n');
          composerController.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: sel.start + 1),
          );
          return KeyEventResult.handled;
        }

        // Bare Enter: send message (or submit edit), consume to prevent newline.
        // Route through sendOrSubmitEdit so an edit keeps its (possibly
        // modified) attachment set instead of dropping the user's changes.
        // While a reply runs, Enter queues or steers (the "While busy"
        // setting) and Ctrl/Cmd+Enter does the other.
        final bool alternate =
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed;
        unawaited(sendOrSubmitEdit(alternate: alternate));
        return KeyEventResult.handled;
      },
    );
    _fileHandler = FileAttachmentHandler()
      ..isAgentsThread = (() => ChatOrigin.isAgentsThread(activeChatId))
      ..onError = showSnackBar
      ..onUpdate = () {
        if (mounted) setState(() {});
      }
      ..onScrollToBottom = () => scrollChatToBottom(force: true);
    _chatApiService = ChatApiService(
      onUploadStatusUpdate: _fileHandler.handleFileUploadUpdate,
    );
    _fileHandler.initialize(_chatApiService);
    _clipboardHandler = DesktopClipboardHandler(
      onProcessFilePaths: _fileHandler.processFilePaths,
    );
    bindChatSession(
      (text, onStarted) =>
          _sendMessage(voiceText: text, onVoiceTurnStarted: onStarted),
    );
    selectedWorkspaceId = widget.workspaceId;
    _loadChatById(widget.selectedChatId);
    takeCarriedDraft();
    // The draft survives an app kill (composer_draft_store.dart).
    composerController.addListener(_onComposerDraftChanged);
    unawaited(restoreDraft(widget.selectedChatId));
    unawaited(_clipboardHandler.cleanupOldPasteTempDirectories());

    // Defer network-dependent loading to after first frame for faster startup
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
      unawaited(
        Future<void>.delayed(Duration.zero, () async {
          if (!mounted) return;
          await loadSavedModelPreference();
        }),
      );
      unawaited(
        Future<void>.delayed(Duration.zero, () async {
          if (!mounted) return;
          await loadSystemPrompt();
        }),
      );
    });

    listenForModelSelection();
    // Provider changes from the model screen: ChatModelSelectionMixin.
  }

  @override
  void didUpdateWidget(covariant ChukChatUIDesktop oldWidget) {
    // RENAMED WIDGET TYPE
    super.didUpdateWidget(oldWidget);

    // Sync workspace ID from parent if it changes
    if (widget.workspaceId != oldWidget.workspaceId) {
      setState(() {
        selectedWorkspaceId = widget.workspaceId;
      });
    }

    // ID-BASED: Only react when the actual chat ID changes
    if (widget.selectedChatId != oldWidget.selectedChatId) {
      if (!shouldSwitchChat()) return;
      if (widget.agentsThread) _resetThreadTransientState();
      // A follow-up typed in the chat being left stays parked under it and
      // goes out from there (FollowUpDispatcher), never into the next chat.
      followUps.leaveChat(activeChatId);
      FollowUpDispatcher.instance.kick();
      // The desktop composer keeps its text across a switch, so its draft
      // moves with it to the chat now on screen.
      if (draftsOn) {
        unawaited(draftAutosave.flush());
        unawaited(ComposerDraftStore.clear(activeChatId));
      }
      _loadChatById(widget.selectedChatId);
      if (draftsOn) {
        draftAutosave.enter(widget.selectedChatId);
        draftAutosave.typed(widget.selectedChatId, composerController.text);
        if (composerController.text.isEmpty) {
          unawaited(restoreDraft(widget.selectedChatId));
        }
      }
      if (widget.agentsThread) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => takeAgentsPrefill(),
        );
      }
      // Trigger rebuild to reflect new chat's streaming status
      // _isStreaming getter will automatically check the new activeChatId
      setState(() {});
    }
  }

  /// Agents only: the state that belongs to the thread being left, dropped
  /// on a thread switch. The Agents screen is no longer remounted per thread
  /// (the original app remounted, which dropped all of this), so a draft, an
  /// open edit, attachments or a queued follow-up would otherwise carry over
  /// into the next agent's thread. Upstream's chat keeps its behaviour.
  void _resetThreadTransientState() {
    messageActionsHandler.cancelEdit();
    composerController.clear();
    // List-only: restored attachments still belong to the saved message, and
    // the original app dropped fresh ones on remount without deleting them.
    _fileHandler.attachedFiles.clear();
    restoredAttachmentIds.clear();
    _flyInKey = null;
  }

  @override
  void dispose() {
    // CRITICAL: Clear loading lock if we're disposed while loading
    // This prevents the flag from getting stuck
    if (_isLoadingChat) {
      ChatStorageService.isLoadingChat = false;
    }
    // Don't cancel streams - they continue in background
    // _streamingManager handles all streams globally
    _autoSaveTimer?.cancel();
    _audioHandler.onLevelsChanged = null;
    composerController.removeListener(_onComposerDraftChanged);
    _unbindPreviewDraft();

    _messageSelectionFocusNode.dispose();
    unawaited(_audioHandler.dispose());

    super.dispose();
  }

  void _loadChatById(String? chatId) {
    // The regenerate seed belongs to the chat we are leaving. If that chat's
    // turn is still running it keeps going in the background, so hand the seed
    // over instead of dropping it — otherwise the background completion cannot
    // fold and the previous answer is lost from the pager.
    stashVariantSeedForBackground();

    // BACKGROUND STREAMING: If current chat is streaming, snapshot messages
    // to StreamingManager before switching away. This allows the stream to
    // continue in background and persist correctly when complete.
    if (!_isLoadingChat &&
        activeChatId != null &&
        (_streamingManager.isStreaming(activeChatId!) ||
            _isSendingForChat(activeChatId!))) {
      final messagesCopy = messages
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      _streamingManager.setBackgroundMessages(
        activeChatId!,
        messagesCopy,
        modelId: selectedModelId,
        provider: selectedProviderSlug,
      );
      if (kDebugMode) {
        debugPrint(
          '│ 📦 [LOAD-CHAT-DESKTOP] Snapshotted ${messagesCopy.length} messages for background stream: $activeChatId',
        );
      }
    }

    // CRITICAL: Update activeChatId SYNCHRONOUSLY before any async work
    // This ensures didUpdateWidget always sees the correct value when comparing
    // chatIdToSave with activeChatId for persist logic
    activeChatId = chatId;
    // If we are returning to a chat whose regenerate was still running in the
    // background, re-arm its seed so the now-foreground final answer folds
    // through the normal path.
    restoreVariantSeedForChat(chatId);
    if (chatId != null) openChatSession(chatId);
    messageRenderCache.clear();
    rowExtents.clear();
    rowMemo.clear();

    // The sidebar lock must also cover a cached apply, but only an actual
    // fetch shows the loading spinner.
    ChatStorageService.isLoadingChat = true;
    final timer = Stopwatch()..start();
    var lazy = false;
    void recordTiming({int mapMs = 0, int? fetchMs}) {
      unawaited(
        DiagnosticsLogService.timing(
          'chat_ui',
          'load_chat_ui',
          timer.elapsedMilliseconds,
          data: {
            'messages': messages.length,
            'lazy_loaded': lazy,
            'lazy_load_ms': fetchMs ?? (lazy ? timer.elapsedMilliseconds : 0),
            'map_ms': mapMs,
          },
        ),
      );
    }

    unawaited(
      chatLoader.select(
        chatId,
        onCached: (chat) => _applyLoadedChat(chat, chat.id),
        onLoading: () => setState(() {
          lazy = true;
          _isLoadingChat = true;
        }),
        onEmpty: () {
          messages.clear();
          rowMemo.clear();
          _fileHandler.attachedFiles.clear();
          messageActionsHandler.cancelEdit();
          activeChatId = null;
          _finishChatLoad();
          recordTiming();
        },
        onFetched: (chat, current) async {
          final fetchMs = timer.elapsedMilliseconds;
          final rows = <Map<String, String>>[];
          for (var i = 0; i < chat.messages.length; i++) {
            rows.add(ChatUiHelpers.messageToRawMap(chat.messages[i]));
            if (i > 0 && i % 40 == 0) {
              await Future<void>.delayed(Duration.zero);
              if (!current() || activeChatId != chat.id) return;
            }
          }
          if (!current() || activeChatId != chat.id) return;
          final mapMs = timer.elapsedMilliseconds - fetchMs;
          _restoreRows(chat.id, rows);
          _finishChatLoad();
          unawaited(restoreParkedFollowUps(chat.id));
          recordTiming(mapMs: mapMs, fetchMs: fetchMs);
        },
      ),
    );
  }

  // Keep the entire cached path synchronous, including the follow-up restore.
  void _applyLoadedChat(StoredChat storedChat, String chatId) {
    _restoreRows(
      chatId,
      storedChat.messages.map(ChatUiHelpers.messageToRawMap).toList(),
    );
    _finishChatLoad();
    unawaited(restoreParkedFollowUps(chatId));
  }

  void _restoreRows(String chatId, List<Map<String, String>> rows) {
    migrateLegacyVoiceHistory(chatId);
    final recovered = restoreTranscript(
      rows,
      streams: _streamingManager,
      chatId: chatId,
      turnRunning: _streamingManager.isStreaming(chatId),
    );
    rowMemo.clear();
    messages
      ..clear()
      ..addAll(rows);
    if (recovered) _persistChatWithId(chatId);
  }

  void _finishChatLoad() {
    ChatStorageService.isLoadingChat = false;
    _stopAudioRecordingForNavigation();
    setState(() {
      _isLoadingChat = false;
      commonIsSending = _isStreaming;
      showScrollToBottom = false;
    });
    scrollChatToBottom(animate: false, force: true);
    Future.delayed(Duration.zero, () {
      if (mounted) composerFocusNode.requestFocus();
    });
  }

  @override
  void newChat() {
    chatLoader.cancel();
    // Until the fetch completes the list still belongs to the previous chat.
    final loading = _isLoadingChat;
    if (loading) {
      ChatStorageService.isLoadingChat = false;
      _isLoadingChat = false;
    }
    // Preserve the seed for a still-running turn on the chat we are leaving so
    // its background completion can still fold (mirrors _loadChatById).
    stashVariantSeedForBackground();
    WorkspaceStorageService.selectedWorkspaceId = null;

    // Capture current chat data for background persistence
    final chatIdToSave = activeChatId;
    final messagesToSave = !loading && messages.isNotEmpty
        ? messages.map((m) => Map<String, dynamic>.from(m)).toList()
        : null;

    // BACKGROUND STREAMING: If current chat is streaming, snapshot messages
    // to StreamingManager so the stream can persist correctly when complete.
    final bool oldChatTurnRunning =
        chatIdToSave != null &&
        (_streamingManager.isStreaming(chatIdToSave) ||
            _isSendingForChat(chatIdToSave));
    if (chatIdToSave != null && oldChatTurnRunning) {
      if (messagesToSave != null) {
        _streamingManager.setBackgroundMessages(
          chatIdToSave,
          messagesToSave,
          modelId: selectedModelId,
          provider: selectedProviderSlug,
        );
        if (kDebugMode) {
          debugPrint(
            '[NEW-CHAT] Snapshotted ${messagesToSave.length} messages for background stream: $chatIdToSave',
          );
        }
      }
    }

    // Stop any active recording when starting new chat
    _stopAudioRecordingForNavigation();
    // Clear UI immediately for instant response
    setState(() {
      messages.clear();
      rowMemo.clear();
      activeChatId = null;
      _fileHandler.attachedFiles.clear();
      messageActionsHandler.cancelEdit();
    });

    // Notify parent that we're now on a new chat (null ID)
    widget.onChatIdChanged(null);
    scrollChatToBottom(force: true);
    Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());

    savePreviousChat(
      chatIdToSave,
      messagesToSave?.map(Map<String, String>.from).toList(),
      turnRunning: oldChatTurnRunning,
    );
  }

  Workspace? _resolveWorkspaceForCurrentChat() {
    final chatId = activeChatId ?? ChatStorageService.selectedChatId;
    if (chatId != null) {
      return WorkspaceStorageService.getWorkspaceForChat(chatId);
    }
    return null;
  }

  Future<String?> _resolveSystemPromptForSend() {
    final workspace = _resolveWorkspaceForCurrentChat();
    return resolveChatPrompt(
      overridePrompt: workspace != null && workspace.hasCustomPrompt
          ? workspace.customSystemPrompt
          : null,
      workspaceId: selectedWorkspaceId,
    );
  }

  // State for drag and drop
  bool _isDraggingFiles = false;

  void _stopAudioRecordingForNavigation() {
    if (!_audioHandler.isMicActive) return;
    unawaited(_audioHandler.stopRecording());
  }

  @override
  Future<String?> transcriptionToken() async =>
      SupabaseService.auth.currentSession?.accessToken;

  @override
  bool get reportMissingSession => true;

  /// Continues an interrupted assistant row without adding a synthetic user
  /// bubble. The partial answer stays in history and seeds the new stream.
  Future<void> _continueGenerationAt(
    int aiIndex, {
    bool automatic = false,
  }) async {
    if (_isStreaming || commonIsSending) {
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

    final priorContentBlocks = request.priorContentBlocksJson == null
        ? null
        : ChatUiHelpers.decodeContentBlocks(
            request.priorContentBlocksJson!,
            <String, List<ContentBlock>?>{},
          );

    await _sendMessage(
      continuationIndex: request.messageIndex,
      continuationHistoryMessages: request.historyMessages,
      continuePriorText: request.priorText,
      continuePriorContentBlocks: priorContentBlocks,
      modelIdOverride: request.modelId,
      providerOverride: request.provider,
      automatic: automatic,
    );
  }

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
      _streamingManager.getBackgroundMessages(chatId),
      index,
    );
    if (rows == null) return false;
    setState(() {
      messages
        ..clear()
        ..addAll(rows);
      messageRenderCache.clear();
      rowMemo.clear();
    });
    return true;
  }

  @override
  String? get variantActiveChatId => activeChatId;

  Widget _wrapWithSmartPasteActions(Widget child) {
    if (kIsWeb) return child;
    return Actions(
      actions: <Type, Action<Intent>>{
        PasteTextIntent: CallbackAction<PasteTextIntent>(
          onInvoke: (PasteTextIntent intent) {
            _fileHandler.modelSupportsImageInput = modelSupportsImageInput;
            unawaited(_clipboardHandler.handleSmartPaste(composerController));
            return null;
          },
        ),
      },
      child: child,
    );
  }

  // In-memory cache for resolved Base64 images (storage path -> data URL)

  /// [commit] false: a checkpoint inside a running turn, saved on this
  /// device only. See [ChatPersistenceHandler.persistChat].
  @override
  Future<void> persistChat({
    bool waitForCompletion = false,
    bool commit = true,
  }) async {
    if (messages.isEmpty) return;
    await persistenceHandler.persistChat(
      messages: messages.map((m) => Map<String, String>.from(m)).toList(),
      chatId: activeChatId,
      waitForCompletion: waitForCompletion,
      commit: commit,
    );
  }

  void _persistChatWithId(String chatId, {bool commit = true}) {
    if (messages.isEmpty) return;
    unawaited(
      persistenceHandler.persistChat(
        messages: messages.map((m) => Map<String, String>.from(m)).toList(),
        chatId: chatId,
        commit: commit,
      ),
    );
  }

  /// Persist specific messages to a specific chat (for background streaming)
  /// Used when user has switched away from a streaming chat
  void _persistChatWithIdAndMessages(
    String chatId,
    List<Map<String, dynamic>> messages, {
    bool commit = true,
  }) {
    if (messages.isEmpty) return;
    unawaited(
      persistenceHandler.persistChat(
        messages: messages.map((m) => Map<String, String>.from(m)).toList(),
        chatId: chatId,
        silent: true,
        commit: commit,
      ),
    );
  }

  /// The turn rail's row keys (wide windows).
  final ChatTurnRailController _turnRail = ChatTurnRailController();

  /// The message list: the bottom-anchored transcript
  /// ([ChatScrollMixin.buildAnchoredTranscript]), which opens a chat at its
  /// bottom without laying out the rows above.
  /// AGENTS: whether the transcript ends in the run's typing dots: the
  /// thread's run is in flight ([ChukChatUIDesktop.hostRunActive]) and no
  /// answer row of this screen is being written right now (that row draws
  /// its own dots under its text).
  Widget _buildMessageList({
    required double expandedInputWidth,
    required double horizontalPadding,
    required double bottomPadding,
  }) => buildChatTranscript(
    expandedInputWidth: expandedInputWidth,
    padding: EdgeInsets.only(
      left: horizontalPadding,
      right: horizontalPadding,
      top: 10 + widget.topInset,
      bottom: bottomPadding,
    ),
    cacheExtent: ScrollCacheExtent.pixels(_isLinuxDesktop ? 360 : 600),
    uuid: _uuid,
    flyInKey: _flyInKey,
    rail: _turnRail,
    showHostTyping: showsHostTyping,
  );

  @override
  Widget build(BuildContext context) {
    // The Agents desktop thread sits in the centre pane of three (docs/
    // DESIGN.md §14.1), so it measures the pane, not the window. Upstream's
    // chat keeps measuring the window exactly as before.
    if (!widget.agentsThread) {
      final Size window = MediaQuery.sizeOf(context);
      // The chat's Office page opens beside it (docs/OFFICE.md).
      return OfficeChatHostBinding(
        chatId: activeChatId ?? widget.selectedChatId,
        child: _buildScreen(context, window.width, window.height),
      );
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) =>
          _buildScreen(context, box.maxWidth, box.maxHeight),
    );
  }

  Widget _buildScreen(
    BuildContext context,
    double screenWidth,
    double screenHeight,
  ) {
    final Color iconFg = Theme.of(context).resolvedIconColor;

    final double effectiveHorizontalPadding = widget.isCompactMode
        ? _kHorizontalPaddingSmall
        : _kHorizontalPaddingLarge;
    final double maxPossibleChatContentWidth = math.max(
      0.0,
      screenWidth - (effectiveHorizontalPadding * 2),
    );
    final double constrainedChatContentWidth = math.min(
      _kMaxChatContentWidth,
      maxPossibleChatContentWidth,
    );

    // Define the smaller width for the centered state
    final double centeredInputWidth =
        constrainedChatContentWidth * (widget.isCompactMode ? 0.95 : 0.8);
    // Define the full width for the bottom-aligned state
    final double expandedInputWidth = constrainedChatContentWidth;

    // Calculate the total height of the input area (search bar + attachment bar + padding)
    double inputAreaVisualHeight = _kSearchBarContentHeight;
    if (_fileHandler.attachedFiles.isNotEmpty) {
      inputAreaVisualHeight +=
          _kAttachmentBarHeight + _kAttachmentBarMarginBottom;
    }
    // Each queued message adds a dock row above the text field.
    inputAreaVisualHeight += _kQueuedBannerHeight * followUps.queue.length;
    // Reserve the composer's real measured height when available (it grows as
    // the text field wraps to multiple lines); fall back to the constant-based
    // estimate for the first frame before MeasureSize reports. The composer is
    // offset `effectiveHorizontalPadding` from the bottom edge, plus a small
    // gap above so the last message isn't flush against the input box.
    final double inputAreaEstimate =
        inputAreaVisualHeight + (2 * effectiveHorizontalPadding);
    double inputAreaTotalHeight = composerHeight > 0
        ? composerHeight + effectiveHorizontalPadding + 8
        : inputAreaEstimate;
    // The call pill over the chat (CHAT-299): the transcript makes room for
    // it, so the last message can scroll clear of it.
    final bool voiceDockShown = voiceDock?.shown ?? false;
    final double voiceDockSpace = voiceDockShown
        ? VoiceCallDock.height + _kVoiceDockGap
        : 0;

    // Determine if the chat is currently empty (the chat history, not the
    // text input). A transcript footer (the takeover card) is content too:
    // the list shows it and the composer docks at the bottom.
    final bool isChatEmpty =
        messages.isEmpty && widget.transcriptFooter == null;
    // On desktop, it centers when empty.
    final bool showInputAreaCentered = isChatEmpty && !voiceDockShown;

    final composerBottom =
        (_modelMenuLift ?? 0) +
        (showInputAreaCentered
            ? (screenHeight / 2 - inputAreaVisualHeight / 2)
            : effectiveHorizontalPadding);

    // Determine the target width for the input area
    final double targetInputWidth = showInputAreaCentered
        ? centeredInputWidth
        : expandedInputWidth;

    // Check if we're in workspace mode
    final bool isProjectMode = widget.workspaceId != null;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Row(
        children: [
          // Main chat area
          Expanded(
            child: DropTarget(
              onDragDone: (detail) {
                final List<String> filePaths = detail.files
                    .map((file) => file.path)
                    .where((path) => path.isNotEmpty)
                    .toList();
                if (filePaths.isNotEmpty) {
                  _fileHandler.modelSupportsImageInput =
                      modelSupportsImageInput;
                  _fileHandler.handleDroppedFiles(filePaths);
                }
              },
              onDragEntered: (detail) {
                setState(() {
                  _isDraggingFiles = true;
                });
              },
              onDragExited: (detail) {
                setState(() {
                  _isDraggingFiles = false;
                });
              },
              child: Builder(
                builder: (context) {
                  final Color accent = Theme.of(context).colorScheme.primary;
                  final Color bg = Theme.of(context).scaffoldBackgroundColor;
                  // The composer's height is reserved as list *padding*, not by
                  // shortening the viewport. Ending the viewport above the
                  // composer cut the last line in half against a hard edge —
                  // the strip of background between the clipped text and the
                  // composer's rounded top. With a full-height viewport the
                  // content scrolls behind the composer and disappears under
                  // its rounded corners, and the padding still lets every
                  // message scroll clear of it.
                  final double messageListBottomPadding =
                      inputAreaTotalHeight +
                      voiceDockSpace +
                      _kMessageListBottomLift;

                  final pane = Stack(
                    children: [
                      // Visual feedback when dragging files
                      if (_isDraggingFiles)
                        Positioned.fill(
                          child: Container(
                            color: accent.withValues(alpha: 0.1),
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 32,
                                  vertical: 24,
                                ),
                                decoration: BoxDecoration(
                                  color: bg,
                                  borderRadius: BorderRadius.circular(16),
                                  // Border only: no coloured glow.
                                  border: Border.all(color: accent, width: 2),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AppIcon(
                                      Icons.cloud_upload,
                                      color: accent,
                                      size: 32,
                                    ),
                                    const SizedBox(width: 16),
                                    Text(
                                      'Drop files here to upload',
                                      style: TextStyle(
                                        color: iconFg,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Loading indicator when switching chats
                      if (_isLoadingChat)
                        Positioned.fill(
                          key: const ValueKey<String>(
                            'desktop-chat-loading-overlay',
                          ),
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
                      if (!isChatEmpty)
                        Positioned(
                          key: const ValueKey<String>(
                            'desktop-chat-message-list',
                          ),
                          top: 0,
                          bottom: 0,
                          left: 0,
                          right: 0,
                          // The scrollbar sits at the full-width (window) edge,
                          // while the message column stays centered inside it.
                          // ScrollConfiguration(scrollbars: false) kills the
                          // ListView's own bar so only this edge one shows.
                          child: Scrollbar(
                            controller: scrollController,
                            thumbVisibility: false,
                            thickness: 6,
                            radius: const Radius.circular(8),
                            child: ScrollConfiguration(
                              behavior: ScrollConfiguration.of(context)
                                  .copyWith(scrollbars: false),
                              // Span the full chat pane width so mouse-wheel
                              // and trackpad scrolling work in the wide side
                              // margins too (when both sidebars are closed);
                              // the message column stays centered at
                              // expandedInputWidth via symmetric padding.
                              child: SelectionCopyArea(
                                focusNode: _messageSelectionFocusNode,
                                contextMenuBuilder: _buildMessageContextMenu,
                                // Listener (not GestureDetector) so this does
                                // not enter the gesture arena. A competing tap
                                // recognizer here would beat SelectionArea's
                                // double-tap recognizer and break
                                // double-click-to-select-word.
                                child: Listener(
                                  behavior: HitTestBehavior.translucent,
                                  onPointerDown: (_) {
                                    // Move the focus to the selection region
                                    // itself, so Flutter's own Ctrl+C path
                                    // targets the messages instead of the
                                    // composer. Plain `unfocus()` left the
                                    // focus nowhere, which is exactly what
                                    // broke copying. SelectionCopyArea copies
                                    // even without focus — this is the second
                                    // layer, not the only one.
                                    _messageSelectionFocusNode.requestFocus();
                                  },
                                  // Re-evaluate the scroll-to-bottom button
                                  // when layout metrics change without a
                                  // user scroll (e.g. maxScrollExtent shrinks
                                  // after a streaming message finalises).
                                  // Plain scroll listener doesn't fire in
                                  // that case and the button can get stuck.
                                  child:
                                      NotificationListener<
                                        ScrollMetricsNotification
                                      >(
                                        onNotification: (_) {
                                          scheduleScrollMetricsChanged();
                                          return false;
                                        },
                                        child: LayoutBuilder(
                                          builder:
                                              (
                                                BuildContext context,
                                                BoxConstraints listBox,
                                              ) {
                                                final double
                                                sideMargin = math.max(
                                                  0.0,
                                                  (listBox.maxWidth -
                                                          expandedInputWidth) /
                                                      2,
                                                );
                                                return _buildMessageList(
                                                  expandedInputWidth:
                                                      expandedInputWidth,
                                                  horizontalPadding:
                                                      effectiveHorizontalPadding +
                                                      sideMargin,
                                                  bottomPadding:
                                                      messageListBottomPadding,
                                                );
                                              },
                                        ),
                                      ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // The message minimap on the left edge, after T3
                      // Code: one strip per user message, hover preview,
                      // click to jump, bright strips follow the scroll.
                      if (!isChatEmpty)
                        Positioned.fill(
                          key: const ValueKey<String>('desktop-turn-rail'),
                          child: ChatTurnRail(
                            messages: messages,
                            rail: _turnRail,
                            scrollController: scrollController,
                            contentMaxWidth: _kMaxChatContentWidth,
                            topPadding: widget.topInset,
                            bottomPadding: inputAreaTotalHeight,
                            columnTop: widget.railColumnTop,
                            columnBottom: widget.railColumnBottom,
                            onTickTap: (int index) => unawaited(
                              scrollToRow(
                                index,
                                rowKey: _turnRail.keyFor(index),
                              ),
                            ),
                          ),
                        ),
                      // The band from the composer's top down to the window
                      // edge: the transcript scrolls behind it and is not
                      // seen there. It keeps the composer, the chips above
                      // it and the disclaimer line clear of message text.
                      if (!isChatEmpty)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height:
                              inputAreaTotalHeight +
                              (_modelMenuLift ?? 0) -
                              8 +
                              ComposerBottomBand.fadeHeight,
                          child: ComposerBottomBand(color: bg),
                        ),
                      // "N new": jumps to the first unread row (bead
                      // chuk_chat-f5wd).
                      if (unreadPillCount > 0) buildUnreadPill(),
                      // Scroll-to-bottom button (centered above input). It
                      // listens on its own: showing it must not rebuild the
                      // screen in the middle of a scroll (ChatScrollMixin).
                      if (!isChatEmpty)
                        Positioned(
                          bottom: inputAreaTotalHeight + voiceDockSpace + 12,
                          left: 0,
                          right: 0,
                          child: ChatScrollToBottomButton(
                            visible: scrollToBottomVisible,
                            centerKey: const ValueKey<String>(
                              'desktop-chat-scroll-to-bottom',
                            ),
                            onTap: () => scrollChatToBottom(force: true),
                          ),
                        ),
                      // The call pill, centred just above the composer
                      // (CHAT-299). Only there while this chat's call runs.
                      if (voiceDock != null)
                        Positioned(
                          key: const ValueKey<String>('desktop-voice-dock'),
                          top: widget.topInset + 8,
                          left: 0,
                          right: 0,
                          bottom:
                              composerBottom +
                              (composerHeight > 0
                                  ? composerHeight
                                  : inputAreaVisualHeight) +
                              _kVoiceDockGap,
                          child: VoiceCallDockSlot(chatId: activeChatId),
                        ),
                      Positioned(
                        key: const ValueKey<String>('desktop-chat-input-area'),
                        left: 0,
                        right: 0,
                        bottom: composerBottom,
                        child: Center(
                          // Centers horizontally
                          child: SizedBox(
                            width:
                                targetInputWidth, // Dynamically changes width
                            child: MeasureSize(
                              onChange: onComposerHeightChanged,
                              child: Column(
                                mainAxisSize: MainAxisSize.min, // Crucial for column inside AnimatedPositioned/Center
                                children: [
                                  // AGENTS: mode bar, then the composer or
                                  // the card that takes its seat.
                                  ?widget.composerAbove,
                                  // Search Bar (attachment bar is now inside)
                                  widget.composerSeat ??
                                      buildSharedQuestionSeat(dense: true) ??
                                      _buildComposer(),
                                  // Keep the footer's layout slot, but don't
                                  // leave half a line behind the dropdown.
                                  Opacity(
                                    opacity: _modelMenuLift == null ? 1 : 0,
                                    child: ChatDisclaimerFooter(
                                      showStats: !isChatEmpty,
                                      chatId: activeChatId,
                                      modelId: selectedModelId,
                                      providerSlug: selectedProviderSlug,
                                      textColor: iconFg,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                  // A centered composer, the jump button, the message rail
                  // and the voice dock sit above the list. A wheel or a
                  // trackpad pan over one of them misses the list entirely.
                  // Nested scrollables claim it first; whatever is left
                  // moves the chat (ScrollFallbackListener).
                  return ScrollFallbackListener(
                    position: () => scrollController.hasClients
                        ? scrollController.position
                        : null,
                    child: pane,
                  );
                },
              ),
            ),
          ),
          // Workspace panel (right side) - shown in workspace mode until first message
          if (isProjectMode && widget.workspaceId != null && messages.isEmpty)
            WorkspacePanel(
              workspaceId: widget.workspaceId!,
              onClose: widget.onExitProject,
            ),
        ],
      ),
    );
  }

  Widget _buildComposer() {
    // Rounder than it was (23): the composer is the one box the reader looks
    // at all day, and the phone's is 26. The send button follows it up so the
    // two corners still belong to each other.
    const containerRadius = 30.0;
    final Color bg = Theme.of(context).scaffoldBackgroundColor;
    final Color accent = Theme.of(context).colorScheme.primary;
    final Color iconFg = Theme.of(context).resolvedIconColor;

    final bool hasAttachments = _fileHandler.attachedFiles.isNotEmpty;
    final bool busy = _isStreaming || commonIsSending;
    // Room for the pinned targets: wider while voice stands beside stop.
    final double trailing = sendTargetInset(busy: busy);

    return Container(
      width:
          double.infinity, // Occupy full width of its parent AnimatedContainer
      constraints: const BoxConstraints(minHeight: _kSearchBarContentHeight),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(containerRadius),
        border: Border.all(color: iconFg.withValues(alpha: 0.3), width: 2),
      ),
      padding: const EdgeInsets.all(14),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Main content column: the field block on top, the action row
          // pinned to the bottom of the box. Exactly two children, so
          // spaceBetween puts all free height between them. An empty slot
          // in the top block (a closed `/` menu, an empty queue dock) would
          // otherwise take a share of it and push the field down under the
          // floating send target.
          Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Attachment previews inside the textbox (right-padded so cards don't go under send button)
                  if (_fileHandler.attachedFiles.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: 14,
                        left: 2,
                        right: trailing,
                      ),
                      child: AttachmentPreviewBar(
                        files: _fileHandler.attachedFiles,
                        onRemove: removeComposerAttachment,
                      ),
                    ),
                  // Editing indicator
                  if (messageActionsHandler.isEditing)
                    Padding(
                      // Clear the floating top-right send button so the "Cancel"
                      // action isn't hidden underneath it.
                      padding: EdgeInsets.only(bottom: 6, right: trailing),
                      child: Row(
                        children: [
                          AppIcon(
                            Icons.edit,
                            size: 14,
                            color: iconFg.withValues(alpha: 0.6),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Editing message',
                            style: TextStyle(
                              color: iconFg.withValues(alpha: 0.6),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          GestureDetector(
                            onTap: cancelEditMessage,
                            child: Text(
                              'Cancel',
                              style: TextStyle(
                                color: accent.withValues(alpha: 0.8),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // The `/` and `@` menu, while a trigger is open.
                  ComposerTriggerMenu(
                    controller: composerTrigger,
                    trailingInset: trailing,
                  ),
                  // "Continue generating" after a transient failure.
                  buildSharedContinueDock(trailingInset: trailing),
                  // The queue dock: messages sent while the reply runs. They go
                  // out after it (queued) or into it at its next step (steer).
                  buildQueueDock(trailingInset: trailing),
                  // Text field with right padding to avoid send button overlap.
                  // While the microphone is open the live waveform is drawn over
                  // it, the phone's arrangement: the field keeps its slot, so the
                  // composer is exactly as tall recording as at rest.
                  Padding(
                    padding: EdgeInsets.only(right: trailing),
                    child: ComposerInputRow(
                      isRecording: _audioHandler.isMicActive,
                      audioLevels: _audioHandler.audioLevels,
                      levelsListenable: _audioHandler.levelsListenable,
                      accentColor: accent,
                      timeColor: iconFg.withValues(alpha: 0.7),
                      child: ConstrainedBox(
                        // Raised so the composer grows to a comfortable ~10 lines
                        // before it starts scrolling, and the internal scrollbar is
                        // hidden (scrollbars: false) since it reads as clutter.
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: _wrapWithSmartPasteActions(
                          ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context)
                                .copyWith(scrollbars: false),
                            child: KeyedSubtree(
                              key: TourKeyRegistry.instance.anchorFor(
                                TourSlots.chatInput,
                              ),
                              child: TextField(
                                controller: composerController,
                                focusNode: composerFocusNode,
                                selectionControls:
                                    ComposerSelectionControls.instance,
                                contextMenuBuilder: _buildComposerContextMenu,
                                autofocus: true,
                                showCursor: true,
                                minLines: 1,
                                maxLines: null,
                                keyboardType: TextInputType.multiline,
                                textInputAction: TextInputAction.done,
                                scrollController: composerScrollController,
                                textAlignVertical: TextAlignVertical.top,
                                style: TextStyle(
                                  color: iconFg,
                                  fontWeight: FontWeight.w600,
                                  height: 1.4,
                                  // 16 on the web, or mobile Safari zooms in.
                                  fontSize: kIsWeb ? 16 : null,
                                ),
                                decoration: InputDecoration(
                                  hintText: messageActionsHandler.isEditing
                                      ? AppLocalizations.of(context)!
                                            .editYourMessage
                                      : hasAttachments
                                      ? AppLocalizations.of(context)!
                                            .addMessageOrDocs
                                      : AppLocalizations.of(context)!
                                            .askMeAnything,
                                  hintStyle: TextStyle(
                                    color: iconFg.withValues(alpha: 0.8),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  errorBorder: InputBorder.none,
                                  focusedErrorBorder: InputBorder.none,
                                  disabledBorder: InputBorder.none,
                                  filled: false,
                                  fillColor: Colors.transparent,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                    horizontal: 0,
                                  ),
                                  isDense: true,
                                ),
                                cursorColor: accent,
                                cursorWidth: 2,
                                cursorRadius: const Radius.circular(1),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Extra breathing room between text field and toolbar when attachments push content down
                  if (hasAttachments) const SizedBox(height: 8),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: _audioHandler.isMicActive
                          ? const SizedBox.shrink(
                              key: ValueKey<String>('recording-controls'),
                            )
                          : Row(
                              key: const ValueKey<String>(
                                'default-mic-controls',
                              ),
                              children: [
                                // Add Button (File Upload).
                                // Rebuilds when model capabilities load, so a
                                // vision model's button reflects image support
                                // live on cold start without a second tap.
                                ValueListenableBuilder<int>(
                                  valueListenable:
                                      ModelCapabilitiesService.revision,
                                  builder: (context, _, _) => _buildIconBtn(
                                    icon: Icons.add_rounded,
                                    iconSize: 24,
                                    onTap: () =>
                                        unawaited(_handleAddTap(context)),
                                    isActive: false,
                                  ),
                                ),
                                // Workspace Selection Dropdown (only when feature enabled)
                                if (workspacesEnabled) ...[
                                  const SizedBox(width: 8),
                                  WorkspaceSelectionDropdown(
                                    selectedWorkspaceId: selectedWorkspaceId,
                                    onWorkspaceSelected: (workspaceId) {
                                      if (kDebugMode) {
                                        debugPrint(
                                          '📁 onWorkspaceSelected callback: $workspaceId (was: $selectedWorkspaceId)',
                                        );
                                      }
                                      setState(() {
                                        selectedWorkspaceId = workspaceId;
                                      });
                                      if (kDebugMode) {
                                        debugPrint(
                                          '📁 After setState: $selectedWorkspaceId',
                                        );
                                      }
                                    },
                                    textFieldFocusNode: composerFocusNode,
                                  ),
                                ],
                                Expanded(
                                  // Expanded gives the FittedBox a bounded
                                  // width, so the pill stays right-aligned at
                                  // natural size and only scales DOWN when the
                                  // toolbar is too narrow — no overflow, and it
                                  // does not drift to the centre.
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // Active assistant indicator
                                        Builder(
                                          builder: (context) {
                                            final a =
                                                _resolveWorkspaceForCurrentChat();
                                            if (a == null) {
                                              return const SizedBox.shrink();
                                            }
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                right: 6,
                                              ),
                                              child: Tooltip(
                                                message: 'Workspace: ${a.name}',
                                                child: _buildIconBtn(
                                                  icon: a.displayIcon,
                                                  onTap: () {},
                                                  isActive: true,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        buildSharedModelControl(
                                          height: 36,
                                          onDropdownLift: _setModelMenuLift,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Mic Button (acts as record/stop toggle)
                  _buildIconBtn(
                    icon: _audioHandler.isMicActive
                        ? Icons.stop_rounded
                        : Icons.mic,
                    iconSize: 22,
                    onTap: handleMicTap,
                    isActive: _audioHandler.isMicActive,
                  ),
                ],
              ),
            ],
          ),
          // Send / Stop / Voice, pinned to the top right of the box. The
          // phone composer draws the same widget.
          buildSendButton(
            hasAttachments: hasAttachments,
            busy: busy,
            onStop: _cancelCurrentOperation,
            semanticsId: 'desktop_send_button',
            sendTooltip: AppShortcuts.tooltip('Send', AppShortcuts.send),
          ),
        ],
      ),
    );
  }

  /// Prefer the redesigned settings modal (model section) so "More models"
  /// and the settings menu land in the same place; fall back to the standalone
  /// page if no modal opener was wired.
  @override
  Future<void> presentModelScreen() async {
    if (widget.onOpenModelSettings != null) {
      await widget.onOpenModelSettings!.call();
      return;
    }
    await super.presentModelScreen();
  }

  Widget _buildIconBtn({
    required IconData icon,
    double iconSize = 20,
    required VoidCallback onTap,
    required bool isActive,
  }) {
    final Color bg = Theme.of(context).scaffoldBackgroundColor;
    final Color iconFg = Theme.of(context).resolvedIconColor;

    final ValueNotifier<bool> isHovered = ValueNotifier<bool>(false);

    return MouseRegion(
      onEnter: (_) => isHovered.value = true,
      onExit: (_) => isHovered.value = false,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        splashFactory: InkRipple.splashFactory,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: ValueListenableBuilder<bool>(
          valueListenable: isHovered,
          builder: (context, hovered, child) {
            final Color effectiveBgColor = isActive ? iconFg : bg;
            final Color effectiveIconColor = isActive ? bg : iconFg;

            final Color effectiveBorderColor = hovered
                ? iconFg
                : isActive
                ? iconFg.withValues(alpha: 0.6)
                : iconFg.withValues(alpha: 0.3);

            final double effectiveBorderWidth = hovered
                ? 2.2
                : isActive
                ? 2.0
                : 1.8;

            return AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              width: 44,
              height: 36,
              decoration: BoxDecoration(
                color: effectiveBgColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: effectiveBorderColor,
                  width: effectiveBorderWidth,
                ),
              ),
              child: AppIcon(icon, color: effectiveIconColor, size: iconSize),
            );
          },
        ),
      ),
    );
  }
}
