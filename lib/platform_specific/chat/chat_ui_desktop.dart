// lib/platform_specific/chat/chat_ui_desktop.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

// Used from the part file desktop_send_logic.dart, not from this one.
import 'package:chuk_chat/widgets/app_notification.dart';
// Agents imported ui/expressive/icon_map.dart here; it is a byte copy of
// widgets/icons/icon_map.dart, which this file already imports below.
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'dart:math' as math; // For min/max
import 'dart:async';
import 'dart:convert';

import 'package:chuk_chat/constants.dart';
import 'package:chuk_chat/platform_config.dart';
import 'package:chuk_chat/models/chat_model.dart';
import 'package:chuk_chat/models/content_block.dart';
import 'package:chuk_chat/models/tool_call.dart';
import 'package:chuk_chat/services/chat_compaction.dart';
import 'package:chuk_chat/platform_specific/chat/manual_compaction.dart';
import 'package:chuk_chat/services/chat_compaction_runner.dart';
import 'package:chuk_chat/services/chat_history_builder.dart';
import 'package:chuk_chat/services/mcp/mcp_availability.dart';
import 'package:chuk_chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/services/chat_turn_stats.dart';
import 'package:chuk_chat/widgets/chat_stats_row.dart';
import 'package:chuk_chat/widgets/chat_turn_rail.dart';
import 'package:chuk_chat/services/agents/agents_thread_composer.dart';
import 'package:chuk_chat/services/network_status_service.dart';
import 'package:chuk_chat/services/offline_send_coordinator.dart';
import 'package:chuk_chat/services/offline_retry_manager.dart';
import 'package:chuk_chat/services/follow_up_dispatcher.dart';
import 'package:chuk_chat/services/composer/composer_follow_ups.dart';
import 'package:chuk_chat/services/composer/follow_up_queue.dart';
import 'package:chuk_chat/services/agents/agents_thread_modes.dart'
    show AgentsQuestionRequest;
import 'package:chuk_chat/widgets/composer/chat_question_seat.dart';
import 'package:chuk_chat/services/chat_reference_service.dart';
import 'package:chuk_chat/services/composer/composer_trigger.dart';
import 'package:chuk_chat/widgets/composer/chat_export.dart';
import 'package:chuk_chat/widgets/composer/chip_text_controller.dart';
import 'package:chuk_chat/widgets/composer/composer_trigger_menu.dart';
import 'package:chuk_chat/widgets/composer/composer_trigger_sources.dart';
import 'package:chuk_chat/widgets/chat_reference_picker.dart';
import 'package:chuk_chat/platform_specific/chat/composer_menu.dart';
import 'package:chuk_chat/widgets/composer/composer_bottom_band.dart';
import 'package:chuk_chat/widgets/composer/queue_dock.dart';
import 'package:chuk_chat/platform_specific/chat/offline_send_bridge.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/composer/composer_draft_store.dart';
import 'package:chuk_chat/services/composer/composer_recall.dart';
import 'package:chuk_chat/services/composer_draft_carry.dart';
import 'package:chuk_chat/services/chat_storage_state.dart';
import 'package:chuk_chat/services/supabase_service.dart';
import 'package:chuk_chat/services/tts_audio_service.dart';
import 'package:chuk_chat/widgets/message_bubble/read_aloud_action.dart';
import 'package:chuk_chat/voice/voice_transcript_migration.dart';
import 'package:chuk_chat/services/debug/debug_trace_service.dart';
import 'package:chuk_chat/services/dictation_tracker.dart';
import 'package:chuk_chat/services/user_preferences_service.dart';
import 'package:chuk_chat/services/diagnostics_log_service.dart';
import 'package:chuk_chat/services/artifact_storage_service.dart';
import 'package:chuk_chat/services/artifact_tag_processor.dart';
import 'package:chuk_chat/services/message_composition_service.dart';
import 'package:chuk_chat/services/multiplex_session.dart';
import 'package:chuk_chat/services/tool_call_handler.dart';
import 'package:chuk_chat/widgets/composer_caret_follower.dart';
import 'package:chuk_chat/widgets/composer_recording.dart';
import 'package:chuk_chat/widgets/message_bubble.dart' show MessageBubbleAction;
import 'package:chuk_chat/widgets/measure_size.dart';
import 'package:chuk_chat/widgets/agent_activity/agents_live_status.dart'
    show AgentsLiveStatusLine;
import 'package:chuk_chat/widgets/messenger_typing_indicator.dart';
import 'package:chuk_chat/widgets/selection_copy_area.dart';
import 'package:chuk_chat/platform_specific/chat/chat_scroll_mixin.dart';
import 'package:chuk_chat/utils/unread_rows.dart';
import 'package:chuk_chat/widgets/unread_jump_pill.dart';
import 'package:chuk_chat/platform_specific/chat/chat_message_edit_mixin.dart';
import 'package:chuk_chat/platform_specific/chat/outbox_screen_turn.dart';
import 'package:chuk_chat/services/offline_send_executor.dart';
import 'package:chuk_chat/platform_specific/chat/chat_model_selection_mixin.dart';
import 'package:chuk_chat/platform_specific/chat/model_provider_resolution_mixin.dart';
import 'package:chuk_chat/widgets/attachment_preview_bar.dart';
import 'package:chuk_chat/services/chat_mode_service.dart';
import 'package:chuk_chat/services/model_capabilities_service.dart';
import 'package:chuk_chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/widgets/model_selection_dropdown.dart';
import 'package:chuk_chat/services/tour_key_registry.dart';
import 'package:chuk_chat/platform_specific/chat/chat_api_service.dart'; // NEW
import 'package:chuk_chat/services/websocket_chat_service.dart';
import 'package:chuk_chat/services/agents/agents_chat_transport.dart';
import 'package:chuk_chat/models/chat_stream_event.dart' show StreamErrorCodes;
import 'package:chuk_chat/services/client_request_ids.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';
import 'package:chuk_chat/utils/retry_backoff.dart';
import 'package:chuk_chat/services/tool_result_cache_registry.dart';
import 'package:chuk_chat/services/streaming_manager.dart';
import 'package:chuk_chat/services/image_storage_service.dart';
import 'package:chuk_chat/services/tool_image_result_service.dart';
import 'package:chuk_chat/pages/pricing_page.dart';
import 'package:chuk_chat/widgets/workspace_panel.dart';
import 'package:chuk_chat/utils/shift_key_tracker.dart';
import 'package:chuk_chat/widgets/workspace_selection_dropdown.dart';
import 'package:chuk_chat/services/workspace_message_service.dart';
import 'package:chuk_chat/services/workspace_storage_service.dart';
import 'package:chuk_chat/models/workspace_model.dart';
import 'package:chuk_chat/services/artifact_context_service.dart';
import 'package:chuk_chat/services/title_generation_service.dart';
import 'package:chuk_chat/services/round_content_block_service.dart';
import 'package:chuk_chat/utils/tool_parser.dart';
import 'package:uuid/uuid.dart';
import 'package:chuk_chat/utils/theme_extensions.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/audio_recording_handler.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/message_actions_handler.dart';
import 'package:chuk_chat/widgets/agents_checkpoints_sheet.dart'; // checkpoints
import 'package:chuk_chat/platform_specific/chat/handlers/chat_persistence_handler.dart';
import 'package:chuk_chat/utils/desktop_drop_stub.dart'
    if (dart.library.io) 'package:desktop_drop/desktop_drop.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_helpers.dart';
import 'package:chuk_chat/platform_specific/chat/regen_variant_seed.dart';
import 'package:chuk_chat/platform_specific/chat/row_extent_cache.dart';
import 'package:chuk_chat/platform_specific/chat/transcript_row_memo.dart';
import 'package:chuk_chat/platform_specific/chat/stream_window_guard.dart';
import 'package:chuk_chat/platform_specific/chat/turn_continuation.dart';
import 'package:chuk_chat/widgets/composer/continue_dock.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/desktop_clipboard_handler.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/desktop_file_handler.dart';
import 'package:chuk_chat/platform_specific/chat/chat_debug_snapshot.dart';
import 'package:chuk_chat/platform_specific/chat/widgets/chat_message_list_item.dart';
import 'package:chuk_chat/platform_specific/chat/widgets/composer_send_button.dart';
import 'package:chuk_chat/widgets/icons/icon_map.dart';
import 'package:chuk_chat/platform_specific/chat/voice/chat_voice_binding.dart';
import 'package:chuk_chat/platform_specific/chat/voice/chat_voice_call_button.dart';
import 'package:chuk_chat/platform_specific/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/voice/voice_call_models.dart' show VoiceTurn;
import 'package:chuk_chat/services/shortcut_registry.dart';
import 'package:chuk_chat/widgets/shortcuts_dialog.dart';
import 'package:chuk_chat/services/settings/workspaces_setting.dart';

part 'desktop_send_logic.dart';

class ChukChatUIDesktop extends StatefulWidget {
  // RENAMED CLASS
  final VoidCallback onToggleSidebar;
  final String? selectedChatId;
  final Function(String?) onChatIdChanged;
  final bool isSidebarExpanded;
  final bool isCompactMode;
  final bool showReasoningTokens;
  final bool showModelInfo;
  final bool showTps;
  final String? workspaceId;
  final VoidCallback? onExitProject;
  // Image generation settings
  final bool imageGenEnabled;
  final String imageGenDefaultSize;
  final int imageGenCustomWidth;
  final int imageGenCustomHeight;
  final bool imageGenUseCustomSize;
  // AI context settings
  final bool includeRecentImagesInHistory;
  final bool includeAllImagesInHistory;
  final bool includeReasoningInHistory;
  final bool includeToolResultsInHistory;
  // Tool-calling settings
  final bool toolCallingEnabled;
  final bool toolDiscoveryMode;
  final bool showToolCalls;
  // Voice transcription settings
  final bool autoSendVoiceTranscription;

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

  /// The agent's name (agents_thread_view passes it). The composer no
  /// longer reads it; the voice call uses it as the agent's name.
  final String? agentsTitle;

  /// Room at the top of the message list for a bar that floats over it (the
  /// Agents thread header on its veil). The list scrolls behind the bar; only
  /// its first row starts below it. Zero for chuk_chat's own screen.
  final double topInset;

  /// What stands in the message rail's column besides the rail, from the
  /// top and the bottom of this screen: the folded sidebar's icons and its
  /// settings gear, which the root draws over this screen's left edge. The
  /// rail is centred in the part of the column they leave free. Zero when
  /// nothing stands there (the sidebar is open, or another pane).
  final double railColumnTop;
  final double railColumnBottom;

  /// A row drawn after the last message, inside the transcript's scroll (the
  /// Agents browser takeover card). It scrolls with the messages and never
  /// covers one. The list scrolls to it when it appears. Only the Agents
  /// thread sets it ([agentsThread]).
  final Widget? transcriptFooter;

  /// AGENTS: the thread's run is in flight on its computer, read from the run
  /// ledger (agents_thread_view). The run outlives this screen's own stream
  /// (a thread switch, a computer switch, a remount, a replay), so when no
  /// local answer is being written the transcript ends in the typing dots
  /// for as long as this is true (CHAT-256). Same rule as the phone screen.
  final bool hostRunActive;

  /// AGENTS: drawn right above the composer, inside its column (the goal
  /// strip, the todo card, the plan-mode chip, the sandbox banner).
  final Widget? composerAbove;

  /// AGENTS: takes the composer's seat while it is set (a question card or
  /// an approval the run waits on). The composer comes back when it goes.
  final Widget? composerSeat;

  /// When the reader last had this thread open, before this visit. Rows the
  /// agent wrote after it are new; a pill jumps to the first one while it is
  /// off screen (bead chuk_chat-f5wd). Null: no pill.
  final DateTime? unreadSince;

  /// The first new row was on screen: the pill is done for this visit.
  final VoidCallback? onUnreadSeen;

  const ChukChatUIDesktop({
    // RENAMED CONSTRUCTOR
    super.key,
    required this.onToggleSidebar,
    required this.selectedChatId,
    required this.onChatIdChanged,
    required this.isSidebarExpanded,
    required this.isCompactMode,
    required this.showReasoningTokens,
    required this.showModelInfo,
    required this.showTps,
    this.workspaceId,
    this.onExitProject,
    this.imageGenEnabled = false,
    this.imageGenDefaultSize = 'landscape_4_3',
    this.imageGenCustomWidth = 1024,
    this.imageGenCustomHeight = 768,
    this.imageGenUseCustomSize = false,
    this.includeRecentImagesInHistory = true,
    this.includeAllImagesInHistory = false,
    this.includeReasoningInHistory = false,
    this.includeToolResultsInHistory = kDefaultIncludeToolResultsInHistory,
    this.toolCallingEnabled = true,
    this.toolDiscoveryMode = true,
    this.showToolCalls = true,
    this.autoSendVoiceTranscription = false,
    this.onOpenModelSettings,
    this.agentsThread = false,
    this.agentsTitle,
    this.topInset = 0,
    this.railColumnTop = 0,
    this.railColumnBottom = 0,
    this.transcriptFooter,
    this.hostRunActive = false,
    this.composerAbove,
    this.composerSeat,
    this.unreadSince,
    this.onUnreadSeen,
  });

  @override
  State<ChukChatUIDesktop> createState() => ChukChatUIDesktopState(); // RENAMED STATE
}

class ChukChatUIDesktopState extends State<ChukChatUIDesktop>
    with
        SingleTickerProviderStateMixin,
        ChatScrollMixin,
        ModelProviderResolutionMixin,
        ChatModelSelectionMixin,
        ChatMessageEditMixin,
        OutboxScreenTurnMixin,
        RegenVariantSeedMixin<ChukChatUIDesktop>
    implements ChatDebugSnapshot {
  /// The composer draft, kept on disk (composer_draft_store.dart). Not in
  /// an Agents thread: its composer takes the shell's prefill.
  final ComposerDraftAutosave _draftAutosave = ComposerDraftAutosave();
  bool get _draftsOn => !widget.agentsThread;

  void _onComposerDraftChanged() {
    if (_draftsOn) _draftAutosave.typed(_activeChatId, composerController.text);
  }

  /// Puts the stored draft of [chatId] into an empty composer.
  Future<void> _restoreDraft(String? chatId) async {
    if (!_draftsOn) return;
    _draftAutosave.enter(chatId);
    final String? draft = await ComposerDraftStore.load(chatId);
    if (draft == null || draft.isEmpty || !mounted) return;
    if (ComposerDraftStore.chatKey(widget.selectedChatId) !=
        ComposerDraftStore.chatKey(chatId)) {
      return;
    }
    if (composerController.text.isNotEmpty) return;
    composerController.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
  }

  // RENAMED STATE
  @override
  /// Keeps `/` and `@` picks as atomic chips (idea 68).
  @override
  final ChipTextEditingController composerController =
      ChipTextEditingController();

  /// The `/` and `@` menu over [composerController].
  late final ComposerTriggerController _trigger = ComposerTriggerController(
    text: composerController,
    source: _buildTriggerSource,
  );
  final List<Map<String, String>> _messages = [];

  // --- Outbox on screen (docs/OFFLINE_SEND.md) ---

  @override
  bool outboxTurnRunningFor(String chatId) =>
      _isSending || _isStreaming || OfflineSendExecutor.isTurnRunning(chatId);

  @override
  Future<void> outboxReloadFromStorage(String chatId) =>
      _onOutboxChangedChat(chatId);
  String? _activeChatId;
  final ScrollController _composerScrollController = ScrollController();
  late final ComposerCaretFollower _composerCaretFollower;
  late ChatApiService _chatApiService;
  @override
  late final FocusNode composerFocusNode;
  final FocusNode _rawKeyboardListenerFocusNode = FocusNode();

  /// Focus of the message-list selection region. Held here so a pointer down on
  /// the message list can hand the focus to the selection instead of leaving it
  /// on the composer.
  final FocusNode _messageSelectionFocusNode = FocusNode(
    debugLabel: 'chat-message-selection',
  );

  late AnimationController _animCtrl;

  /// UI key of the message that was just sent, so its list item plays the
  /// fly-up entrance once. Transient, never persisted.
  String? _flyInKey;

  String? _systemPrompt;
  String? _selectedWorkspaceId;
  late final VoidCallback _modelSelectionListener;

  late final AudioRecordingHandler _audioHandler;

  /// Test hook: the recorder, so a benchmark can feed it levels
  /// (`test/bench/mic_level_rebuild_bench.dart`).
  @visibleForTesting
  AudioRecordingHandler get debugAudioHandler => _audioHandler;
  @override
  late final MessageActionsHandler messageActionsHandler;
  @override
  late final ChatPersistenceHandler persistenceHandler;

  // --- ChatMessageEditMixin plumbing -------------------------------------
  // The mixin owns the edit/resend/branch/variant logic; the storage below
  // stays here because the two States hold it differently.

  @override
  List<Map<String, String>> get messages => _messages;

  @override
  String? get activeChatId => _activeChatId;

  @override
  set activeChatId(String? value) => _activeChatId = value;
  // Agents held the mode's reasoning level in a private `_reasoningEffort`
  // field here. Upstream moved that state into ChatModelSelectionMixin as the
  // public `reasoningEffort`, which this State mixes in, so the field is gone
  // and every read below goes to the mixin.

  @override
  Function(String?) get onChatIdChanged => widget.onChatIdChanged;

  @override
  List<AttachedFile> get composerAttachedFiles => _fileHandler.attachedFiles;

  @override
  void deleteComposerAttachment(String fileId) =>
      _fileHandler.removeAttachedFile(fileId);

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

  /// Per-chat send-in-flight flag, backed by the ChatRuntime for the
  /// currently visible chat. See chat_ui_mobile.dart for rationale.
  /// Required for multi-chat parallel sends.
  bool get _isSending {
    final cid = _activeChatId;
    if (cid == null) return false;
    return ChatRuntimeRegistry.instance.lookup(cid)?.isSending.value ?? false;
  }

  set _isSending(bool value) {
    final cid = _activeChatId;
    if (cid == null) return;
    ChatRuntimeRegistry.instance.get(cid).isSending.value = value;
  }

  int _sendOperationCounter = 0;
  int? _activeSendOperationId;
  int? _cancelledSendOperationId;

  /// Messages sent while a reply runs: queued for after it, or steering it
  /// (lib/services/composer/composer_follow_ups.dart). The dock above the
  /// field draws them.
  late final ComposerFollowUps _followUps = ComposerFollowUps(
    chatId: () => _activeChatId,
  );

  /// The + button: files, or a reference to another chat (the same two
  /// entries the phone's attachment menu has).
  Future<void> _handleAddTap(BuildContext anchorContext) async {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final Color iconFg = Theme.of(context).resolvedIconColor;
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
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'files') {
      _fileHandler.modelSupportsImageInput = modelSupportsImageInput;
      unawaited(_fileHandler.uploadFiles());
      return;
    }
    final AttachedFile? file = await pickChatReference(
      context,
      currentChatId: _activeChatId,
    );
    if (file != null && mounted) {
      setState(() => _fileHandler.addReadyFile(file));
    }
  }

  /// What the `/` and `@` menu lists for this chat.
  ComposerTriggerSource _buildTriggerSource() {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    return buildComposerTriggerSource(
      l: l,
      chatId: _activeChatId,
      messages: _messages,
      workspaceId: _selectedWorkspaceId ?? _pendingWorkspaceId,
      onCompact: widget.agentsThread || _messages.isEmpty
          ? null
          : () => unawaited(_compactChatNow()),
      onModel: openModelScreen,
      onNewChat: widget.agentsThread ? null : newChat,
      onExport: _messages.isEmpty
          ? null
          : () => unawaited(
              copyChatAsMarkdown(
                context,
                List<Map<String, String>>.of(_messages),
                doneLabel: l.copiedToClipboard,
              ),
            ),
      onReferenceChat: (String chatId) async {
        final AttachedFile? file = await ChatReferenceService.loadAttachment(
          chatId,
        );
        if (file != null && mounted) _fileHandler.addReadyFile(file);
      },
      onSelectWorkspace: workspacesEnabled
          ? (String id) => setState(() => _selectedWorkspaceId = id)
          : null,
    );
  }

  /// The `/compact` command: summarize the earlier messages now
  /// (lib/platform_specific/chat/manual_compaction.dart).
  Future<void> _compactChatNow() async {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final String? chatId = _activeChatId;
    if (chatId == null || _messages.isEmpty) return;
    if (_isSending || _isStreaming) {
      showSnackBar(l.composerCompactBusy);
      return;
    }
    showSnackBar(l.composerCompactRunning);
    final String? provider = await ensureProviderSlugForCurrentModel();
    final String? systemPrompt = await _resolveSystemPromptForSend();
    if (!mounted || _activeChatId != chatId) return;
    final Workspace? workspace = _resolveWorkspaceForCurrentChat();
    final CompactionOutcome outcome = await runManualCompaction(
      ManualCompactionRequest(
        messages: _messages,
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
    if (outcome.compacted) _storeCompaction(chatId, outcome);
    showSnackBar(switch (outcome.status) {
      CompactionStatus.compacted => l.composerCompactDone,
      CompactionStatus.notNeeded =>
        outcome.reason == 'busy'
            ? l.composerCompactBusy
            : l.composerCompactNothing,
      CompactionStatus.failed => l.composerCompactFailed,
    });
  }

  /// Two Esc presses within 500 ms stop the running reply.
  final DoubleEscapeDetector _escapeStop = DoubleEscapeDetector();

  /// Bounded retries of a drain that found the chat still busy.
  int _drainRetries = 0;

  @override
  bool get composerBusy =>
      _isStreaming || _isSending || _activeSendOperationId != null;

  @override
  Future<void> queueOrSteerComposer({required bool alternate}) async {
    final String text = composerController.text.trim();
    if (text.isEmpty) return;
    // CHAT-80: an Agents thread has no queue. The message goes out now and
    // is answered next to the running work.
    if (_sendsNextToWork) return _sendMessage();
    setState(() => _followUps.enqueue(text, alternate: alternate));
    composerController.clear();
  }

  /// CHAT-80: whether a send now goes out next to the running work instead
  /// of into the queue. Only an Agents thread; a plain chat keeps its queue.
  bool get _sendsNextToWork =>
      widget.agentsThread && ChatOrigin.isAgentsThread(_activeChatId);

  // Answer-version pager plumbing (seed stash/restore/fold) lives in
  // RegenVariantSeedMixin, shared with the mobile State. This State supplies
  // the two hooks it needs via [variantActiveChatId] and [variantChatIsLive].

  /// When a new chat is started from a workspace, this holds the assistant ID
  /// until the chat is created and linked in the database.
  String? _pendingWorkspaceId;

  bool _isLoadingChat = false; // Loading indicator for chat switching
  final StreamingManager _streamingManager = StreamingManager();

  /// Reloads the open chat when the offline outbox wrote into it.
  StreamSubscription<OfflineRetryEvent>? _outboxSub;

  /// Texts of failed sends the user took back into the composer
  /// (composer_recall.dart).
  StreamSubscription<ComposerRecallEvent>? _recallSub;

  // Computed property - checks if CURRENT chat is streaming
  bool get _isStreaming =>
      _activeChatId != null && _streamingManager.isStreaming(_activeChatId!);

  // Every chat opens at its bottom without laying out the rows above, and a
  // rail jump splits the list at its row (see ChatScrollMixin). The plain
  // ListView walked the whole chat on open (700 ms build in a profile build
  // for 330 rows) and on every far jump.
  @override
  bool get anchoredTranscript => true;

  // Agents: the thread saves its model only when it changed (see
  // ChatModelSelectionMixin).
  @override
  bool get skipRepeatedModelSave => widget.agentsThread;

  @override
  List<Map<String, String>> get transcriptRows => _messages;

  @override
  bool get transcriptStreaming => _isStreaming || _isSending;
  Timer? _autoSaveTimer;

  late final DesktopFileHandler _fileHandler;

  /// The voice call of this screen. Null unless the build offers calls
  /// (`voiceCallUiEnabled`): with the flag off nothing is built or listened to.
  ChatVoiceBinding? _voice;

  /// The id [_ensureChatIdForVoice] made for a call from a new chat, until
  /// the chat gets its first message or the id is given back.
  String? _voiceChatId;

  /// The pending workspace that id was linked to, for the give-back.
  String? _voiceWorkspaceId;

  /// IDs of attachments restored into the composer when an edit started. These
  /// belong to the saved message, so removing them must NOT delete from storage
  /// (the original survives if the edit is cancelled); attachments uploaded
  /// fresh during the edit are not in this set and ARE deleted on removal.
  @override
  final Set<String> restoredAttachmentIds = <String>{};
  final Uuid _uuid = Uuid();
  late final DesktopClipboardHandler _clipboardHandler;
  bool get _isLinuxDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  /// The Agents thread shares one decode cache across mounts; chuk_chat's
  /// screen keeps its own (see [MessageRenderCache]).
  late final MessageRenderCache _messageRenderCache = MessageRenderCache(
    shared: widget.agentsThread,
  );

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

  Widget _buildComposerContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) => _clipboardHandler.buildComposerContextMenu(context, editableTextState);

  Widget _buildMessageContextMenu(
    BuildContext context,
    SelectableRegionState selectableRegionState,
  ) =>
      _clipboardHandler.buildMessageContextMenu(context, selectableRegionState);

  void _onWorkspacesSettingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    // Workspaces is a setting now: rebuild when it is switched.
    WorkspacesSetting.instance.addListener(_onWorkspacesSettingChanged);
    initShiftKeyTracker();
    unawaited(ComposerBusySetting.load());
    // chuk_chat's screen builds its tool loop on mount, as before, so the
    // tools are ready by the first send. The Agents thread does not: the host
    // runs every tool. Each send still picks its loop by chat id.
    if (!widget.agentsThread) ToolCallHandler.warmUp();
    // Mode + its config (model, provider, reasoning) restore once, via
    // loadSavedModelPreference in the post-frame pass below — the single
    // entry point, so startup writes and picked-model refreshes run once.
    _audioHandler = AudioRecordingHandler();
    _outboxSub = OfflineSendBridge.listen(_onOutboxChangedChat);
    _recallSub = ComposerRecall.events.listen(_onComposerRecall);
    messageActionsHandler = MessageActionsHandler()
      ..onShowSnackBar = showSnackBar
      ..onSubmitEdit = (index, newText) {
        unawaited(
          _submitEditedMessage(
            index,
            newText,
            removeFollowingAssistant: false,
            clearMessagesBelow: true,
          ),
        );
      }
      ..onResend = resendMessageAt;
    persistenceHandler = ChatPersistenceHandler()
      ..onShowSnackBar = showSnackBar
      ..onChatIdAssigned = _adoptAssignedChatId;
    composerFocusNode = FocusNode(
      onKeyEvent: (node, event) {
        // The `/` and `@` menu takes the arrows, Tab, Enter and Esc first.
        if (_trigger.handleKey(event)) return KeyEventResult.handled;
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
          final int last = _messages.lastIndexWhere(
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
    _animCtrl = AnimationController(
      duration: const Duration(milliseconds: 200),
      vsync: this,
    );
    _fileHandler = DesktopFileHandler()
      ..isAgentsThread = (() => ChatOrigin.isAgentsThread(_activeChatId))
      ..onShowSnackBar = showSnackBar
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
    scrollController.addListener(onScrollChanged);
    _composerCaretFollower = ComposerCaretFollower(
      controller: composerController,
      focusNode: composerFocusNode,
      scrollController: _composerScrollController,
    );
    TtsAudioService.activeText.addListener(_onSpeechPlaybackChanged);
    TtsAudioService.phase.addListener(_onSpeechPlaybackChanged);
    if (voiceCallUiEnabled) {
      _voice = ChatVoiceBinding(
        currentChatId: () => _activeChatId,
        isAgentsScreen: widget.agentsThread,
        // The agent's name (agents_thread_view hands it in as the title).
        agentName: () => widget.agentsThread ? widget.agentsTitle : null,
        messages: () => _messages,
        onVoiceTurns: _appendVoiceTurns,
        systemPrompt: _resolveSystemPromptForSend,
        isBusy: () =>
            _isSending || _isStreaming || _activeSendOperationId != null,
        send: (String text, VoiceTurnStarted onStarted) =>
            _sendMessage(voiceText: text, onVoiceTurnStarted: onStarted),
        onRecordsChanged: () {
          if (mounted) setState(() {});
        },
        ensureChatId: _ensureChatIdForVoice,
        discardChat: _discardVoiceChat,
      );
    }
    // AGENTS: "Run anyway" on a budget refusal sends the refused prompt
    // through this screen's own send path, as a normal turn of the thread.
    if (widget.agentsThread) AgentsThreadComposer.attach(_agentsThreadSend);
    // AGENTS: text the shell parked for this thread's composer (a Home
    // widget opening the main agent), put in and not sent.
    if (widget.agentsThread) {
      AgentsThreadComposer.prefillChanges.addListener(_takeAgentsPrefill);
      WidgetsBinding.instance.addPostFrameCallback((_) => _takeAgentsPrefill());
    }
    _selectedWorkspaceId = widget.workspaceId;
    _loadChatById(widget.selectedChatId);
    _takeCarriedDraft();
    // The draft survives an app kill (composer_draft_store.dart).
    composerController.addListener(_onComposerDraftChanged);
    unawaited(_restoreDraft(widget.selectedChatId));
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
          await _loadSystemPrompt();
        }),
      );
    });

    _modelSelectionListener = () {
      final String newModelId =
          ModelSelectionDropdown.selectedModelNotifier.value;
      if (newModelId != selectedModelId) {
        setState(() {
          selectedModelId = newModelId;
        });
      }
      unawaited(refreshSelectedModelName(newModelId));
      unawaited(loadProviderSlugForModel(newModelId));
    };
    ModelSelectionDropdown.selectedModelListenable.addListener(
      _modelSelectionListener,
    );

    // Provider changes from the model screen: ChatModelSelectionMixin.
  }

  @override
  void didUpdateWidget(covariant ChukChatUIDesktop oldWidget) {
    // RENAMED WIDGET TYPE
    super.didUpdateWidget(oldWidget);

    // A footer that just appeared (a takeover card) asks for the user: bring
    // it into view, wherever the reader was.
    if (widget.transcriptFooter != null && oldWidget.transcriptFooter == null) {
      scrollChatToBottom(force: true);
    }

    // Sync workspace ID from parent if it changes
    if (widget.workspaceId != oldWidget.workspaceId) {
      setState(() {
        _selectedWorkspaceId = widget.workspaceId;
      });
    }

    // ID-BASED: Only react when the actual chat ID changes
    if (widget.selectedChatId != oldWidget.selectedChatId) {
      if (kDebugMode) {
        debugPrint('');
      }
      if (kDebugMode) {
        debugPrint(
          '┌─────────────────────────────────────────────────────────────',
        );
      }
      if (kDebugMode) {
        debugPrint('│ 🔄 [CHAT-UI-DESKTOP] didUpdateWidget triggered');
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-DESKTOP] OLD widget.selectedChatId: ${oldWidget.selectedChatId}',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-DESKTOP] NEW widget.selectedChatId: ${widget.selectedChatId}',
        );
      }
      if (kDebugMode) {
        debugPrint('│ 🔄 [CHAT-UI-DESKTOP] _activeChatId: $_activeChatId');
      }
      if (kDebugMode) {
        debugPrint(
          '└─────────────────────────────────────────────────────────────',
        );
      }

      // Skip if we're already on this chat
      if (widget.selectedChatId == _activeChatId) {
        if (kDebugMode) {
          debugPrint('⚠️ [CHAT-UI-DESKTOP] SKIP - already on this chat');
        }
        return;
      }

      // CRITICAL FIX: Don't clear an active chat just because parent sent null
      // This can happen due to stale parent rebuilds. If we have an active chat
      // with messages, keep it instead of switching to a blank "new" chat.
      if (widget.selectedChatId == null &&
          _activeChatId != null &&
          _messages.isNotEmpty) {
        if (kDebugMode) {
          debugPrint(
            '⚠️ [CHAT-UI-DESKTOP] IGNORING null from parent - we have active chat: $_activeChatId',
          );
        }
        // Sync the parent back to our active chat after this build pass.
        final activeChatId = _activeChatId;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (activeChatId == null) return;
          widget.onChatIdChanged(activeChatId);
        });
        return;
      }

      // CRITICAL: NO persist during chat switch!
      // Persisting here causes data corruption because _messages may already contain
      // the NEW chat's content by the time didUpdateWidget fires (due to async timing).
      // Instead, we rely on:
      // 1. Immediate persist after message send/receive (via persistenceHandler)
      // 2. Auto-save timer
      // 3. Persist in newChat() before clearing
      // 4. Chats are already saved to Supabase during message operations
      if (kDebugMode) {
        debugPrint(
          '│ 📝 [CHAT-UI-DESKTOP] Chat switch - NOT persisting (already saved on message ops)',
        );
      }

      if (widget.agentsThread) _resetThreadTransientState();
      // A follow-up typed in the chat being left stays parked under it and
      // goes out from there (FollowUpDispatcher), never into the next chat.
      _followUps.leaveChat(_activeChatId);
      FollowUpDispatcher.instance.kick();
      // The desktop composer keeps its text across a switch, so its draft
      // moves with it to the chat now on screen.
      if (_draftsOn) {
        unawaited(_draftAutosave.flush());
        unawaited(ComposerDraftStore.clear(_activeChatId));
      }
      _loadChatById(widget.selectedChatId);
      if (_draftsOn) {
        _draftAutosave.enter(widget.selectedChatId);
        _draftAutosave.typed(widget.selectedChatId, composerController.text);
        if (composerController.text.isEmpty) {
          unawaited(_restoreDraft(widget.selectedChatId));
        }
      }
      if (widget.agentsThread) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _takeAgentsPrefill(),
        );
      }
      // Trigger rebuild to reflect new chat's streaming status
      // _isStreaming getter will automatically check the new _activeChatId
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
    _followUps.leaveChat(_activeChatId);
    _flyInKey = null;
  }

  /// AGENTS: the prefill parked for the thread on screen goes into the
  /// composer, unsent, with the caret at its end ([AgentsThreadComposer]).
  void _takeAgentsPrefill() {
    if (!mounted) return;
    // The chat the shell asked for first: the active one can still be the
    // thread being left while the switch loads.
    final String? text =
        AgentsThreadComposer.takePrefill(widget.selectedChatId) ??
        AgentsThreadComposer.takePrefill(_activeChatId);
    if (text == null) return;
    // Empty: only the focus (Home's "Ask" pill); the draft stays.
    if (text.isNotEmpty) {
      composerController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    composerFocusNode.requestFocus();
  }

  /// AGENTS: sends [text] into [chatId] when this screen shows it and is
  /// free ([AgentsThreadComposer]).
  bool _agentsThreadSend(String chatId, String text) {
    if (!mounted ||
        _isSending ||
        _isStreaming ||
        _activeSendOperationId != null) {
      return false;
    }
    if ((_activeChatId ?? widget.selectedChatId) != chatId) return false;
    unawaited(_sendMessage(voiceText: text));
    return true;
  }

  /// The draft of the phone screen this one replaced in the same frame (a
  /// split-screen window crossed the phone breakpoint), see
  /// [ComposerDraftCarry].
  void _takeCarriedDraft() {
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
    // The phone screen that may replace this one in this frame takes it.
    ComposerDraftCarry.stash(
      _activeChatId ?? widget.selectedChatId,
      composerController.value,
    );
    super.deactivate();
  }

  @override
  void dispose() {
    WorkspacesSetting.instance.removeListener(_onWorkspacesSettingChanged);
    AgentsThreadComposer.detach(_agentsThreadSend); // AGENTS
    AgentsThreadComposer.prefillChanges.removeListener(_takeAgentsPrefill);
    _outboxSub?.cancel();
    _recallSub?.cancel();
    _followUps.dispose();
    _trigger.dispose();
    _fileHandler.dispose();
    // CRITICAL: Clear loading lock if we're disposed while loading
    // This prevents the flag from getting stuck
    if (_isLoadingChat) {
      ChatStorageService.isLoadingChat = false;
    }
    if (_activeChatId != null) {
      MultiplexSession.closeForChat(_activeChatId!);
    }
    // Don't cancel streams - they continue in background
    // _streamingManager handles all streams globally
    _autoSaveTimer?.cancel();
    _audioHandler.onLevelsChanged = null;
    scrollController.removeListener(onScrollChanged);
    TtsAudioService.activeText.removeListener(_onSpeechPlaybackChanged);
    TtsAudioService.phase.removeListener(_onSpeechPlaybackChanged);
    composerController.removeListener(_onComposerDraftChanged);
    if (_draftsOn) unawaited(_draftAutosave.flush());
    _draftAutosave.dispose();
    _composerCaretFollower.dispose();
    composerController.dispose();
    scrollController.dispose();
    _composerScrollController.dispose();
    composerFocusNode.dispose();
    _rawKeyboardListenerFocusNode.dispose();
    _messageSelectionFocusNode.dispose();
    _animCtrl.dispose();
    unawaited(_audioHandler.dispose());
    persistenceHandler.dispose();
    ModelSelectionDropdown.selectedModelListenable.removeListener(
      _modelSelectionListener,
    );
    _voice?.dispose();
    super.dispose();
  }

  void _loadChatById(String? chatId) {
    _pendingWorkspaceId = null;
    // The regenerate seed belongs to the chat we are leaving. If that chat's
    // turn is still running it keeps going in the background, so hand the seed
    // over instead of dropping it — otherwise the background completion cannot
    // fold and the previous answer is lost from the pager.
    stashVariantSeedForBackground();
    if (kDebugMode) {
      debugPrint('');
    }
    if (kDebugMode) {
      debugPrint(
        '┌─────────────────────────────────────────────────────────────',
      );
    }
    if (kDebugMode) {
      debugPrint('│ 📂 [LOAD-CHAT-DESKTOP] _loadChatById called');
    }
    if (kDebugMode) {
      debugPrint('│ 📂 [LOAD-CHAT-DESKTOP] chatId param: $chatId');
    }
    if (kDebugMode) {
      debugPrint(
        '│ 📂 [LOAD-CHAT-DESKTOP] Current _activeChatId: $_activeChatId',
      );
    }
    if (kDebugMode) {
      debugPrint(
        '└─────────────────────────────────────────────────────────────',
      );
    }

    // BACKGROUND STREAMING: If current chat is streaming, snapshot messages
    // to StreamingManager before switching away. This allows the stream to
    // continue in background and persist correctly when complete.
    if (_activeChatId != null &&
        (_streamingManager.isStreaming(_activeChatId!) ||
            _isSendingForChat(_activeChatId!))) {
      final messagesCopy = _messages
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      _streamingManager.setBackgroundMessages(
        _activeChatId!,
        messagesCopy,
        modelId: selectedModelId,
        provider: selectedProviderSlug,
      );
      if (kDebugMode) {
        debugPrint(
          '│ 📦 [LOAD-CHAT-DESKTOP] Snapshotted ${messagesCopy.length} messages for background stream: $_activeChatId',
        );
      }
    }

    // CRITICAL: Update _activeChatId SYNCHRONOUSLY before any async work
    // This ensures didUpdateWidget always sees the correct value when comparing
    // chatIdToSave with _activeChatId for persist logic
    _activeChatId = chatId;
    // If we are returning to a chat whose regenerate was still running in the
    // background, re-arm its seed so the now-foreground final answer folds
    // through the normal path.
    restoreVariantSeedForChat(chatId);
    if (chatId != null) {
      unawaited(
        MultiplexSession.openForChat(chatId).catchError((e) {
          if (kDebugMode) {
            debugPrint('⚠️ MultiplexSession.openForChat failed: $e');
          }
        }),
      );
    }

    _messageRenderCache.clear();
    _rowExtents.clear();
    _rowMemo.clear();

    // Synchronous fast path: if the requested chat is already fully cached,
    // populate inline without entering async / showing the spinner. This
    // eliminates the one-frame loading flash when switching between cached
    // chats. We still toggle the global isLoadingChat flag so sidebar
    // rate-limiting sees the transition, but the false-flip happens
    // synchronously inside _applyLoadedChat.
    if (chatId != null) {
      final StoredChat? cached = ChatStorageService.getChatById(chatId);
      if (cached != null && cached.isFullyLoaded) {
        if (kDebugMode) {
          debugPrint(
            '│ ⚡ [LOAD-CHAT-DESKTOP] Sync fast path for $chatId (${cached.messages.length} msgs)',
          );
        }
        ChatStorageService.isLoadingChat = true;
        _applyLoadedChat(cached, chatId);
        return;
      }
    }

    // CRITICAL: Set global loading lock to prevent rapid chat switching
    // Sidebar checks this flag before allowing chat selection
    ChatStorageService.isLoadingChat = true;

    // Show loading indicator immediately
    setState(() {
      _isLoadingChat = true;
    });

    // Use async function to handle lazy loading
    _loadChatByIdAsync(chatId);
  }

  /// Apply a fully-loaded [StoredChat] to UI state synchronously. Rebuilds
  /// `_messages`, runs stale-tool-call recovery, splices in any buffered
  /// streaming content, and flips both the local and global loading flags
  /// off in a single `setState`.
  ///
  /// Assumes `_activeChatId` has already been set to [chatId] by the caller
  /// and `MultiplexSession.openForChat` has been triggered.
  void _applyLoadedChat(StoredChat storedChat, String chatId) {
    if (!mounted) return;
    _migrateLegacyVoiceHistory(chatId);

    // Build the new message list synchronously. We deliberately do not yield
    // mid-loop here (unlike the async _populateMessagesFromStoredChat path)
    // because this fast path is only reached when the chat is already
    // resident in cache — mapping is cheap and a sync apply avoids the
    // loading flash.
    final List<Map<String, String>> mappedMessages = storedChat.messages
        .map(_messageToRawMap)
        .toList();

    // Stale-tool-call recovery (skip while a stream is in flight or just
    // completed — the streaming flow handles its own finalization).
    var recoveredStaleCalls = false;
    if (!_streamingManager.isStreaming(chatId) &&
        !_streamingManager.hasCompletedStream(chatId)) {
      for (final message in mappedMessages) {
        if (ChatUiHelpers.finalizeStaleToolCallsInRawMessage(message)) {
          recoveredStaleCalls = true;
        }
      }
    }

    // Splice buffered streaming content (if any) into the freshly-built list
    // before it lands in _messages.
    final bool desktopChatIsStreaming = _streamingManager.isStreaming(chatId);
    final bool desktopChatHasCompleted = _streamingManager.hasCompletedStream(
      chatId,
    );
    if (desktopChatIsStreaming || desktopChatHasCompleted) {
      // Prefer the background snapshot — captured at stream start with the
      // placeholder appended and live buffer overlaid. Cache copy can be
      // missing the placeholder if user switched within the snapshot-flush
      // window. Falls back to in-place splice when no snapshot exists.
      final bgMessages = _streamingManager.getBackgroundMessages(chatId);
      if (bgMessages != null && bgMessages.isNotEmpty) {
        mappedMessages
          ..clear()
          ..addAll(
            bgMessages.map((m) {
              final converted = <String, String>{};
              m.forEach((key, value) {
                if (value == null) return;
                converted[key] = value is String ? value : value.toString();
              });
              return converted;
            }),
          );
        if (desktopChatHasCompleted) {
          _streamingManager.consumeCompletedStream(chatId);
        }
      } else {
        final bufferedContent = _streamingManager.getBufferedContent(chatId);
        final bufferedReasoning = _streamingManager.getBufferedReasoning(
          chatId,
        );
        final streamingIndex = _streamingManager.getStreamingMessageIndex(
          chatId,
        );

        if (streamingIndex != null && streamingIndex < mappedMessages.length) {
          mappedMessages[streamingIndex]['text'] =
              bufferedContent ?? 'Thinking...';
          mappedMessages[streamingIndex]['reasoning'] = bufferedReasoning ?? '';
          if (desktopChatHasCompleted) {
            _streamingManager.consumeCompletedStream(chatId);
          }
        }
      }
    }

    // Clear global loading lock — chat is fully ready.
    ChatStorageService.isLoadingChat = false;

    // Stop any active recording when switching chats.
    _stopAudioRecordingForNavigation();

    setState(() {
      _rowMemo.clear();
      _messages
        ..clear()
        ..addAll(mappedMessages);
      _isLoadingChat = false;
      _isSending = _isStreaming; // Reset sending state based on current chat
      showScrollToBottom = false;
    });

    // Instant visibility — no fade-in for cached chats.
    _animCtrl.value = 1.0;

    if (recoveredStaleCalls) {
      _persistChatWithId(chatId);
    }

    scrollChatToBottom(animate: false, force: true);
    Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
    // The cached fast path ends here, not in [_loadChatByIdAsync]: a
    // follow-up parked for this chat goes out from here too.
    unawaited(_restoreParkedFollowUp(chatId));
  }

  Future<void> _loadChatByIdAsync(String? chatId) async {
    if (!mounted) return;
    final stopwatch = Stopwatch()..start();
    var lazyLoaded = false;
    var lazyLoadMs = 0;
    var mapMs = 0;

    // CRITICAL: Check for stale load - if user switched to another chat
    // while waiting, abort this load
    if (_activeChatId != chatId) {
      if (kDebugMode) {
        debugPrint('│ ⚠️ [LOAD-CHAT-DESKTOP] Stale load detected, aborting');
      }
      if (kDebugMode) {
        debugPrint(
          '│ ⚠️ [LOAD-CHAT-DESKTOP] Expected: $chatId, Current: $_activeChatId',
        );
      }
      return;
    }

    if (chatId == null) {
      // New chat - clear everything
      if (kDebugMode) {
        debugPrint(
          '│ 📂 [LOAD-CHAT-DESKTOP] chatId is NULL - clearing for new chat',
        );
      }
      _messages.clear();
      _rowMemo.clear();
      _animCtrl.reset();
      _fileHandler.attachedFiles.clear();
      messageActionsHandler.cancelEdit();
    } else {
      // Find chat by ID
      StoredChat? storedChat = ChatStorageService.getChatById(chatId);

      if (storedChat != null) {
        // LAZY LOADING: Check if chat is fully loaded
        if (!storedChat.isFullyLoaded) {
          if (kDebugMode) {
            debugPrint(
              '│ 📂 [LOAD-CHAT-DESKTOP] Chat $chatId not fully loaded, fetching...',
            );
          }
          final lazyStopwatch = Stopwatch()..start();
          storedChat = await ChatStorageService.loadFullChat(chatId);
          lazyStopwatch.stop();
          lazyLoadMs = lazyStopwatch.elapsedMilliseconds;
          lazyLoaded = true;

          // Check for stale load again after async operation
          if (!mounted || _activeChatId != chatId) {
            if (kDebugMode) {
              debugPrint(
                '│ ⚠️ [LOAD-CHAT-DESKTOP] Stale after lazy load, aborting',
              );
            }
            return;
          }
        }

        if (storedChat != null && storedChat.isFullyLoaded) {
          if (kDebugMode) {
            debugPrint(
              '│ 📂 [LOAD-CHAT-DESKTOP] FOUND chat $chatId with ${storedChat.messages.length} messages',
            );
          }

          final mapStopwatch = Stopwatch()..start();
          final bool applied = await _populateMessagesFromStoredChat(
            storedChat,
            chatId,
          );
          mapStopwatch.stop();
          mapMs = mapStopwatch.elapsedMilliseconds;
          if (!applied) return;
          _migrateLegacyVoiceHistory(chatId);

          final bool shouldRecoverStaleToolCalls =
              !_streamingManager.isStreaming(chatId) &&
              !_streamingManager.hasCompletedStream(chatId);
          if (shouldRecoverStaleToolCalls) {
            var recoveredStaleCalls = false;
            for (final message in _messages) {
              if (ChatUiHelpers.finalizeStaleToolCallsInRawMessage(message)) {
                recoveredStaleCalls = true;
              }
            }
            if (recoveredStaleCalls) {
              _persistChatWithId(chatId);
            }
          }
          // Instant visibility
          _animCtrl.value = 1.0;
        } else {
          // Chat load failed - treat as new chat
          if (kDebugMode) {
            debugPrint('│ ⚠️ [LOAD-CHAT-DESKTOP] Chat $chatId load failed!');
          }
          _messages.clear();
          _rowMemo.clear();
          _animCtrl.reset();
          _fileHandler.attachedFiles.clear();
          messageActionsHandler.cancelEdit();
          _activeChatId = null;
        }
      } else {
        // Chat not found - treat as new chat
        if (kDebugMode) {
          debugPrint('│ ⚠️ [LOAD-CHAT-DESKTOP] Chat $chatId NOT FOUND!');
        }
        if (kDebugMode) {
          debugPrint(
            '│ ⚠️ [LOAD-CHAT-DESKTOP] Available chats: ${ChatStorageService.savedChats.map((c) => c.id).take(5).toList()}...',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '│ ⚠️ [LOAD-CHAT-DESKTOP] Treating as new chat, setting _activeChatId = null',
          );
        }
        _messages.clear();
        _rowMemo.clear();
        _animCtrl.reset();
        _fileHandler.attachedFiles.clear();
        messageActionsHandler.cancelEdit();
        _activeChatId = null;
      }
    }

    if (!mounted) return;

    // If this chat is streaming or has completed stream data, restore buffered content
    final bool desktopChatIsStreaming =
        _activeChatId != null && _streamingManager.isStreaming(_activeChatId!);
    final bool desktopChatHasCompleted =
        _activeChatId != null &&
        _streamingManager.hasCompletedStream(_activeChatId!);

    if (_activeChatId != null &&
        (desktopChatIsStreaming || desktopChatHasCompleted)) {
      // Prefer the background snapshot — see fast-path branch for rationale.
      final bgMessages = _streamingManager.getBackgroundMessages(
        _activeChatId!,
      );
      if (bgMessages != null && bgMessages.isNotEmpty) {
        _rowMemo.clear();
        _messages
          ..clear()
          ..addAll(
            bgMessages.map((m) {
              final converted = <String, String>{};
              m.forEach((key, value) {
                if (value == null) return;
                converted[key] = value is String ? value : value.toString();
              });
              return converted;
            }),
          );
        if (desktopChatHasCompleted) {
          _streamingManager.consumeCompletedStream(_activeChatId!);
        }
      } else {
        final bufferedContent = _streamingManager.getBufferedContent(
          _activeChatId!,
        );
        final bufferedReasoning = _streamingManager.getBufferedReasoning(
          _activeChatId!,
        );
        final streamingIndex = _streamingManager.getStreamingMessageIndex(
          _activeChatId!,
        );

        if (streamingIndex != null && streamingIndex < _messages.length) {
          _messages[streamingIndex]['text'] = bufferedContent ?? 'Thinking...';
          _messages[streamingIndex]['reasoning'] = bufferedReasoning ?? '';
          if (desktopChatHasCompleted) {
            _streamingManager.consumeCompletedStream(_activeChatId!);
          }
        }
      }
    }

    // CRITICAL: Clear global loading lock - chat is now fully loaded
    ChatStorageService.isLoadingChat = false;

    // Stop any active recording when switching chats
    _stopAudioRecordingForNavigation();
    setState(() {
      _isLoadingChat = false;
      _isSending = _isStreaming; // Reset sending state based on current chat
      showScrollToBottom = false;
    });
    scrollChatToBottom(animate: false, force: true);
    Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
    // A follow-up typed during a turn that the app did not live to send.
    final String? loadedId = _activeChatId;
    if (loadedId != null) unawaited(_restoreParkedFollowUp(loadedId));
    stopwatch.stop();
    unawaited(
      DiagnosticsLogService.timing(
        'chat_ui',
        'load_chat_ui',
        stopwatch.elapsedMilliseconds,
        data: {
          'messages': _messages.length,
          'lazy_loaded': lazyLoaded,
          'lazy_load_ms': lazyLoadMs,
          'map_ms': mapMs,
        },
      ),
    );
  }

  Future<bool> _populateMessagesFromStoredChat(
    StoredChat storedChat,
    String chatId,
  ) async {
    const int yieldEvery = 40;
    final mappedMessages = <Map<String, String>>[];
    for (int i = 0; i < storedChat.messages.length; i++) {
      if (!mounted || _activeChatId != chatId) {
        return false;
      }
      mappedMessages.add(_messageToRawMap(storedChat.messages[i]));
      if (i > 0 && i % yieldEvery == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (!mounted || _activeChatId != chatId) {
      return false;
    }
    _rowMemo.clear();
    _messages
      ..clear()
      ..addAll(mappedMessages);
    return true;
  }

  Map<String, String> _messageToRawMap(ChatMessage message) =>
      ChatUiHelpers.messageToRawMap(message);

  /// Returns the current messages list for debug export.
  @override
  List<Map<String, String>> get debugMessages =>
      _messages.map((m) => Map<String, String>.from(m)).toList();

  /// Current resolved system prompt (workspace or user default). Debug only.
  String? get debugSystemPrompt => _systemPrompt;

  /// Current model id used for outgoing requests. Debug only.
  @override
  String get debugModelId => selectedModelId;

  /// Current provider slug used for outgoing requests. Debug only.
  @override
  String? get debugProviderSlug => selectedProviderSlug;

  /// Current workspace id, if any. Debug only.
  @override
  String? get debugWorkspaceId => _selectedWorkspaceId;

  /// Whether reasoning is enabled for the active mode. Debug only.
  bool get debugReasoningEnabled =>
      reasoningEffort != ChatModeService.reasoningOff;

  /// Effort actually sent with each request — shown in the debug export,
  /// where "true/false" hid which of the two modes was running.
  @override
  String get debugReasoningEffort => reasoningEffort;

  /// Current active chat id. Debug only.
  @override
  String? get debugActiveChatId => _activeChatId;

  void newChat() {
    _pendingWorkspaceId = null;
    // Preserve the seed for a still-running turn on the chat we are leaving so
    // its background completion can still fold (mirrors _loadChatById).
    stashVariantSeedForBackground();
    WorkspaceStorageService.selectedWorkspaceId = null;

    // Capture current chat data for background persistence
    final chatIdToSave = _activeChatId;
    final messagesToSave = _messages.isNotEmpty
        ? _messages.map((m) => Map<String, dynamic>.from(m)).toList()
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
      _messages.clear();
      _rowMemo.clear();
      _animCtrl.reset();
      _activeChatId = null;
      _isSending = false; // Reset for new chat
      _fileHandler.attachedFiles.clear();
      messageActionsHandler.cancelEdit();
    });

    // Notify parent that we're now on a new chat (null ID)
    widget.onChatIdChanged(null);
    scrollChatToBottom(force: true);
    Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());

    // Persist old chat in background (don't await)
    // CRITICAL: Use silent=true to prevent persistence handler from changing
    // _activeChatId or calling widget.onChatIdChanged - we're now on a NEW chat!
    // Sidebar auto-updates via ChatStorageService.changes stream
    //
    // Also: skip persisting if the old chat was just deleted. Without this,
    // `_handleChatDeleted` → `newChat()` would schedule a save of the chat
    // we just removed, and any race against the persistence handler's own
    // `wasRecentlyDeleted` guard could resurrect it in Supabase.
    if (messagesToSave != null &&
        chatIdToSave != null &&
        !ChatStorageState.wasRecentlyDeleted(chatIdToSave)) {
      unawaited(
        persistenceHandler.persistChat(
          messages: messagesToSave
              .map((m) => Map<String, String>.from(m))
              .toList(),
          chatId: chatIdToSave,
          silent: true,
          // A turn still running there writes the cloud when it ends.
          commit: !oldChatTurnRunning,
        ),
      );
    }
  }

  /// Start a new chat with a specific assistant.
  /// The workspace's system prompt will replace the user's global prompt,
  /// and the chat will be linked to the workspace after the first message.
  void newChatWithWorkspace(String assistantId) {
    newChat();

    _pendingWorkspaceId = assistantId;
    WorkspaceStorageService.selectedWorkspaceId = assistantId;

    if (kDebugMode) {
      debugPrint('[NEW-CHAT] Starting chat with workspace: $assistantId');
    }
  }

  Future<void> _loadSystemPrompt() async {
    try {
      final systemPrompt =
          await UserPreferencesService.loadSystemPromptForMount(
            reuseCached: widget.agentsThread,
          );
      if (!mounted) return;
      setState(() {
        _systemPrompt = systemPrompt;
      });
      if (systemPrompt != null && systemPrompt.isNotEmpty) {
        if (kDebugMode) {
          debugPrint('Loaded system prompt: ${systemPrompt.length} characters');
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading system prompt: $e');
      }
    }
  }

  /// Resolve the workspace for the current chat, if any.
  /// Checks pending workspace first, then looks up by chat ID.
  Workspace? _resolveWorkspaceForCurrentChat() {
    if (_pendingWorkspaceId != null) {
      return WorkspaceStorageService.getWorkspace(_pendingWorkspaceId!);
    }
    final chatId = _activeChatId ?? ChatStorageService.selectedChatId;
    if (chatId != null) {
      return WorkspaceStorageService.getWorkspaceForChat(chatId);
    }
    return null;
  }

  Future<String?> _resolveSystemPromptForSend() async {
    // Check if this chat belongs to an assistant.
    // If so, use the assistant's system prompt instead of the user's global one.
    final workspace = _resolveWorkspaceForCurrentChat();

    String? basePrompt;
    if (workspace != null && workspace.hasCustomPrompt) {
      // Workspace's system prompt REPLACES the user's global prompt and Soul.
      basePrompt = workspace.customSystemPrompt;
      if (kDebugMode) {
        debugPrint(
          '[WORKSPACE] Using system prompt from "${workspace.name}" '
          '(${basePrompt!.length} chars)',
        );
      }
    } else {
      // Normal flow: load user's global system prompt.
      try {
        basePrompt = await UserPreferencesService.loadSystemPrompt();
        if (mounted) {
          setState(() {
            _systemPrompt = basePrompt;
          });
        } else {
          _systemPrompt = basePrompt;
        }
      } catch (error) {
        if (kDebugMode) {
          debugPrint('Error resolving system prompt for send: $error');
        }
        basePrompt = _systemPrompt;
      }
    }

    var resolvedPrompt = basePrompt;

    // If a workspace is active, prepend workspace context
    if (_selectedWorkspaceId != null) {
      try {
        final projectContext =
            await WorkspaceMessageService.buildProjectSystemMessage(
              _selectedWorkspaceId!,
            );
        // Combine workspace context with user's system prompt
        if (resolvedPrompt != null && resolvedPrompt.isNotEmpty) {
          resolvedPrompt =
              '$projectContext\n\n---\n\nAdditional User Instructions:\n$resolvedPrompt';
        } else {
          resolvedPrompt = projectContext;
        }
      } catch (error) {
        if (kDebugMode) {
          debugPrint('Error building workspace system message: $error');
        }
        // Fall back to base prompt if workspace context fails
      }
    }

    // Inject active artifact context for this chat (when feature is enabled).
    if (kFeatureArtifacts) {
      final chatId = _activeChatId ?? ChatStorageService.selectedChatId;
      if (chatId != null && chatId.isNotEmpty) {
        try {
          final artifactContext =
              await ArtifactContextService.buildArtifactsSystemMessage(chatId);
          if (artifactContext != null && artifactContext.isNotEmpty) {
            if (resolvedPrompt != null && resolvedPrompt.isNotEmpty) {
              resolvedPrompt = '$artifactContext\n\n---\n\n$resolvedPrompt';
            } else {
              resolvedPrompt = artifactContext;
            }
          }
        } catch (error) {
          if (kDebugMode) {
            debugPrint('Error building artifact system message: $error');
          }
        }
      }
    }

    return resolvedPrompt;
  }

  // State for drag and drop
  bool _isDraggingFiles = false;

  void _stopAudioRecordingForNavigation() {
    if (!_audioHandler.isMicActive) return;
    unawaited(_audioHandler.stopRecording());
  }

  Future<void> _handleMicTap() async {
    // No level callback and no redraw timer: the level meter listens to
    // `_audioHandler.levelsListenable` and repaints alone (CHAT-246). The
    // screen rebuilds only when recording starts or stops.
    final change = await _audioHandler.toggleRecording(
      accessToken: SupabaseService.auth.currentSession?.accessToken,
    );
    if (!mounted) return;
    setState(() {});

    if (change == AudioRecordingChange.failed) {
      showSnackBar(AppLocalizations.of(context)!.micAccessFailed);
    }
    if (kDebugMode) {
      debugPrint('Mic button toggled: ${_audioHandler.isMicActive}');
    }
  }

  Future<void> _handleAudioSend() async {
    if (!_audioHandler.isMicActive || _audioHandler.isTranscribingAudio) return;

    bool sessionLookupFailed = false;
    final result = await _audioHandler.stopAndTranscribe(
      apiService: _chatApiService,
      getAccessToken: () async {
        final session = SupabaseService.auth.currentSession;
        if (session != null) return session.accessToken;
        sessionLookupFailed = true;
        return null;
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
        await _queueVoiceRecording(saved, result.durationMs);
        return;
      }
      if (sessionLookupFailed) {
        showSnackBar(AppLocalizations.of(context)!.sessionExpired);
        return;
      }
      if (!sessionLookupFailed) {
        showSnackBar(
          result.error ?? AppLocalizations.of(context)!.transcriptionFailed,
        );
      }
      return;
    }

    if (result.text != null && result.text!.isNotEmpty) {
      // When editing, the transcription must go through the edit-submit path,
      // which guards on `_isSending` — so do NOT pre-set the flag in that case
      // or the submit would bail. _sendMessage() sets the flag itself.
      final bool editing = messageActionsHandler.isEditing;
      setState(() {
        composerController.text = result.text!;
        composerController.selection = TextSelection.fromPosition(
          TextPosition(offset: result.text!.length),
        );
        // Set sending flag instantly so loading indicator shows without gap
        if (widget.autoSendVoiceTranscription && !editing) {
          _isSending = true;
        }
      });

      // If auto-send is enabled, send the message immediately. Route through
      // sendOrSubmitEdit so a transcription produced while editing replaces the
      // edited message (and truncates below) instead of appending a new one.
      if (widget.autoSendVoiceTranscription) {
        await sendOrSubmitEdit();
      } else {
        // Otherwise, focus the text field so user can review before sending
        Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
      }
    }
  }

  /// ask_user questions the reader skipped: the seat gives way to the
  /// composer, and the bubble's option chips stay as the way back.
  final Set<String> _skippedQuestionIds = <String>{};

  /// The open ask_user question of a plain chat: the last answer asked it,
  /// no turn runs, and the reader did not skip it. Agents threads bring
  /// their own card ([ChukChatUIDesktop.composerSeat]).
  AgentsQuestionRequest? _openChatQuestion() {
    if (widget.agentsThread || _messages.isEmpty) return null;
    if (_isStreaming || _isSending || _activeSendOperationId != null) {
      return null;
    }
    if (messageActionsHandler.isEditing) return null;
    final int index = _messages.length - 1;
    final String sender = _messages[index]['sender'] ?? '';
    if (sender != 'ai' && sender != 'assistant') return null;
    final MessageRenderData data = _messageRenderCache.build(
      messages: _messages,
      index: index,
      isStreaming: false,
    );
    final ToolCall? call = lastCompletedAskUser(
      data.toolCalls,
      data.contentBlocks,
    );
    if (call == null || _skippedQuestionIds.contains(call.id)) return null;
    return askUserRequestFor(call);
  }

  /// The question card in the composer's seat, or null for the composer.
  Widget? _buildQuestionSeat() {
    final AgentsQuestionRequest? request = _openChatQuestion();
    if (request == null) return null;
    return ChatQuestionSeat(
      request: request,
      dense: true,
      onAnswer: (String text) {
        // The answer goes out as given; a draft in the composer stays.
        unawaited(_sendMessage(voiceText: text));
      },
      onSkip: () {
        setState(() => _skippedQuestionIds.add(request.questionId));
        composerFocusNode.requestFocus();
      },
    );
  }

  /// Returns a callback for the ask_user interactive buttons if [index] is
  /// the last AI message, is not streaming, and contains a completed
  /// ask_user tool call. Otherwise returns null.
  ValueChanged<String>? _askUserCallbackForIndex(
    int index,
    MessageRenderData data,
  ) {
    // Only the very last message, and only AI messages, and only when idle.
    if (data.isUser || data.isStreamingMessage || _isStreaming || _isSending) {
      return null;
    }
    if (index != _messages.length - 1) {
      return null;
    }

    if (!ChatUiHelpers.hasCompletedTool(data, 'ask_user')) return null;
    // The open question sits in the composer's seat; the chips come back
    // once the reader skipped it.
    if (_openChatQuestion() != null) return null;

    return (String answer) {
      composerController.text = answer;
      _sendMessage();
    };
  }

  /// Sends the message an OpenUI view composed (a button, a follow-up, a
  /// form submit) as a user message in this chat. It goes the way a voice
  /// task goes: no attachments, and the reader's draft stays in the
  /// composer. While an answer is still on the way, it waits.
  void _sendOpenUiMessage(String text) {
    if (text.trim().isEmpty) return;
    if (_isSending || _isStreaming || _activeSendOperationId != null) {
      showSnackBar(AppLocalizations.of(context)!.openUiPleaseWait);
      return;
    }
    unawaited(_sendMessage(voiceText: text));
  }

  /// Returns a callback for the inline MCP Connect card if [index] is the last
  /// AI message, is idle, and contains a completed request_mcp_server call.
  /// The callback resumes the same conversation with a fresh send, exactly
  /// like the ask_user resume — the rebuilt prompt now lists the server as
  /// connected, so the model continues with its tools available.
  ValueChanged<String>? _connectMcpCallbackForIndex(
    int index,
    MessageRenderData data,
  ) {
    if (data.isUser || data.isStreamingMessage || _isStreaming || _isSending) {
      return null;
    }
    if (index != _messages.length - 1) {
      return null;
    }

    if (!ChatUiHelpers.hasCompletedTool(data, 'request_mcp_server')) {
      return null;
    }

    return (String id) {
      final name = catalogueEntryById(id)?.name ?? 'the';
      composerController.text =
          'Connected the $name server — its tools are now available. '
          'Continue with what I asked.';
      _sendMessage();
    };
  }

  /// Continues an interrupted assistant row without adding a synthetic user
  /// bubble. The partial answer stays in history and seeds the new stream.
  Future<void> _continueGenerationAt(int aiIndex) async {
    if (_isStreaming || _isSending) {
      showSnackBar('Please wait');
      return;
    }
    final request = ChatUiHelpers.prepareContinuation(
      messages: _messages,
      messageIndex: aiIndex,
      fallbackModelId: selectedModelId,
      fallbackProvider: selectedProviderSlug,
    );
    if (request == null) {
      showSnackBar('Nothing to continue from');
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
    );
  }

  late final Listenable _continueDockListenable = Listenable.merge(<Listenable>[
    composerController,
    _followUps.queue,
  ]);

  /// The composer's Continue row (turn_continuation.dart). It follows the
  /// draft and the queue, so typing hides it at once.
  Widget _buildContinueDock({double trailingInset = 0}) {
    return ListenableBuilder(
      listenable: _continueDockListenable,
      builder: (BuildContext context, _) => ContinueDock(
        trailingInset: trailingInset,
        visible: TurnContinuation.eligible(
          messages: _messages,
          busy: composerBusy,
          hasDraft: composerController.text.trim().isNotEmpty,
          hasAttachments: _fileHandler.attachedFiles.isNotEmpty,
          hasQueued: _followUps.queue.items.isNotEmpty,
          agentsThread: ChatOrigin.isAgentsThread(_activeChatId),
        ),
        onContinue: () => _continueGenerationAt(_messages.length - 1),
      ),
    );
  }

  @override
  bool rebuildStreamWindow(String chatId, int index) {
    if (!mounted ||
        !StreamWindowGuard.mayRebuild(
          chatId,
          'row $index of ${_messages.length} is not the answer',
        )) {
      return false;
    }
    final List<Map<String, String>>? rows = StreamWindowGuard.rebuildFrom(
      _streamingManager.getBackgroundMessages(chatId),
      index,
    );
    if (rows == null) return false;
    setState(() {
      _messages
        ..clear()
        ..addAll(rows);
      _messageRenderCache.clear();
      _rowMemo.clear();
    });
    return true;
  }

  List<MessageBubbleAction> _buildMessageActionsForIndex(
    int index,
    MessageRenderData data,
  ) {
    if (!isValidMessageIndex(index)) {
      return const <MessageBubbleAction>[];
    }

    final Map<String, String> rawMessage = _messages[index];
    final String messageText = rawMessage['text'] ?? '';

    final actions = messageActionsHandler.buildActionsForMessage(
      index: index,
      messageText: messageText,
      isUser: data.isUser,
      isStreaming: data.isStreamingMessage,
      onEdit: editMessageAt,
      onResendMessage: resendMessageAt,
      onBranch: branchFromIndex,
      failed:
          isTurnError(rawMessage) ||
          data.status == ChatMessageStatus.interrupted,
      agentsThread: ChatOrigin.isAgentsThread(_activeChatId),
    );
    return withReadAloudAction(
      actions,
      messageText: messageText,
      isUser: data.isUser,
      isStreaming: data.isStreamingMessage,
      activeText: TtsAudioService.activeText.value,
      phase: TtsAudioService.phase.value,
      onSpeak: _speakMessage,
    );
  }

  void _onSpeechPlaybackChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _speakMessage(String text) async {
    try {
      await TtsAudioService.speak(text);
    } on Object catch (error) {
      if (mounted) showSnackBar(error.toString());
    }
  }

  void _migrateLegacyVoiceHistory(String chatId) {
    // Schedule after the synchronous load so cached chats still paint at once.
    unawaited(
      Future<void>(() async {
        if (!mounted || _activeChatId != chatId) return;
        final migrated = await VoiceTranscriptMigration.shared.migrate(chatId);
        if (!mounted || _activeChatId != chatId || migrated == null) return;
        setState(() {
          final ids = {for (final row in _messages) row['messageId']};
          for (final message in migrated.messages) {
            final id = message.messageId;
            if (id == null || !id.startsWith('voice:') || !ids.add(id)) {
              continue;
            }
            _messages.add(ChatUiHelpers.messageToRawMap(message));
          }
        });
      }),
    );
  }

  void _appendVoiceTurns(List<VoiceTurn> turns) {
    if (!mounted || turns.isEmpty || _activeChatId == null) return;
    setState(() {
      for (final VoiceTurn turn in turns) {
        final String id = voiceTurnMessageId(turn);
        final int existing = _messages.indexWhere(
          (row) => row['messageId'] == id,
        );
        final row = <String, String>{
          'sender': turn.isUser ? 'user' : 'ai',
          'text': turn.text,
          if (turn.playbackMetadata != null)
            'voicePlayback': turn.playbackMetadata!,
          'messageId': id,
          'sentAt': turn.at.toUtc().toIso8601String(),
        };
        if (existing < 0) {
          _messages.add(row);
        } else {
          _messages[existing] = {..._messages[existing], ...row};
        }
      }
    });
    if (_voiceChatId == _activeChatId) {
      // Ordinary rows now own the chat; keep its existing workspace link.
      _voiceChatId = null;
      _voiceWorkspaceId = null;
    }
    scrollChatToBottom(force: true);
    unawaited(persistChat());
  }

  // ---------------------------------------------------------------------------
  // Answer-version pager (OpenAI-style ‹ k/n › on regenerated answers).
  // ---------------------------------------------------------------------------

  // RegenVariantSeedMixin hook: the seed logic is shared with mobile; this
  // State only has to name the chat that owns the visible message list.
  @override
  String? get variantActiveChatId => _activeChatId;

  List<MessageBubbleAction> _buildUserMessageActionsForIndex(
    int index,
    MessageRenderData data,
  ) {
    if (!isValidMessageIndex(index) || !data.isUser) {
      return const <MessageBubbleAction>[];
    }
    final String messageText = (_messages[index]['text'] ?? '');
    return messageActionsHandler.buildUserMessageActions(
      index: index,
      messageText: messageText,
      onEdit: editMessageAt,
      forkFromHere: agentsForkAction(context, _activeChatId, _messages[index]),
    );
  }

  /// Wraps the composer text field so that any `PasteTextIntent` (Cmd+V,
  /// Ctrl+V, macOS dictation Cmd+V, external dictation tools like WhisperFlow,
  /// context-menu paste) is routed to our smart-paste handler, which supports
  /// image pastes and long-text-as-attachment. Flutter's default
  /// `PasteTextAction` is marked overridable, so this `Actions` override wins
  /// over the built-in behavior. Skipped on web because `handleSmartPaste`
  /// relies on `dart:io` APIs (File, Directory, Pasteboard).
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
    if (_messages.isEmpty) return;
    await persistenceHandler.persistChat(
      messages: _messages.map((m) => Map<String, String>.from(m)).toList(),
      chatId: _activeChatId,
      waitForCompletion: waitForCompletion,
      commit: commit,
    );
  }

  /// Persist chat with a specific chatId (for background streaming to correct chat)
  /// A recording that could not be transcribed now: a voice bubble that
  /// waits, and a voice row in the outbox (docs/OFFLINE_SEND.md).
  Future<void> _queueVoiceRecording(String path, int? durationMs) async {
    final bool isNewChat = _activeChatId == null;
    _activeChatId ??= _uuid.v4();
    final String chatId = _activeChatId!;
    final String modelId = selectedModelId;
    final String provider = selectedProviderSlug ?? '';
    // The chat as it is now: the awaits below may see a chat switch.
    final List<Map<String, String>> before = _messages
        .map(Map<String, String>.from)
        .toList();
    final String? systemPrompt = await _resolveSystemPromptForSend();
    String queueId;
    try {
      queueId = await OfflineSendCoordinator.enqueueVoice(
        OfflineSendPayload(
          chatId: chatId,
          messageText: '',
          modelId: modelId,
          providerSlug: provider,
          systemPrompt: systemPrompt,
          reasoningEffort: clampedReasoningEffort(modelId, provider),
          voicePath: path,
          voiceDurationMs: durationMs,
          autoSend: widget.autoSendVoiceTranscription,
        ),
        kick: NetworkStatusService.isOnline,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Desktop-Voice] enqueue failed: ${e.runtimeType}');
      }
      if (mounted) {
        showSnackBar(AppLocalizations.of(context)!.transcriptionFailed);
      }
      return;
    }
    final Map<String, String> bubble = OfflineSendBridge.voiceBubble(
      queueId: queueId,
      durationMs: durationMs,
      modelId: modelId,
      provider: provider,
    );
    final List<Map<String, String>>? offScreen =
        OfflineSendBridge.voiceBubbleOffScreen(
          chatId: chatId,
          activeChatId: _activeChatId,
          mounted: mounted,
          before: before,
          bubble: bubble,
        );
    if (offScreen != null) {
      // Another chat is on screen now: the bubble goes into the chat that
      // started the queue, never into the list on screen.
      _persistChatWithIdAndMessages(chatId, offScreen);
      return;
    }
    setState(() => _messages.add(bubble));
    _persistChatWithId(chatId);
    if (isNewChat) widget.onChatIdChanged(chatId);
    scrollChatToBottom(force: true);
  }

  void _persistChatWithId(String chatId, {bool commit = true}) {
    if (_messages.isEmpty) return;
    unawaited(
      persistenceHandler.persistChat(
        messages: _messages.map((m) => Map<String, String>.from(m)).toList(),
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

  /// The chat on screen got its id: its first save (`onChatIdAssigned`) or
  /// a voice call started from a new chat.
  void _adoptAssignedChatId(String chatId) {
    if (!mounted || _activeChatId == chatId) return;
    setState(() {
      _activeChatId = chatId;
    });
    widget.onChatIdChanged(chatId);
    unawaited(
      MultiplexSession.openForChat(chatId).catchError((e) {
        if (kDebugMode) {
          debugPrint('⚠️ MultiplexSession.openForChat failed: $e');
        }
      }),
    );
  }

  /// A voice call from a chat with no id yet. The chat gets its id the way
  /// the first send gives it one: the selected chat (an Agents thread key)
  /// when there is one, else a fresh UUID linked to the pending workspace.
  /// Nothing is stored here: the first message stores the chat, through the
  /// normal send path (storage keeps no chat without messages).
  Future<String?> _ensureChatIdForVoice() async {
    if (!mounted) return null;
    final String? current = _activeChatId ?? widget.selectedChatId;
    if (current != null && current.isNotEmpty) {
      if (_activeChatId != current) setState(() => _activeChatId = current);
      return current;
    }
    final String chatId = _uuid.v4();
    _voiceChatId = chatId;
    _voiceWorkspaceId = null;
    _adoptAssignedChatId(chatId);
    final String? workspaceId = _pendingWorkspaceId;
    if (workspaceId != null) {
      _pendingWorkspaceId = null;
      _voiceWorkspaceId = workspaceId;
      // Awaited: the first spoken task reads its workspace from this link.
      await WorkspaceStorageService.linkChatToWorkspace(
        workspaceId,
        chatId,
      ).catchError((Object error) {
        if (kDebugMode) {
          debugPrint('⚠️ [VOICE-DESKTOP] Failed to link chat to workspace');
        }
      });
    }
    return chatId;
  }

  /// The call that [_ensureChatIdForVoice] made [chatId] for is over and
  /// the chat is still empty: give the id back, so no empty chat is left.
  /// Only that id, and only while no message stored it.
  Future<void> _discardVoiceChat(String chatId) async {
    if (chatId != _voiceChatId) return;
    _voiceChatId = null;
    final String? workspaceId = _voiceWorkspaceId;
    _voiceWorkspaceId = null;
    // A stored chat always has messages: it stays.
    if (ChatStorageService.getChatById(chatId) != null) return;
    if (mounted && _activeChatId == chatId) {
      if (_messages.isNotEmpty) return;
      setState(() {
        _activeChatId = null;
        _pendingWorkspaceId ??= workspaceId;
      });
      widget.onChatIdChanged(null);
      MultiplexSession.closeForChat(chatId);
    }
    if (workspaceId == null) return;
    await WorkspaceStorageService.removeChatFromProject(
      workspaceId,
      chatId,
    ).catchError((Object error) {
      if (kDebugMode) {
        debugPrint('⚠️ [VOICE-DESKTOP] Failed to unlink chat from workspace');
      }
    });
  }

  /// The turn rail's row keys (wide windows).
  final ChatTurnRailController _turnRail = ChatTurnRailController();

  /// Measured row heights of the open chat, by row key.
  final RowExtentCache _rowExtents = RowExtentCache();

  /// The built rows of the open chat, reused while nothing they show
  /// changed (see [TranscriptRowMemo]).
  final TranscriptRowMemo _rowMemo = TranscriptRowMemo();

  /// Height of row [i]: measured, else estimated. Rows past the messages
  /// (the transcript footer) count as one short row.
  double _rowExtentOf(int i) {
    if (i < 0 || i >= _messages.length) return 48;
    final Map<String, String> row = _messages[i];
    // Never laid out: the estimate, scaled by how far it was off for the
    // rows that were (CHAT-260).
    return _rowExtents.extentOr(
      row[ChatUiHelpers.kUiKeyField],
      estimateChatRowExtent(row),
    );
  }

  // ── unread pill (bead chuk_chat-f5wd) ──
  final GlobalKey _firstUnreadKey = GlobalKey(debugLabel: 'first unread row');

  /// The [ChukChatUIDesktop.unreadSince] whose first new row was on screen.
  DateTime? _unreadSeenFor;

  bool get _unreadActive =>
      widget.unreadSince != null && _unreadSeenFor != widget.unreadSince;

  int get _firstUnreadIndex =>
      _unreadActive ? firstUnreadRowIndex(_messages, widget.unreadSince) : -1;

  int get _unreadPillCount =>
      _unreadActive ? unreadRowCount(_messages, widget.unreadSince) : 0;

  void _onUnreadSeen() {
    if (!mounted) return;
    setState(() => _unreadSeenFor = widget.unreadSince);
    widget.onUnreadSeen?.call();
  }
  // ── end unread pill ──

  /// The message list: the bottom-anchored transcript
  /// ([ChatScrollMixin.buildAnchoredTranscript]), which opens a chat at its
  /// bottom without laying out the rows above.
  /// AGENTS: whether the transcript ends in the run's typing dots: the
  /// thread's run is in flight ([ChukChatUIDesktop.hostRunActive]) and no
  /// answer row of this screen is being written right now (that row draws
  /// its own dots under its text).
  bool get _showsHostTyping {
    if (!widget.agentsThread || !widget.hostRunActive) return false;
    final bool localTyping =
        _messages.isNotEmpty &&
        _messages.last['sender'] != 'user' &&
        (_isStreaming || _isSending);
    return !localTyping;
  }

  Widget _buildMessageList({
    required double expandedInputWidth,
    required double horizontalPadding,
    required double bottomPadding,
  }) {
    final EdgeInsets padding = EdgeInsets.only(
      left: horizontalPadding,
      right: horizontalPadding,
      top: 10 + widget.topInset,
      bottom: bottomPadding,
    );
    // Smaller off-screen cache = fewer heavy bubbles built per scroll frame.
    final ScrollCacheExtent cacheExtent = ScrollCacheExtent.pixels(
      _isLinuxDesktop ? 360.0 : 600.0,
    );
    final Widget? footer = widget.transcriptFooter;
    final bool showHostTyping = _showsHostTyping;
    final int footerIndex = _messages.length + (showHostTyping ? 1 : 0);
    final int itemCount = footerIndex + (footer != null ? 1 : 0);
    final int firstUnreadIndex = _firstUnreadIndex;
    _rowMemo.trimTo(_messages.length);
    Widget rowBuilder(BuildContext _, int i) {
      if (footer != null && i == footerIndex) {
        return Padding(
          key: const ValueKey<String>('transcript-footer'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: footer,
        );
      }
      if (i == _messages.length) {
        // AGENTS: the run goes on with no answer being written here (the
        // last answer is finished, or this screen's stream went with a
        // switch): the dots stand for the next message (CHAT-256).
        final String? hostKey = _activeChatId ?? widget.selectedChatId;
        return Padding(
          key: const ValueKey<String>('host-run-typing'),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: hostKey != null && hostKey.isNotEmpty
                ? AgentsLiveStatusLine(sessionKey: hostKey)
                : const MessengerTypingIndicator(),
          ),
        );
      }
      // Everything the row reads besides its own message map. Equal inputs
      // and an equal map hand back the row built last time, so a rebuild of
      // this screen (a stream tick, the composer, a rail jump) does not
      // rebuild every bubble on it ([TranscriptRowMemo]). A plain rebuild
      // of the screen with a long chat open cost 30 to 60 ms in debug.
      final Map<String, String> raw = _messages[i];
      final bool isLast = i == _messages.length - 1;
      final bool isFlyInRow =
          _flyInKey != null &&
          raw['sender'] == 'user' &&
          ChatUiHelpers.stableUiKey(raw, _uuid) == _flyInKey;
      final String? activeTtsText = TtsAudioService.activeText.value;
      final Object? rowTtsPhase =
          activeTtsText != null &&
              (raw['text'] ?? '').trimRight() == activeTtsText
          ? TtsAudioService.phase.value
          : null;
      final List<Object?> rowInputs = <Object?>[
        _activeChatId,
        isLast,
        i == 0 ? null : _messages[i - 1]['sender'],
        i + 1 < _messages.length ? _messages[i + 1]['sender'] : null,
        isLast ? _isStreaming : false,
        isLast ? _isSending : false,
        expandedInputWidth,
        isFlyInRow,
        widget.showToolCalls,
        widget.showReasoningTokens,
        widget.showModelInfo,
        widget.showTps,
        messageActionsHandler.editingMessageIndex == i,
        rowTtsPhase,
        i == firstUnreadIndex,
        // The ask_user chips of the last answer hide while a question holds
        // the composer's seat.
        isLast ? _openChatQuestion() != null : null,
      ];
      final Widget? kept = _rowMemo.lookup(i, raw, rowInputs);
      if (kept != null) return kept;
      final data = _messageRenderCache.build(
        messages: _messages,
        index: i,
        isStreaming: _isStreaming,
      );
      final Widget item = ChatMessageListItem(
        messages: _messages,
        index: i,
        data: data,
        uuid: _uuid,
        maxWidth: expandedInputWidth,
        activeChatId: _activeChatId,
        flyInKey: _flyInKey,
        showToolCalls: widget.showToolCalls,
        showReasoningTokens: widget.showReasoningTokens,
        showModelInfo: widget.showModelInfo,
        showTps: widget.showTps,
        isEditing: messageActionsHandler.editingMessageIndex == i,
        actions: _buildMessageActionsForIndex(i, data),
        userMessageActions: _buildUserMessageActionsForIndex(i, data),
        onAskUserAnswer: _askUserCallbackForIndex(i, data),
        onConnectMcpServer: _connectMcpCallbackForIndex(i, data),
        onOpenUiMessage: _sendOpenUiMessage,
        onSwitchVariant: (variant) => switchVariantAt(i, variant),
        onContinueGeneration:
            !data.isUser &&
                i == _messages.length - 1 &&
                data.status == ChatMessageStatus.interrupted &&
                !_isStreaming
            ? () => _continueGenerationAt(i)
            : null,
      );
      // Every row reports its height, so the list's length (and the
      // scrollbar) stays put while scrolling (row_extent_cache.dart).
      final Widget measured = RowExtentReporter(
        cache: _rowExtents,
        rowKey: ChatUiHelpers.stableUiKey(_messages[i], _uuid),
        estimate: estimateChatRowExtent(_messages[i]),
        child: item,
      );
      // A user row carries the turn rail's key, so a tick can find it.
      final Widget railed = data.isUser
          ? KeyedSubtree(key: _turnRail.keyFor(i), child: measured)
          : measured;
      // The first row the reader has not seen carries the unread pill's key.
      final Widget row = i == firstUnreadIndex
          ? KeyedSubtree(key: _firstUnreadKey, child: railed)
          : railed;
      _rowMemo.store(i, raw, rowInputs, row);
      return row;
    }

    Widget itemBuilder(BuildContext context, int i) => rowBuilder(context, i);

    transcriptBottomInset = bottomPadding;
    transcriptTopInset = padding.top;
    return buildAnchoredTranscript(
      split: resolveTranscriptSplit(),
      itemCount: itemCount,
      padding: padding,
      itemBuilder: itemBuilder,
      scrollCacheExtent: cacheExtent,
      addAutomaticKeepAlives: true,
      extentOf: _rowExtentOf,
    );
  }

  @override
  Widget build(BuildContext context) {
    // The Agents desktop thread sits in the centre pane of three (docs/
    // DESIGN.md §14.1), so it measures the pane, not the window. Upstream's
    // chat keeps measuring the window exactly as before.
    if (!widget.agentsThread) {
      final Size window = MediaQuery.sizeOf(context);
      return _buildScreen(context, window.width, window.height);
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
    inputAreaVisualHeight += _kQueuedBannerHeight * _followUps.queue.length;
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

    // Determine if the chat is currently empty (the chat history, not the
    // text input). A transcript footer (the takeover card) is content too:
    // the list shows it and the composer docks at the bottom.
    final bool isChatEmpty =
        _messages.isEmpty && widget.transcriptFooter == null;
    // On desktop, it centers when empty.
    final bool showInputAreaCentered = isChatEmpty;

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
                      inputAreaTotalHeight + _kMessageListBottomLift;

                  return Stack(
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
                              child: Align(
                                alignment: Alignment.center,
                                child: Container(
                                  constraints: BoxConstraints(
                                    maxWidth: expandedInputWidth,
                                  ),
                                  child: SelectionCopyArea(
                                    focusNode: _messageSelectionFocusNode,
                                    contextMenuBuilder:
                                        _buildMessageContextMenu,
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
                                        _messageSelectionFocusNode
                                            .requestFocus();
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
                                            child: _buildMessageList(
                                              expandedInputWidth:
                                                  expandedInputWidth,
                                              horizontalPadding:
                                                  effectiveHorizontalPadding,
                                              bottomPadding:
                                                  messageListBottomPadding,
                                            ),
                                          ),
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
                            messages: _messages,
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
                              inputAreaTotalHeight -
                              8 +
                              ComposerBottomBand.fadeHeight,
                          child: ComposerBottomBand(color: bg),
                        ),
                      // "N new": jumps to the first unread row (bead
                      // chuk_chat-f5wd).
                      if (_unreadPillCount > 0)
                        Positioned(
                          top: widget.topInset + 8,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: UnreadJumpPill(
                              key: ValueKey<String>(
                                'unread-pill-${widget.selectedChatId}',
                              ),
                              controller: scrollController,
                              targetKey: _firstUnreadKey,
                              count: _unreadPillCount,
                              topInset: widget.topInset,
                              dense: true,
                              onSeen: _onUnreadSeen,
                            ),
                          ),
                        ),
                      // Scroll-to-bottom button (centered above input). It
                      // listens on its own: showing it must not rebuild the
                      // screen in the middle of a scroll (ChatScrollMixin).
                      if (!isChatEmpty)
                        Positioned(
                          bottom: inputAreaTotalHeight + 12,
                          left: 0,
                          right: 0,
                          child: ValueListenableBuilder<bool>(
                            valueListenable: scrollToBottomVisible,
                            builder: (context, visible, _) {
                              if (!visible) return const SizedBox.shrink();
                              final t = Theme.of(context);
                              return Center(
                                key: const ValueKey<String>(
                                  'desktop-chat-scroll-to-bottom',
                                ),
                                child: Material(
                                  elevation: 4,
                                  shape: const CircleBorder(),
                                  color: t.colorScheme.surfaceContainerHighest,
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () =>
                                        scrollChatToBottom(force: true),
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: AppIcon(
                                        Icons.keyboard_arrow_down,
                                        size: 24,
                                        color: t.colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      Positioned(
                        key: const ValueKey<String>('desktop-chat-input-area'),
                        left: 0,
                        right: 0,
                        // Position at the bottom if not empty, otherwise calculate center position
                        bottom: showInputAreaCentered
                            ? (screenHeight / 2 - (inputAreaVisualHeight / 2))
                            : effectiveHorizontalPadding, // Always keep padding from bottom edge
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
                                      _buildQuestionSeat() ??
                                      _buildSearchBar(
                                        isCompactMode: widget.isCompactMode,
                                      ),
                                  if (!isChatEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: ChatStatsRow(
                                        chatId: _activeChatId,
                                        modelId: selectedModelId,
                                        providerSlug: selectedProviderSlug,
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  Text(
                                    AppLocalizations.of(context)!.aiDisclaimer,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: iconFg.withValues(alpha: 0.7),
                                      fontSize: 11,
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
                },
              ),
            ),
          ),
          // Workspace panel (right side) - shown in workspace mode until first message
          if (isProjectMode && widget.workspaceId != null && _messages.isEmpty)
            WorkspacePanel(
              workspaceId: widget.workspaceId!,
              onClose: widget.onExitProject,
            ),
        ],
      ),
    );
  }

  // NEW: Extracted Attachment Bar Widget
  Widget _buildSearchBar({required bool isCompactMode}) {
    const btnH = 36.0, btnW = 44.0;
    // Rounder than it was (23): the composer is the one box the reader looks
    // at all day, and the phone's is 26. The send button follows it up so the
    // two corners still belong to each other.
    const containerRadius = 30.0;
    const buttonRadius = 20.0;
    final Color bg = Theme.of(context).scaffoldBackgroundColor;
    final Color accent = Theme.of(context).colorScheme.primary;
    final Color iconFg = Theme.of(context).resolvedIconColor;

    final bool hasAttachments = _fileHandler.attachedFiles.isNotEmpty;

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
                        right: btnW + 8,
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
                      padding: EdgeInsets.only(bottom: 6, right: btnW + 8),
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
                    controller: _trigger,
                    trailingInset: btnW + 8,
                  ),
                  // "Continue generating" after a transient failure.
                  _buildContinueDock(trailingInset: btnW + 8),
                  // The queue dock: messages sent while the reply runs. They go
                  // out after it (queued) or into it at its next step (steer).
                  QueueDock(
                    queue: _followUps.queue,
                    // Clear the floating top-right send/stop button.
                    trailingInset: btnW + 8,
                    onEdit: (String id, String text) =>
                        setState(() => _followUps.edit(id, text)),
                    onRemove: (String id) =>
                        setState(() => _followUps.remove(id)),
                    onSteerNow: _followUps.steerAvailable
                        ? (String id) => setState(() => _followUps.steerNow(id))
                        : null,
                  ),
                  // Text field with right padding to avoid send button overlap.
                  // While the microphone is open the live waveform is drawn over
                  // it, the phone's arrangement: the field keeps its slot, so the
                  // composer is exactly as tall recording as at rest.
                  Padding(
                    padding: EdgeInsets.only(right: btnW + 8),
                    child: ComposerInputRow(
                      isRecording: _audioHandler.isMicActive,
                      audioLevels: _audioHandler.audioLevels,
                      levelsListenable: _audioHandler.levelsListenable,
                      accentColor: Colors.red,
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
                                scrollController: _composerScrollController,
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
                                    debugLabel: 'Add button',
                                  ),
                                ),
                                // Workspace Selection Dropdown (only when feature enabled)
                                if (workspacesEnabled) ...[
                                  const SizedBox(width: 8),
                                  WorkspaceSelectionDropdown(
                                    selectedWorkspaceId: _selectedWorkspaceId,
                                    onWorkspaceSelected: (workspaceId) {
                                      if (kDebugMode) {
                                        debugPrint(
                                          '📁 onWorkspaceSelected callback: $workspaceId (was: $_selectedWorkspaceId)',
                                        );
                                      }
                                      setState(() {
                                        _selectedWorkspaceId = workspaceId;
                                      });
                                      if (kDebugMode) {
                                        debugPrint(
                                          '📁 After setState: $_selectedWorkspaceId',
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
                                        // Reasoning toggle + model selector,
                                        // merged into one rounded segmented pill
                                        // when the model supports reasoning.
                                        _buildModelControlPill(
                                          isCompactMode: isCompactMode,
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
                    onTap: _handleMicTap,
                    isActive: _audioHandler.isMicActive,
                    debugLabel: 'Mic button',
                  ),
                ],
              ),
            ],
          ),
          // Send / Stop / Voice, pinned to the top right of the box. The
          // phone composer draws the same widget.
          Positioned(
            top: 0,
            right: 0,
            child: ComposerSendButton(
              controller: composerController,
              hasOtherContent: hasAttachments || _audioHandler.isMicActive,
              loading: _audioHandler.isTranscribingAudio,
              // An open microphone keeps the send face, as on the phone: the
              // recording is sent and queued, the stream is not stopped.
              stopping: ComposerSendButton.stopsWhile(
                busy: _isStreaming || _isSending,
                micActive: _audioHandler.isMicActive,
              ),
              onStop: _cancelCurrentOperation,
              onSend: _audioHandler.isMicActive
                  ? _handleAudioSend
                  : sendOrSubmitEdit,
              // No call while a message is edited: the field is the edit.
              onVoice: messageActionsHandler.isEditing
                  ? null
                  : composerVoiceAction(
                      context,
                      _voice,
                      agentName: widget.agentsThread
                          ? widget.agentsTitle
                          : null,
                    ),
              width: btnW,
              height: btnH,
              radius: buttonRadius,
              sendIcon: Icons.arrow_upward_rounded,
              iconSize: 26,
              stopIconSize: 22,
              sendIconScaleY: 0.95,
              spinnerSize: 20,
              spinnerStroke: 2.5,
              semanticsId: 'desktop_send_button',
              sendTooltip: AppShortcuts.tooltip('Send', AppShortcuts.send),
            ),
          ),
        ],
      ),
    );
  }

  /// The model selector, merged with the reasoning toggle into a single
  /// rounded segmented pill — `[ 🧠 | # Model ]` — sharing one outer border.
  /// The left segment toggles reasoning; the right opens the model dropdown.
  /// Falls back to a plain dropdown (no merge) for non-reasoning models, and
  /// to the legacy toggle-beside-dropdown layout in compact mode.
  /// The composer's mode control: Fast or Thinking, with the model list
  /// one level deeper inside its sheet. Same control as the mobile
  /// composer, so a reader moving between the two finds the same thing.
  Widget _buildModelControlPill({required bool isCompactMode}) {
    // An Agents thread has no model picker: the agent's model is set in its
    // settings ("Model", AgentModelPage) and nowhere else.
    if (widget.agentsThread) return const SizedBox.shrink();
    // Rebuild when capability data hydrates: the reasoning levels below are
    // read synchronously, so a cold start would otherwise keep the graded
    // ladder for a binary/non-reasoning model until an unrelated rebuild.
    return ValueListenableBuilder<int>(
      valueListenable: ModelCapabilitiesService.revision,
      builder: (context, _, _) => KeyedSubtree(
        key: TourKeyRegistry.instance.anchorFor(TourSlots.modelDropdown),
        child: ChatModeSelector(
          mode: chatMode,
          // Match the round composer icon buttons (mic, voice, attach) beside
          // it — the default 40 made the pill stand taller than the row.
          height: 36,
          // Always upwards here: the composer sits at the bottom of a tall
          // window, and a menu dropping down covers the box it belongs to.
          menuAbove: true,
          selectedModelId: selectedModelId,
          modelLabel:
              selectedModelName ??
              (selectedModelId.isEmpty ? null : selectedModelId),
          customModelLabel: customModelName,
          standardDetail: standardDetail,
          pickedModels: pickedModels,
          reasoningEffort: ChatModeService.sanitizeReasoningForModel(
            reasoningEffort,
            modelId: selectedModelId,
            providerSlug: selectedProviderSlug ?? '',
          ),
          // The picker options come straight from the server's per-model
          // `supported_efforts` (derived list only as a cold-start fallback),
          // so a level the model does not support can never be offered.
          reasoningLevels: ChatModeService.reasoningLevelsForModel(
            modelId: selectedModelId,
            // Before the provider resolves, use the mode's own default provider
            // so the derived fallback never briefly offers a wrong ladder.
            providerSlug: (selectedProviderSlug?.isNotEmpty ?? false)
                ? selectedProviderSlug!
                : ChatModeService.defaultConfig(chatMode).providerSlug,
          ),
          onReasoningEffortChanged: setReasoningEffort,
          onModeChanged: setChatMode,
          onModelSelected: applyModelSelection,
          onOpenModelScreen: openModelScreen,
        ),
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
    IconData? icon,
    String? svgAssetPath,
    double iconSize = 20,
    required VoidCallback onTap,
    required bool isActive,
    String? debugLabel,
  }) {
    assert(
      icon != null || svgAssetPath != null,
      'Either icon or svgAssetPath must be provided.',
    );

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
              child: svgAssetPath != null
                  ? SvgPicture.asset(
                      svgAssetPath,
                      width: iconSize,
                      height: iconSize,
                      colorFilter: ColorFilter.mode(
                        effectiveIconColor,
                        BlendMode.srcIn,
                      ),
                    )
                  : AppIcon(icon!, color: effectiveIconColor, size: iconSize),
            );
          },
        ),
      ),
    );
  }
}
