// lib/platform_specific/chat/chat_ui_mobile.dart
//
// MERGE NOTE (Agents into chuk_chat) — this screen took upstream's side, whole.
//
// Both sides had refactored the same 3.5k-line State and the two
// decompositions are mutually exclusive: upstream split it into the shared
// chat_*_mixin family (ChatModelSelectionMixin, ChatMessageEditMixin,
// RegenVariantSeedMixin, ChatMessageListItem, MessageRenderCache,
// ChatDebugSnapshot) that the desktop screen also uses, while Agents split it
// into its own mobile_*_mixin family. Upstream's won.
//
// Agents's messenger features are back on top of upstream's structure, all
// behind `widget.messengerMode`, which only agents_thread_view sets. With it
// off, nothing below runs and the screen is upstream's:
//   * the host typing bubble (`host-run-typing`, from `widget.hostRunActive`),
//   * reactions and reply-to on the bubbles (ChatMessageListItem passes them
//     through), with the reply preview above the composer,
//   * the composer outbox: several queued messages instead of one slot,
//   * the per-chat model and provider (`modelSelectionChatId`).
// Deliberately not brought back, because upstream has the same thing:
//   * the per-payload MessageDecodeCache (upstream's MessageRenderCache),
//   * the payment-required dialog (upstream's `_showPaymentRequiredDialog`).
// Kept from Agents as well: the "never grab the keyboard on a phone" rule and
// the keyboard re-pin observer. The look is upstream's in both modes
// (docs/AGENTS_UI_UNIFY.md).
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';
import 'package:chuk_chat/services/agents/agents_chat_transport.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart' show HardwareKeyboard;

import 'dart:convert';
import 'dart:math' as math;

import 'package:chuk_chat/platform_specific/chat/composer_metrics.dart';
import 'package:chuk_chat/constants.dart';
import 'package:chuk_chat/platform_config.dart';
import 'package:chuk_chat/models/chat_model.dart';
import 'package:chuk_chat/models/tool_call.dart';
import 'package:chuk_chat/models/chat_reply.dart';
import 'package:chuk_chat/services/chat_compaction.dart';
import 'package:chuk_chat/services/chat_compaction_runner.dart';
import 'package:chuk_chat/platform_specific/chat/manual_compaction.dart';
import 'package:chuk_chat/platform_specific/chat/stream_window_guard.dart';
import 'package:chuk_chat/platform_specific/chat/turn_continuation.dart';
import 'package:chuk_chat/widgets/composer/continue_dock.dart';
import 'package:chuk_chat/services/chat_model_selection_service.dart';
import 'package:chuk_chat/services/chat_reaction_service.dart';
import 'package:chuk_chat/widgets/messenger_typing_indicator.dart';
import 'package:chuk_chat/widgets/agent_activity/agents_live_status.dart';
import 'package:chuk_chat/services/offline_send_coordinator.dart';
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
import 'package:chuk_chat/widgets/composer/composer_bottom_band.dart';
import 'package:chuk_chat/widgets/composer/queue_dock.dart';
import 'package:chuk_chat/services/offline_retry_manager.dart';
import 'package:chuk_chat/platform_specific/chat/offline_send_bridge.dart';
import 'package:chuk_chat/services/mcp/mcp_availability.dart';
import 'package:chuk_chat/services/chat_runtime_registry.dart';
import 'package:chuk_chat/utils/composer_focus_policy.dart';
import 'package:chuk_chat/services/chat_turn_stats.dart';
import 'package:chuk_chat/widgets/chat_stats_row.dart';
import 'package:chuk_chat/widgets/chat_reference_picker.dart';
import 'package:chuk_chat/services/agents/agents_thread_composer.dart';
import 'package:chuk_chat/services/share/share_intent_service.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/composer/composer_draft_store.dart';
import 'package:chuk_chat/services/composer/composer_recall.dart';
import 'package:chuk_chat/services/composer_draft_carry.dart';
import 'package:chuk_chat/services/chat_storage_state.dart';
import 'package:chuk_chat/services/supabase_service.dart';
import 'package:chuk_chat/services/tts_audio_service.dart';
import 'package:chuk_chat/widgets/message_bubble/read_aloud_action.dart';
import 'package:chuk_chat/voice/voice_transcript_migration.dart';
import 'package:chuk_chat/services/dictation_tracker.dart';
import 'package:chuk_chat/services/user_preferences_service.dart';
import 'package:chuk_chat/services/network_status_service.dart';
import 'package:chuk_chat/services/message_composition_service.dart';
import 'package:chuk_chat/services/multiplex_session.dart';
import 'package:chuk_chat/services/title_generation_service.dart';
import 'package:chuk_chat/services/tool_call_handler.dart';
import 'package:chuk_chat/services/app_lifecycle_service.dart';
import 'package:chuk_chat/widgets/composer_caret_follower.dart';
import 'package:chuk_chat/widgets/composer_recording.dart';
import 'package:chuk_chat/widgets/message_bubble.dart';
import 'package:chuk_chat/widgets/measure_size.dart';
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
import 'package:chuk_chat/widgets/anchored_menu.dart';
import 'package:chuk_chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/widgets/model_selection_dropdown.dart';
import 'package:chuk_chat/services/tour_key_registry.dart';
import 'package:chuk_chat/platform_specific/chat/chat_api_service.dart';
import 'package:chuk_chat/utils/theme_extensions.dart';
import 'package:chuk_chat/utils/tool_history_formatter.dart';
import 'package:uuid/uuid.dart';
import 'package:image_picker/image_picker.dart';

import 'dart:async';

// Import new handlers
import 'package:chuk_chat/platform_specific/chat/handlers/audio_recording_handler.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/file_attachment_handler.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/message_actions_handler.dart';
import 'package:chuk_chat/widgets/agents_checkpoints_sheet.dart'; // checkpoints
import 'package:chuk_chat/platform_specific/chat/handlers/chat_persistence_handler.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/streaming_message_handler.dart';
import 'package:chuk_chat/platform_specific/chat/widgets/mobile_chat_widgets.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_helpers.dart';
import 'package:chuk_chat/platform_specific/chat/row_extent_cache.dart';
import 'package:chuk_chat/platform_specific/chat/regen_variant_seed.dart';
import 'package:chuk_chat/services/artifact_storage_service.dart';
import 'package:chuk_chat/platform_specific/chat/handlers/mobile_workspace_handler.dart';
import 'package:chuk_chat/widgets/fullscreen_text_editor.dart';
import 'package:chuk_chat/platform_specific/chat/transcript_row_memo.dart';
import 'package:chuk_chat/platform_specific/chat/widgets/chat_message_list_item.dart';
import 'package:chuk_chat/platform_specific/chat/widgets/composer_send_button.dart';
import 'package:chuk_chat/services/workspace_storage_service.dart';
import 'package:chuk_chat/services/workspace_message_service.dart';
import 'package:chuk_chat/services/artifact_context_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/platform_specific/chat/chat_debug_snapshot.dart';
import 'package:chuk_chat/platform_specific/chat/chat_metrics_observer.dart';
import 'package:chuk_chat/widgets/icons/icon_map.dart';
import 'package:chuk_chat/platform_specific/chat/voice/chat_voice_binding.dart';
import 'package:chuk_chat/platform_specific/chat/voice/chat_voice_call_button.dart';
import 'package:chuk_chat/platform_specific/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/voice/voice_call_models.dart' show VoiceTurn;
import 'package:chuk_chat/services/settings/workspaces_setting.dart';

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

/// The composer's send / stop / voice target: the desktop composer's size
/// (chat_ui_desktop.dart `_buildSearchBar`, btnW x btnH), so the phone draws
/// the same target. Keep the two in step.
const double _kComposerSendWidth = 44;
const double _kComposerSendHeight = 36;

/// The gap between the pinned target and the text beside it (desktop: 8).
const double _kComposerSendGap = 8;

class ChukChatUIMobile extends StatefulWidget {
  final VoidCallback onToggleSidebar;
  final String? selectedChatId;
  final Function(String?) onChatIdChanged;
  final bool isSidebarExpanded;
  final bool showReasoningTokens;
  final bool showModelInfo;
  final bool showTps;
  final bool autoSendVoiceTranscription;

  /// Extra top padding for the message list so its first row scrolls under
  /// the host's floating, translucent top bar instead of starting behind it.
  /// The bar overlays the chat (rather than sitting in its own solid band),
  /// which is what lets the chat show through the frosted chrome.
  final double topInset;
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

  /// Agents's messenger presentation: the host typing bubble, reactions,
  /// reply-to, the multi-message outbox and the per-chat model. Only
  /// `agents_thread_view.dart` sets it; with it off this screen is upstream's.
  final bool messengerMode;

  /// Host activity survives the lifetime of a local streaming subscription.
  /// Only set from an observed live run, never inferred from offline history.
  /// Agents's; see [messengerMode].
  final bool hostRunActive;

  /// A row drawn after the last message, inside the transcript's scroll (the
  /// Agents browser takeover card). It scrolls with the messages and never
  /// covers one. The list scrolls to it when it appears. Agents's; see
  /// [messengerMode].
  final Widget? transcriptFooter;

  /// AGENTS: drawn right above the composer (the goal strip, the todo card,
  /// the plan-mode chip, the sandbox banner). See [messengerMode].
  final Widget? composerAbove;

  /// AGENTS: takes the composer's seat while it is set (a question card or
  /// an approval the run waits on). See [messengerMode].
  final Widget? composerSeat;

  /// The agent's name (agents_thread_view passes it). The voice call uses it
  /// as the agent's name, as on the desktop. Agents's; see [messengerMode].
  final String? agentsTitle;

  /// When the reader last had this thread open, before this visit. Rows the
  /// agent wrote after it are new; a pill jumps to the first one while it is
  /// off screen (bead chuk_chat-f5wd). Null: no pill.
  final DateTime? unreadSince;

  /// The first new row was on screen: the pill is done for this visit.
  final VoidCallback? onUnreadSeen;

  const ChukChatUIMobile({
    super.key,
    required this.onToggleSidebar,
    required this.selectedChatId,
    required this.onChatIdChanged,
    required this.isSidebarExpanded,
    required this.showReasoningTokens,
    required this.showModelInfo,
    required this.showTps,
    required this.autoSendVoiceTranscription,
    this.topInset = 0,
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
    this.messengerMode = false,
    this.hostRunActive = false,
    this.transcriptFooter,
    this.composerAbove,
    this.composerSeat,
    this.agentsTitle,
    this.unreadSince,
    this.onUnreadSeen,
  });

  @override
  State<ChukChatUIMobile> createState() => ChukChatUIMobileState();
}

/// Serialize a [ChatMessageStatus] into the wire-format string used inside
/// the chat message map (kept in sync with the values consumed by the
/// inline parser further down). `null` returns `null` so historic
/// messages stay status-less on disk.
class ChukChatUIMobileState extends State<ChukChatUIMobile>
    with
        ChatScrollMixin,
        ModelProviderResolutionMixin,
        ChatModelSelectionMixin,
        ChatMessageEditMixin,
        OutboxScreenTurnMixin,
        RegenVariantSeedMixin<ChukChatUIMobile>
    implements ChatDebugSnapshot {
  // Controllers and basic state
  @override
  /// Keeps `/` and `@` picks as atomic chips (idea 68).
  @override
  final ChipTextEditingController composerController =
      ChipTextEditingController();

  /// The `/` and `@` menu over [composerController]. Taps on the phone.
  late final ComposerTriggerController _trigger = ComposerTriggerController(
    text: composerController,
    source: _buildTriggerSource,
  );

  /// What the `/` and `@` menu lists for this chat.
  ComposerTriggerSource _buildTriggerSource() {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    return buildComposerTriggerSource(
      l: l,
      chatId: _activeChatId,
      messages: _messages,
      workspaceId: _selectedWorkspaceId,
      onCompact: widget.messengerMode || _messages.isEmpty
          ? null
          : () => unawaited(_compactChatNow()),
      onModel: openModelScreen,
      onNewChat: widget.messengerMode ? null : newChat,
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

  final List<Map<String, String>> _messages = [];

  /// The `/compact` command: summarize the earlier messages now
  /// (lib/platform_specific/chat/manual_compaction.dart).
  Future<void> _compactChatNow() async {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final String? chatId = _activeChatId;
    if (chatId == null || _messages.isEmpty) return;
    if (_streamingHandler.isStreaming || _streamingHandler.isSending) {
      showSnackBar(l.composerCompactBusy);
      return;
    }
    showSnackBar(l.composerCompactRunning);
    final String? provider = await ensureProviderSlugForCurrentModel();
    final String? systemPrompt = await _resolveSystemPromptForSend();
    if (!mounted || _activeChatId != chatId) return;
    final CompactionOutcome outcome = await runManualCompaction(
      ManualCompactionRequest(
        messages: _messages,
        chatId: chatId,
        modelId: selectedModelId,
        providerSlug: provider ?? 'openai',
        baseSystemPrompt: systemPrompt,
        workspace: WorkspaceStorageService.getWorkspaceForChat(chatId),
        toolCallingEnabled: widget.toolCallingEnabled,
        discoveryMode: widget.toolDiscoveryMode,
        includeRecentImages: widget.includeRecentImagesInHistory,
        includeAllImages: widget.includeAllImagesInHistory,
        includeReasoning: widget.includeReasoningInHistory,
        includeToolResults: widget.includeToolResultsInHistory,
      ),
    );
    if (!mounted) return;
    if (outcome.compacted) {
      // The summary goes onto the chat it was made for: the screen's list
      // when it still shows that chat (same row), else the stored chat.
      if (_activeChatId == chatId && outcome.writeInto(_messages)) {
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
    showSnackBar(switch (outcome.status) {
      CompactionStatus.compacted => l.composerCompactDone,
      CompactionStatus.notNeeded =>
        outcome.reason == 'busy'
            ? l.composerCompactBusy
            : l.composerCompactNothing,
      CompactionStatus.failed => l.composerCompactFailed,
    });
  }

  // --- Outbox on screen (docs/OFFLINE_SEND.md) ---

  @override
  bool outboxTurnRunningFor(String chatId) =>
      _streamingHandler.isSending ||
      _streamingHandler.isStreaming ||
      _isSendingMessage ||
      OfflineSendExecutor.isTurnRunning(chatId);

  @override
  Future<void> outboxReloadFromStorage(String chatId) =>
      _onOutboxChangedChat(chatId);

  /// The Agents thread shares one decode cache across mounts; chuk_chat's
  /// screen keeps its own (see [MessageRenderCache]).
  /// The built transcript rows, kept while their inputs hold
  /// ([TranscriptRowMemo]).
  final TranscriptRowMemo _rowMemo = TranscriptRowMemo();

  /// Measured row heights of the open chat, by row key, so the list keeps
  /// its length and the scrollbar thumb its size while scrolling (CHAT-260,
  /// as on the desktop).
  final RowExtentCache _rowExtents = RowExtentCache();

  /// Height of row [i]: measured, else estimated. Rows past the messages
  /// (host typing, the transcript footer) count as one short row.
  double _rowExtentOf(int i) {
    if (i < 0 || i >= _messages.length) return 48;
    final Map<String, String> row = _messages[i];
    return _rowExtents.extentOr(
      row[ChatUiHelpers.kUiKeyField],
      estimateChatRowExtent(row),
    );
  }

  late final MessageRenderCache _messageRenderCache = MessageRenderCache(
    shared: widget.messengerMode,
  );
  String? _activeChatId;

  // Answer-version pager plumbing (seed stash/restore/fold) lives in
  // RegenVariantSeedMixin, shared with the desktop State. This State supplies
  // the two hooks it needs via [variantActiveChatId] and [variantChatIsLive].

  final ScrollController _composerScrollController = ScrollController();
  @override
  final FocusNode composerFocusNode = FocusNode();
  late final ComposerCaretFollower _composerCaretFollower;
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

  @override
  Function(String?) get onChatIdChanged => widget.onChatIdChanged;

  @override
  List<AttachedFile> get composerAttachedFiles => _fileHandler.attachedFiles;

  @override
  void deleteComposerAttachment(String fileId) =>
      _fileHandler.removeFile(fileId);

  /// Mobile focuses the composer as soon as an edit loads into it.
  @override
  void onEditStarted() => composerFocusNode.requestFocus();

  @override
  String get nothingToResendMessage =>
      AppLocalizations.of(context)!.nothingToResend;
  late final StreamingMessageHandler _streamingHandler;

  /// The voice call of this screen. Null unless the build offers calls
  /// (`voiceCallUiEnabled`): with the flag off nothing is built or listened to.
  ChatVoiceBinding? _voice;

  /// The id [_ensureChatIdForVoice] made for a call from a new chat, until
  /// the chat gets its first message or the id is given back.
  String? _voiceChatId;

  /// IDs of attachments restored into the composer when an edit started. These
  /// belong to the saved message, so removing them must NOT delete from storage
  /// (the original survives if the edit is cancelled); attachments uploaded
  /// fresh during the edit are not in this set and ARE deleted on removal.
  @override
  final Set<String> restoredAttachmentIds = <String>{};

  String? _systemPrompt;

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

  late final VoidCallback _modelSelectionListener;

  // Stream subscriptions

  // Network and UI state
  bool _isOffline = false;

  /// Messages sent while a reply runs, oldest first: queued for after it,
  /// or steering it (lib/services/composer/composer_follow_ups.dart). The
  /// dock above the field draws them. A burst goes out in order.
  late final ComposerFollowUps _followUps = ComposerFollowUps(
    chatId: () => _activeChatId,
  );

  /// Bounded retries of a drain that found the chat still busy.
  int _drainRetries = 0;

  @override
  bool get composerBusy => _isCurrentChatStreaming || _isSendingMessage;

  @override
  Future<void> queueOrSteerComposer({required bool alternate}) async {
    final String text = composerController.text.trim();
    if (text.isEmpty) return;
    // CHAT-80: an Agents thread has no queue. The message goes out now and
    // is answered next to the running work.
    if (_sendsNextToWork) return sendMessage();
    setState(() => _followUps.enqueue(text, alternate: alternate));
    composerController.clear();
  }

  /// CHAT-80: whether a send now goes out next to the running work instead
  /// of into the queue. Only an Agents thread; a plain chat keeps its queue.
  bool get _sendsNextToWork =>
      widget.messengerMode && ChatOrigin.isAgentsThread(_activeChatId);

  /// Lets go of the running work's stream without stopping it, so the new
  /// message can stream its own reply (CHAT-80). The work goes on on the
  /// host and shows in the line at the bottom of the thread; its answer comes
  /// with the replay when it ends. An empty bubble of it is dropped.
  Future<void> _detachForSideSend() async {
    final String? id = _activeChatId;
    if (id == null) return;
    await _streamingHandler.detachStream(id);
    _isSendingMessage = false;
    AgentsChatTransport.markSideSend(id);
    if (_messages.isNotEmpty) {
      final Map<String, String> last = _messages.last;
      if ((last['sender'] ?? 'ai') != 'user' &&
          (last['text'] ?? '').trim().isEmpty) {
        _messages.removeLast();
      }
    }
    if (mounted) setState(() {});
  }

  /// The payload of the send now streaming, per chat. A send that never
  /// reaches the server goes into the offline outbox with it.
  final Map<String, OfflineSendPayload> _sendsInFlight =
      <String, OfflineSendPayload>{};

  /// Reloads the open chat when the offline outbox wrote into it.
  StreamSubscription<OfflineRetryEvent>? _outboxSub;

  /// Texts of failed sends the user took back into the composer
  /// (composer_recall.dart).
  StreamSubscription<ComposerRecallEvent>? _recallSub;

  /// Messenger mode only: the message the next send quotes, per chat.
  final Map<String, ChatReply> _replyDrafts = <String, ChatReply>{};

  /// The composer draft per chat, kept on disk (composer_draft_store.dart).
  /// Not in the Agents messenger: its threads carry their own prefill.
  final ComposerDraftAutosave _draftAutosave = ComposerDraftAutosave();
  bool get _draftsOn => !widget.messengerMode;

  /// Puts the stored draft of [chatId] into an empty composer once the
  /// chat is on screen.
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

  /// Whether the messenger listeners were attached in [initState].
  bool _messengerListening = false;
  bool _isLoadingChat = false; // Loading indicator for chat switching
  bool _isAppInBackground = false;
  late final VoidCallback _networkStatusListener;

  // Workspace state
  String? _selectedWorkspaceId;

  // Computed property - checks if CURRENT chat is streaming
  bool get _isCurrentChatStreaming =>
      _activeChatId != null &&
      _streamingHandler.isChatStreaming(_activeChatId!);

  // Messenger mode: the thread opens at its bottom (see ChatScrollMixin).
  @override
  // Every chat, not only the Agents thread. The plain list opened a chat by
  // walking to its bottom, row by row: the cost of opening grew with the chat.
  bool get anchoredTranscript => true;

  // Agents: the thread saves its model only when it changed (see
  // ChatModelSelectionMixin).
  @override
  bool get skipRepeatedModelSave => widget.messengerMode;

  @override
  List<Map<String, String>> get transcriptRows => _messages;

  @override
  bool get transcriptStreaming => _isCurrentChatStreaming || _isSendingMessage;

  @override
  double get transcriptPxPerChar => 0.6;

  /// Per-chat send-in-flight flag, backed by the ChatRuntime for the
  /// currently visible chat. Reads return false for chats with no runtime
  /// yet (no send ever attempted). Writes are no-ops when there is no
  /// active chat (the caller has nowhere to record state).
  ///
  /// Per-chat semantics are required for multi-chat parallel sends: a
  /// send in chat A must not block a send in chat B.
  bool get _isSendingMessage {
    final cid = _activeChatId;
    if (cid == null) return false;
    return ChatRuntimeRegistry.instance.lookup(cid)?.isSending.value ?? false;
  }

  set _isSendingMessage(bool value) {
    final cid = _activeChatId;
    if (cid == null) return;
    ChatRuntimeRegistry.instance.get(cid).isSending.value = value;
  }

  static const double _kMaxChatContentWidth = 760.0;
  static const double _kHorizontalPaddingSmall = 8.0;

  void _onWorkspacesSettingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    // Workspaces is a setting now: rebuild when it is switched.
    WorkspacesSetting.instance.addListener(_onWorkspacesSettingChanged);
    unawaited(ComposerBusySetting.load());
    // chuk_chat's screen builds its tool loop on mount, as before, so the
    // tools are ready by the first send. The Agents thread does not: the host
    // runs every tool. Each send still picks its loop by chat id.
    if (!widget.messengerMode) ToolCallHandler.warmUp();
    _initializeHandlers();
    _initializeListeners();
    if (voiceCallUiEnabled) {
      _voice = ChatVoiceBinding(
        currentChatId: () => _activeChatId,
        isAgentsScreen: widget.messengerMode,
        // The agent's name (agents_thread_view hands it in as the title).
        agentName: () => widget.messengerMode ? widget.agentsTitle : null,
        messages: () => _messages,
        onVoiceTurns: _appendVoiceTurns,
        systemPrompt: _resolveSystemPromptForSend,
        isBusy: () => _isSendingMessage || _isCurrentChatStreaming,
        send: (String text, VoiceTurnStarted onStarted) => _sendComposerOrVoice(
          voiceText: text,
          onVoiceTurnStarted: onStarted,
        ),
        onRecordsChanged: () {
          if (mounted) setState(() {});
        },
        ensureChatId: _ensureChatIdForVoice,
        discardChat: _discardVoiceChat,
      );
    }
    // AGENTS: "Run anyway" on a budget refusal sends the refused prompt
    // through this screen's own send path, as a normal turn of the thread.
    if (widget.messengerMode) AgentsThreadComposer.attach(_agentsThreadSend);
    // AGENTS: text the shell parked for this thread's composer (a Home
    // widget opening the main agent), put in and not sent.
    if (widget.messengerMode) {
      AgentsThreadComposer.prefillChanges.addListener(_takeAgentsPrefill);
      WidgetsBinding.instance.addPostFrameCallback((_) => _takeAgentsPrefill());
    }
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
    _outboxSub = OfflineSendBridge.listen(_onOutboxChangedChat);
    _recallSub = ComposerRecall.events.listen(_onComposerRecall);
    _loadInitialData();
    _takeCarriedDraft();
  }

  /// The draft of the wide screen this one replaced in the same frame (a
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
    // The wide screen that may replace this one in this frame takes it.
    ComposerDraftCarry.stash(
      _activeChatId ?? widget.selectedChatId,
      composerController.value,
    );
    super.deactivate();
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
      widget.selectedChatId ?? _activeChatId ?? 'default';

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
    final key = ChatReactionService.messageKey(_messages[index]);
    if (!key.startsWith('legacy:') ||
        (_messages[index]['sentAt']?.isNotEmpty ?? false) ||
        (_messages[index]['startedAt']?.isNotEmpty ?? false)) {
      return key;
    }
    var occurrence = 0;
    for (var i = 0; i < index; i++) {
      if (ChatReactionService.messageKey(_messages[i]) == key) occurrence++;
    }
    return '$key:$occurrence';
  }

  /// The agent's emoji on message [index] (docs/REACTIONS.md, CHAT-288).
  /// Only the user's messages get one. The newest one shows 👀 while its
  /// answer runs, or the live `react` of that run; older ones keep what the
  /// replay stored on the row.
  String? _agentReactionAt(int index) {
    final Map<String, String> row = _messages[index];
    if ((row['sender'] ?? row['role']) != 'user') return null;
    bool newest = true;
    for (int i = index + 1; i < _messages.length; i++) {
      if ((_messages[i]['sender'] ?? _messages[i]['role']) == 'user') {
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
    if (index < 0 || index >= _messages.length) return;
    final message = _messages[index];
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
      widget.messengerMode ? (widget.selectedChatId ?? _activeChatId) : null;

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
          ChatOrigin.isAgentsThread(_activeChatId ?? widget.selectedChatId))
      ..initialize(_chatApiService)
      ..onError = showSnackBar
      // Also while the microphone is open: the screen used to rebuild on
      // every level then and picked the change up that way (CHAT-246).
      ..onUpdate = () {
        if (mounted) setState(() {});
      };

    messageActionsHandler = MessageActionsHandler()
      ..onShowSnackBar = showSnackBar
      ..onSubmitEdit = (index, newText) {
        unawaited(
          submitEditedMessage(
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
      ..onChatIdAssigned = (chatId) {
        if (mounted && _activeChatId != chatId) {
          setState(() {
            _activeChatId = chatId;
          });
          unawaited(
            MultiplexSession.openForChat(chatId).catchError((e) {
              if (kDebugMode) {
                debugPrint('⚠️ MultiplexSession.openForChat failed: $e');
              }
            }),
          );
        }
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
        if (!mounted || _activeChatId != chatId) return;
        if (index < 0 || index >= _messages.length) return;
        // A new map, so the row memo sees a changed row. The code decides
        // whether the composer offers Continue (turn_continuation.dart).
        setState(() {
          _messages[index] = TurnContinuation.withFailureCode(
            _messages[index],
            code,
          )..[kTurnErrorKey] = '1';
        });
      }
      ..onToolCallsUpdate = _updateToolCallsForMessage
      ..onToolImagesProcessed = _handleToolImagesProcessed
      ..onContentBlocksUpdate = _updateContentBlocksForMessage
      ..onRequestPayloadUpdate = _updateRequestPayloadForMessage
      ..onBackgroundUpdate = (chatId, index, content, reasoning) {
        if (_activeChatId != chatId || _isAppInBackground) {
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
                      'updateBackgroundChatMessage (onBackgroundUpdate) failed: $error',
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
    if (!mounted || _activeChatId != chatId) return;
    final String? record = row[ChatCompaction.fieldKey];
    if (record == null || index < 0 || index >= _messages.length) return;
    if (!ChatCompaction.sameMessage(_messages[index], row)) return;
    setState(() {
      _messages[index] = Map<String, String>.from(_messages[index])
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
              debugPrint('persistStreamTick failed: $error');
            }
          }),
    );
  }

  /// Tag an assistant message with `interrupted` status when its stream was
  /// torn down before the final-answer event ran (app suspended, widget
  /// disposed mid-stream, user-cancel, etc). The UI uses this flag to show
  /// the "Continue generation" button.
  void _markAssistantMessageInterrupted(String chatId, int index) {
    _voice?.failTurn(chatId, index);
    if (index < 0) return;
    if (_activeChatId == chatId && mounted && index < _messages.length) {
      setState(() {
        final message = Map<String, String>.from(_messages[index]);
        message['status'] = 'interrupted';
        _messages[index] = message;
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
                'updateBackgroundChatMessage (markInterrupted) failed: $error',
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
    if (_draftsOn) unawaited(_draftAutosave.flush());

    // Snapshot active chat state so streaming/tool loops can persist updates
    // while the app is backgrounded or the device is locked.
    if (_activeChatId != null &&
        _streamingHandler.isChatStreaming(_activeChatId!)) {
      final messagesCopy = _messages
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      _streamingHandler.setBackgroundMessages(_activeChatId!, messagesCopy);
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
    // Scroll listener for scroll-to-bottom button
    scrollController.addListener(onScrollChanged);
    TtsAudioService.activeText.addListener(_onSpeechPlaybackChanged);
    TtsAudioService.phase.addListener(_onSpeechPlaybackChanged);

    // Agents's, kept: re-pin the newest message when the keyboard resizes the
    // chat. See [_viewInsetRepin].
    WidgetsBinding.instance.addObserver(_viewInsetRepin);

    // Text field focus listener — collapse mic & model buttons while typing

    // Text controller listener
    composerController.addListener(_onControllerChanged);
    _composerCaretFollower = ComposerCaretFollower(
      controller: composerController,
      focusNode: composerFocusNode,
      scrollController: _composerScrollController,
    );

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
    if (_draftsOn) _draftAutosave.typed(_activeChatId, text);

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
    unawaited(_restoreDraft(widget.selectedChatId));

    // Defer all network-dependent loading to after first frame
    // This ensures the UI renders immediately
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Load model preference first (needed for sending)
      unawaited(loadSavedModelPreference());
      // These can load in parallel after UI is shown
      unawaited(_loadSystemPrompt());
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
    // A footer that just appeared (a takeover card) asks for the user: bring
    // it into view, wherever the reader was.
    if (widget.transcriptFooter != null && oldWidget.transcriptFooter == null) {
      scrollChatToBottom(force: true);
    }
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
      if (kDebugMode) {
        debugPrint('');
      }
      if (kDebugMode) {
        debugPrint(
          '┌─────────────────────────────────────────────────────────────',
        );
      }
      if (kDebugMode) {
        debugPrint('│ 🔄 [CHAT-UI-MOBILE] didUpdateWidget triggered');
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] OLD widget.selectedChatId: ${oldWidget.selectedChatId}',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] NEW widget.selectedChatId: ${widget.selectedChatId}',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] Current _activeChatId: $_activeChatId',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] _isSendingMessage: $_isSendingMessage',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] _streamingHandler.isStreaming: ${_streamingHandler.isStreaming}',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '└─────────────────────────────────────────────────────────────',
        );
      }

      // Skip if we're already on this chat
      if (widget.selectedChatId == _activeChatId) {
        if (kDebugMode) {
          debugPrint('⚠️ [CHAT-UI-MOBILE] SKIP - already on this chat');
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
            '⚠️ [CHAT-UI-MOBILE] IGNORING null from parent - we have active chat: $_activeChatId',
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
      // 1. Immediate persist after message send/receive
      // 2. Persist in newChat() before clearing
      // 3. Chats are already saved to Supabase during message operations
      if (kDebugMode) {
        debugPrint(
          '│ 📝 [CHAT-UI-MOBILE] Chat switch - NOT persisting (already saved on message ops)',
        );
      }

      // BACKGROUND STREAMING: If current chat is streaming, snapshot messages
      // to StreamingManager before clearing. This ensures the stream can
      // continue in background and persist correctly when complete.
      if (_activeChatId != null &&
          _streamingHandler.isChatStreaming(_activeChatId!)) {
        final messagesCopy = _messages
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        _streamingHandler.setBackgroundMessages(_activeChatId!, messagesCopy);
        if (kDebugMode) {
          debugPrint(
            '│ 📦 [CHAT-UI-MOBILE] Snapshotted ${messagesCopy.length} messages for background stream: $_activeChatId',
          );
        }
      }

      // Keep the draft of the chat being left before the composer clears.
      if (_draftsOn) {
        unawaited(_draftAutosave.leave(_activeChatId, composerController.text));
      }
      setState(() {
        _messages.clear();
        _messageRenderCache.clear();
        _rowMemo.clear();
        _rowExtents.clear();
        _fileHandler.clearAll();
        composerController.clear();
        messageActionsHandler.cancelEdit();
        if (widget.messengerMode) _resetThreadTransientState();
        // Follow-ups typed in the chat being left stay parked under it and
        // go out from there (FollowUpDispatcher), never into the next chat.
        _followUps.leaveChat(_activeChatId);
      });
      FollowUpDispatcher.instance.kick();

      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] About to call _loadChatById(${widget.selectedChatId})',
        );
      }
      _loadChatById(widget.selectedChatId);
      unawaited(_restoreDraft(widget.selectedChatId));
      if (widget.messengerMode) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _takeAgentsPrefill(),
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ 🔄 [CHAT-UI-MOBILE] After _loadChatById, _activeChatId: $_activeChatId',
        );
      }

      final bool newChatIsStreaming =
          _activeChatId != null &&
          _streamingHandler.isChatStreaming(_activeChatId!);

      if (newChatIsStreaming != _streamingHandler.isStreaming) {
        setState(() {});
      }
    }
  }

  /// AGENTS: sends [text] into [chatId] when this screen shows it and is
  /// free ([AgentsThreadComposer]).
  /// AGENTS: the prefill parked for the thread on screen goes into the
  /// composer, unsent, with the caret at its end ([AgentsThreadComposer]).
  /// The composer takes the focus: the user came here to write.
  void _takeAgentsPrefill() {
    if (!mounted) return;
    // The chat the shell asked for first: the active one can still be the
    // thread being left while the switch loads.
    final String? text =
        AgentsThreadComposer.takePrefill(widget.selectedChatId) ??
        AgentsThreadComposer.takePrefill(_activeChatId);
    if (text == null) return;
    // Files shared to this agent from the system share sheet ride along.
    final String? shareChat = widget.selectedChatId ?? _activeChatId;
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
    // Empty: only the focus (Home's "Ask" pill); the draft stays.
    if (text.isNotEmpty) {
      composerController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    composerFocusNode.requestFocus();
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
    if (target != null && (_activeChatId ?? widget.selectedChatId) != target) {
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

  bool _agentsThreadSend(String chatId, String text) {
    if (!mounted || _isSendingMessage || _isCurrentChatStreaming) return false;
    // A thread that is still loading would wipe the message it is handed
    // when its transcript lands; the caller tries again (Home's composer).
    if (_isLoadingChat) return false;
    if ((_activeChatId ?? widget.selectedChatId) != chatId) return false;
    unawaited(_sendComposerOrVoice(voiceText: text));
    return true;
  }

  /// AGENTS: the thread view remounts this screen when the host's replay
  /// lands, about a second after a thread opens. What the composer holds
  /// then (typed text, a share, attachments) goes to the screen that
  /// replaces this one instead of being lost.
  void _carryDraftAcrossRemount() {
    final String? chatId = _activeChatId ?? widget.selectedChatId;
    if (chatId == null || !AgentsThreadComposer.takeRemount(chatId)) return;
    if (_isSendingMessage) return;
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
    WorkspacesSetting.instance.removeListener(_onWorkspacesSettingChanged);
    if (widget.messengerMode) _carryDraftAcrossRemount();
    AgentsThreadComposer.detach(_agentsThreadSend); // AGENTS
    AgentsThreadComposer.prefillChanges.removeListener(_takeAgentsPrefill);
    _outboxSub?.cancel();
    _recallSub?.cancel();
    _followUps.dispose();
    _trigger.dispose();
    _fileHandler.dispose();
    WidgetsBinding.instance.removeObserver(_viewInsetRepin);
    AppLifecycleService.instance.removeOnResumeCallback(_handleAppResumed);
    AppLifecycleService.instance.removeOnPauseCallback(_handleAppPaused);
    if (_activeChatId != null) {
      _streamingHandler.cancelStream(_activeChatId);
      MultiplexSession.closeForChat(_activeChatId!);
    }
    // Tear down the streaming handler so its lifecycle observer
    // unregisters and the periodic snapshot timer is cancelled. Without
    // this each rebuild of the chat State leaks a registered pause
    // callback — and `dispose()` is also our last chance to flush the
    // in-flight snapshot to disk.
    _streamingHandler.dispose();
    persistenceHandler.dispose();
    NetworkStatusService.isOnlineListenable.removeListener(
      _networkStatusListener,
    );
    scrollController.removeListener(onScrollChanged);
    TtsAudioService.activeText.removeListener(_onSpeechPlaybackChanged);
    TtsAudioService.phase.removeListener(_onSpeechPlaybackChanged);
    composerController.removeListener(_onControllerChanged);
    if (_draftsOn) unawaited(_draftAutosave.flush());
    _draftAutosave.dispose();
    _composerCaretFollower.dispose();
    composerController.dispose();
    scrollController.dispose();
    _composerScrollController.dispose();
    WidgetsBinding.instance.removeObserver(_metricsObserver);
    TtsAudioService.phase.removeListener(_onSpeechPlaybackChanged);
    if (_messengerListening) {
      ChatReactionService.instance.removeListener(_onMessengerStoreChanged);
      ChatModelSelectionService.instance.removeListener(_onChatModelChanged);
    }
    composerFocusNode.dispose();
    _rawKeyboardListenerFocusNode.dispose();
    ModelSelectionDropdown.selectedModelListenable.removeListener(
      _modelSelectionListener,
    );
    _audioHandler.onLevelsChanged = null;
    _audioHandler.dispose();
    _voice?.dispose();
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
    if (kDebugMode) {
      debugPrint('');
    }
    if (kDebugMode) {
      debugPrint(
        '┌─────────────────────────────────────────────────────────────',
      );
    }
    if (kDebugMode) {
      debugPrint('│ 📂 [LOAD-CHAT-MOBILE] _loadChatById called');
    }
    if (kDebugMode) {
      debugPrint('│ 📂 [LOAD-CHAT-MOBILE] chatId param: $chatId');
    }
    if (kDebugMode) {
      debugPrint(
        '│ 📂 [LOAD-CHAT-MOBILE] Current _activeChatId: $_activeChatId',
      );
    }
    if (kDebugMode) {
      debugPrint(
        '│ 📂 [LOAD-CHAT-MOBILE] Sidebar expanded: ${widget.isSidebarExpanded}',
      );
    }
    if (kDebugMode) {
      debugPrint(
        '└─────────────────────────────────────────────────────────────',
      );
    }

    // Capture sidebar state NOW - before any async operations
    final bool sidebarWasExpanded = widget.isSidebarExpanded;

    // Synchronous fast path: if the requested chat is already in cache and
    // fully loaded, populate inline without entering async / showing the
    // spinner. This avoids a one-frame loading flash when switching between
    // already-loaded chats.
    if (chatId != null) {
      final StoredChat? cached = ChatStorageService.getChatById(chatId);
      if (cached != null && cached.isFullyLoaded) {
        if (kDebugMode) {
          debugPrint(
            '│ ⚡ [LOAD-CHAT-MOBILE] Sync fast path for $chatId (${cached.messages.length} msgs)',
          );
        }
        _activeChatId = cached.id;
        // Returning to a chat whose regenerate was still running in the
        // background: re-arm its seed so the now-foreground answer folds.
        restoreVariantSeedForChat(cached.id);
        unawaited(
          MultiplexSession.openForChat(cached.id).catchError((e) {
            if (kDebugMode) {
              debugPrint('⚠️ MultiplexSession.openForChat failed: $e');
            }
          }),
        );
        _applyLoadedChat(cached, sidebarWasExpanded);
        return;
      }
    }

    // Slow path: cache miss or stale → show spinner, go async
    setState(() {
      _isLoadingChat = true;
    });

    // Use async function to handle lazy loading
    _loadChatByIdAsync(chatId, sidebarWasExpanded);
  }

  /// Apply a fully-loaded [StoredChat] to UI state synchronously: rebuild
  /// `_messages`, run stale-tool-call recovery, splice in any buffered
  /// streaming content, and clear `_isLoadingChat` in a single `setState`.
  ///
  /// Assumes `_activeChatId` has already been set to `chat.id` by the caller
  /// and `MultiplexSession.openForChat` has been triggered.
  void _applyLoadedChat(StoredChat chat, bool sidebarWasExpanded) {
    if (!mounted) return;
    _migrateLegacyVoiceHistory(chat.id);

    // Use the shared ChatMessage->raw-map bridge so mobile and desktop stay in
    // lockstep (it carries modelId/provider/images/attachments/toolCalls/
    // contentBlocks AND the local-only messageId/status/queueId needed to keep
    // stable bubble identity + the "Continue generation" affordance on reload).
    final List<Map<String, String>> newMessages = chat.messages
        .map(ChatUiHelpers.messageToRawMap)
        .toList();

    final String? activeChatId = _activeChatId;

    // Stale-tool-call recovery (skip if a stream is in flight or just
    // completed — the streaming flow handles its own finalization).
    var recoveredStaleCalls = false;
    if (activeChatId != null &&
        !_streamingHandler.isChatStreaming(activeChatId) &&
        !_streamingHandler.hasCompletedStream(activeChatId)) {
      for (final message in newMessages) {
        if (ChatUiHelpers.finalizeStaleToolCallsInRawMessage(message)) {
          recoveredStaleCalls = true;
        }
      }
    }

    // Splice buffered streaming content (if any) into the freshly-built list
    // before it lands in _messages, so the user never sees a stale snapshot.
    final bool chatIsStreaming =
        activeChatId != null && _streamingHandler.isChatStreaming(activeChatId);
    final bool chatHasCompletedStream =
        activeChatId != null &&
        _streamingHandler.hasCompletedStream(activeChatId);

    if (activeChatId != null && (chatIsStreaming || chatHasCompletedStream)) {
      // Prefer the StreamingManager's background snapshot — captured at
      // stream start (placeholder appended) with the live buffer overlaid by
      // getBackgroundMessages. The cache copy can be stale or even missing
      // the placeholder entirely if the user switched chats within the
      // first snapshot-flush window (the "Thinking..." placeholder is not
      // persisted synchronously). Falling back to in-place splice when no
      // background snapshot exists.
      final bgMessages = _streamingHandler.getBackgroundMessages(activeChatId);
      if (bgMessages != null && bgMessages.isNotEmpty) {
        newMessages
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
        if (chatHasCompletedStream) {
          _streamingHandler.consumeCompletedStream(activeChatId);
        }
      } else {
        final int? streamingMsgIndex = _streamingHandler
            .getStreamingMessageIndex(activeChatId);
        if (streamingMsgIndex != null &&
            streamingMsgIndex >= 0 &&
            streamingMsgIndex < newMessages.length) {
          final String? bufferedContent = _streamingHandler.getBufferedContent(
            activeChatId,
          );
          final String? bufferedReasoning = _streamingHandler
              .getBufferedReasoning(activeChatId);

          if (bufferedContent != null) {
            final Map<String, String> updatedMessage = Map<String, String>.from(
              newMessages[streamingMsgIndex],
            );
            updatedMessage['text'] = bufferedContent;
            updatedMessage['reasoning'] = bufferedReasoning ?? '';
            newMessages[streamingMsgIndex] = updatedMessage;
            if (chatHasCompletedStream) {
              _streamingHandler.consumeCompletedStream(activeChatId);
            }
          }
        }
      }
    }

    setState(() {
      _messages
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
              messages: _messages
                  .map((m) => Map<String, String>.from(m))
                  .toList(),
              chatId: activeChatId,
              waitForCompletion: false,
              isOffline: _isOffline,
              silent: true,
            )
            .catchError((error) {
              if (kDebugMode) {
                debugPrint('persistChat (recover stale) failed: $error');
              }
              return null;
            }),
      );
    }

    // Opening an existing chat should *start* at the bottom, not animate.
    scrollChatToBottom(force: true, animate: false);
    // Use captured sidebar state to prevent focus when sidebar was open
    if (_mayFocusOnLoad && !sidebarWasExpanded && !widget.isSidebarExpanded) {
      composerFocusNode.requestFocus();
    }
    // Follow-ups typed during a turn that the app did not live to send.
    unawaited(_restoreParkedFollowUps(chat.id));
  }

  Future<void> _loadChatByIdAsync(
    String? chatId,
    bool sidebarWasExpanded,
  ) async {
    if (!mounted) return;

    if (chatId == null) {
      // New chat - clear everything
      if (kDebugMode) {
        debugPrint(
          '│ 📂 [LOAD-CHAT-MOBILE] chatId is NULL - clearing for new chat',
        );
      }
      setState(() {
        _messages.clear();
        _messageRenderCache.clear();
        _rowMemo.clear();
        _rowExtents.clear();
        _fileHandler.clearAll();
        messageActionsHandler.cancelEdit();
        _activeChatId = null;
        _isLoadingChat = false;
        showScrollToBottom = false;
      });
      scrollChatToBottom(force: true, animate: false);
      if (_mayFocusOnLoad && !sidebarWasExpanded && !widget.isSidebarExpanded) {
        composerFocusNode.requestFocus();
      }
      return;
    }

    // Find chat by ID
    StoredChat? storedChat = ChatStorageService.getChatById(chatId);

    if (storedChat != null) {
      // LAZY LOADING: Check if chat is fully loaded
      if (!storedChat.isFullyLoaded) {
        if (kDebugMode) {
          debugPrint(
            '│ 📂 [LOAD-CHAT-MOBILE] Chat $chatId not fully loaded, fetching...',
          );
        }
        storedChat = await ChatStorageService.loadFullChat(chatId);

        // Check for stale load after async operation
        if (!mounted) return;
      }

      if (storedChat != null && storedChat.isFullyLoaded) {
        if (kDebugMode) {
          debugPrint(
            '│ 📂 [LOAD-CHAT-MOBILE] FOUND chat $chatId with ${storedChat.messages.length} messages',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '│ 📂 [LOAD-CHAT-MOBILE] Setting _activeChatId = ${storedChat.id}',
          );
        }
        _activeChatId = storedChat.id;
        // Returning to a chat whose regenerate was still running in the
        // background: re-arm its seed so the now-foreground answer folds.
        restoreVariantSeedForChat(storedChat.id);
        unawaited(
          MultiplexSession.openForChat(storedChat.id).catchError((e) {
            if (kDebugMode) {
              debugPrint('⚠️ MultiplexSession.openForChat failed: $e');
            }
          }),
        );
        _applyLoadedChat(storedChat, sidebarWasExpanded);
        return;
      }

      // Chat load failed - treat as new chat
      if (kDebugMode) {
        debugPrint('│ ⚠️ [LOAD-CHAT-MOBILE] Chat $chatId load failed!');
      }
    } else {
      // Chat not found - treat as new chat
      if (kDebugMode) {
        debugPrint('│ ⚠️ [LOAD-CHAT-MOBILE] Chat $chatId NOT FOUND!');
      }
      if (kDebugMode) {
        debugPrint(
          '│ ⚠️ [LOAD-CHAT-MOBILE] Available chats: ${ChatStorageService.savedChats.map((c) => c.id).take(5).toList()}...',
        );
      }
      if (kDebugMode) {
        debugPrint(
          '│ ⚠️ [LOAD-CHAT-MOBILE] Treating as new chat, setting _activeChatId = null',
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _messages.clear();
      _messageRenderCache.clear();
      _rowMemo.clear();
      _rowExtents.clear();
      _fileHandler.clearAll();
      messageActionsHandler.cancelEdit();
      _activeChatId = null;
      _isLoadingChat = false;
      showScrollToBottom = false;
    });
    scrollChatToBottom(force: true, animate: false);
    if (_mayFocusOnLoad && !sidebarWasExpanded && !widget.isSidebarExpanded) {
      composerFocusNode.requestFocus();
    }
  }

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

  // ---------------------------------------------------------------------------
  // Answer-version pager (OpenAI-style ‹ k/n › on regenerated answers).
  // ---------------------------------------------------------------------------

  // RegenVariantSeedMixin hook: the seed logic is shared with desktop; this
  // State only has to name the chat that owns the visible message list.
  @override
  String? get variantActiveChatId => _activeChatId;

  void newChat() {
    // Preserve the seed for a still-running turn on the chat we are leaving so
    // its background completion can still fold (mirrors _loadChatById).
    stashVariantSeedForBackground();
    if (kDebugMode) {
      debugPrint(
        '🆕 [NewChat] Starting newChat(), current _activeChatId: $_activeChatId',
      );
    }

    // Capture current chat data for background persistence
    final chatIdToSave = _activeChatId;
    final messagesToSave = _messages.isNotEmpty
        ? _messages.map((m) => Map<String, String>.from(m)).toList()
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

    if (_draftsOn) {
      unawaited(_draftAutosave.leave(_activeChatId, composerController.text));
    }
    // Clear UI immediately for instant response
    setState(() {
      _messages.clear();
      _messageRenderCache.clear();
      _rowMemo.clear();
      _rowExtents.clear();
      _activeChatId = null;
      _voiceChatId = null;
      _fileHandler.clearAll();
      composerController.clear();
      messageActionsHandler.cancelEdit();
    });

    // Notify parent that we're now on a new chat (null ID)
    widget.onChatIdChanged(null);
    if (kDebugMode) {
      debugPrint('🆕 [NewChat] After setState, _activeChatId: $_activeChatId');
    }
    scrollChatToBottom(force: true);
    if (_mayFocusOnLoad && !widget.isSidebarExpanded) {
      composerFocusNode.requestFocus();
    }

    // Persist old chat in background (don't await).
    // CRITICAL: Use silent=true to prevent onChatIdAssigned from changing
    // the selected chat - we're now on a NEW chat!
    // No need to call loadSavedChatsForSidebar() — persistChat() updates
    // local state and fires notifyChanges(), which the sidebar picks up
    // via its changes stream listener.
    //
    // Also: skip persisting if the old chat was just deleted. Without this,
    // `_handleChatDeleted` → `newChat()` would schedule a save of the chat
    // we just removed, and any race against the persistence handler's own
    // `wasRecentlyDeleted` guard could resurrect it in Supabase.
    if (messagesToSave != null &&
        chatIdToSave != null &&
        !ChatStorageState.wasRecentlyDeleted(chatIdToSave)) {
      unawaited(
        persistenceHandler
            .persistChat(
              messages: messagesToSave,
              chatId: chatIdToSave,
              waitForCompletion: false,
              isOffline: _isOffline,
              silent: true,
              commit: !oldChatTurnRunning,
            )
            .catchError((error) {
              if (kDebugMode) {
                debugPrint('persistChat (newChat background) failed: $error');
              }
              return null;
            }),
      );
    }
    if (kDebugMode) {
      debugPrint('🆕 [NewChat] Background operations started');
    }
  }

  // --- AUDIO HANDLERS ---

  Future<void> _handleMicTap() async {
    // The level meter listens to `_audioHandler.levelsListenable` and
    // repaints alone; the screen rebuilds only on start and stop (CHAT-246).
    final change = await _audioHandler.toggleRecording(
      accessToken: SupabaseService.auth.currentSession?.accessToken,
    );
    if (!mounted) return;
    setState(() {});

    if (change == AudioRecordingChange.failed) {
      showSnackBar(AppLocalizations.of(context)!.micAccessFailed);
    }
  }

  Future<void> _handleAudioSend() async {
    if (!_audioHandler.isMicActive || _audioHandler.isTranscribingAudio) {
      return;
    }
    final l = AppLocalizations.of(context)!;

    bool sessionLookupFailed = false;
    final result = await _audioHandler.stopAndTranscribe(
      apiService: _chatApiService,
      getAccessToken: () async {
        final session = await _streamingHandler.getSessionSafely();
        sessionLookupFailed = session == null;
        return session?.accessToken;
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
      if (!sessionLookupFailed) {
        showSnackBar(result.error ?? l.transcriptionFailed);
      }
      return;
    }

    if (result.text != null && result.text!.isNotEmpty) {
      setState(() {
        composerController.text = result.text!;
        composerController.selection = TextSelection.fromPosition(
          TextPosition(offset: result.text!.length),
        );
      });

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

  // --- FILE HANDLERS ---

  /// The attachment menu, anchored to the plus button in the same style as
  /// the mode menu. It used to be a sheet sliding up from the bottom edge,
  /// which looked like a different app every time it appeared.
  Future<void> _handleAddAttachmentTap(BuildContext anchorContext) async {
    if (!mounted) return;
    final bool supportsImages = modelSupportsImageInput;
    final Color iconFg = Theme.of(context).resolvedIconColor;
    final l10n = AppLocalizations.of(context)!;

    final choice = await _showAnchoredComposerMenu<_AttachChoice>(
      anchorContext: anchorContext,
      items: <PopupMenuEntry<_AttachChoice>>[
        _composerMenuRow(
          value: _AttachChoice.camera,
          iconFg: iconFg,
          icon: Icons.photo_camera_outlined,
          label: l10n.camera,
          isEnabled: supportsImages,
        ),
        _composerMenuRow(
          value: _AttachChoice.photos,
          iconFg: iconFg,
          icon: Icons.photo_library_outlined,
          label: l10n.photos,
          isEnabled: supportsImages,
        ),
        _composerMenuRow(
          value: _AttachChoice.files,
          iconFg: iconFg,
          icon: Icons.attach_file,
          label: l10n.files,
        ),
        _composerMenuRow(
          value: _AttachChoice.chatReference,
          iconFg: iconFg,
          icon: Icons.chat_bubble_outline,
          label: l10n.chatReferenceAction,
        ),
        if (_workspacesEnabled)
          _composerMenuRow(
            value: _AttachChoice.workspace,
            iconFg: iconFg,
            icon: Icons.folder_outlined,
            label: _selectedWorkspaceId == null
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
          currentChatId: _activeChatId,
        );
        if (file != null && mounted) _fileHandler.addReadyFile(file);
      case _AttachChoice.workspace:
        if (!anchorContext.mounted) return;
        await _openWorkspaceMenu(anchorContext);
    }
  }

  /// One row of a composer menu — same metrics as the mode menu.
  PopupMenuItem<T> _composerMenuRow<T>({
    required T value,
    required Color iconFg,
    required IconData icon,
    required String label,
    bool isEnabled = true,
    bool isSelected = false,
  }) {
    final Color color = isEnabled ? iconFg : iconFg.withValues(alpha: 0.35);

    return PopupMenuItem<T>(
      value: value,
      enabled: isEnabled,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          AppIcon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
          if (isSelected) ...[
            const SizedBox(width: 12),
            AppIcon(Icons.check, size: 18, color: color),
          ],
        ],
      ),
    );
  }

  /// Open a menu anchored to a composer button. It leaves the focus and
  /// so the keyboard alone.
  Future<T?> _showAnchoredComposerMenu<T>({
    required BuildContext anchorContext,
    required List<PopupMenuEntry<T>> items,
  }) {
    final theme = Theme.of(anchorContext);
    return showAnchoredMenu<T>(
      anchorContext,
      items: items,
      color: theme.colorScheme.surfaceContainerLow,
      borderColor: theme.resolvedIconColor.withValues(alpha: 0.3),
      // The attach and workspace menus are read against the chat behind
      // them, the same as the model picker, so they keep the frame that says
      // where the list ends.
      outlined: true,
    );
  }

  /// The workspace in use, shown beside the mode pill — not floating over
  /// the middle of the chat, where it covered the conversation. Tapping it
  /// opens the same workspace menu the plus button does.
  Widget _buildWorkspaceChip(Color iconFg) {
    final workspace = WorkspaceStorageService.getWorkspace(
      _selectedWorkspaceId!,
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

    final choice = await _showAnchoredComposerMenu<_WorkspaceChoice>(
      anchorContext: anchorContext,
      items: <PopupMenuEntry<_WorkspaceChoice>>[
        _composerMenuRow(
          value: const _WorkspaceChoice.pick(null),
          iconFg: iconFg,
          icon: Icons.close,
          label: 'No workspace',
          isSelected: _selectedWorkspaceId == null,
        ),
        for (final workspace in workspaces)
          _composerMenuRow(
            value: _WorkspaceChoice.pick(workspace.id),
            iconFg: iconFg,
            icon: Icons.folder_outlined,
            label: workspace.name,
            isSelected: workspace.id == _selectedWorkspaceId,
          ),
        _composerMenuRow(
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
    setState(() => _selectedWorkspaceId = id);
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
    // Clear current chat and set workspace
    setState(() {
      _activeChatId = null;
      _voiceChatId = null;
      _messages.clear();
      _messageRenderCache.clear();
      _rowMemo.clear();
      _rowExtents.clear();
      messageActionsHandler.cancelEdit();
      _selectedWorkspaceId = workspaceId;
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

    final bool isActiveChat = _activeChatId == chatId;
    // Never into a row that is not the answer (stream_window_guard.dart).
    if (mounted && isActiveChat && _streamRowReady(chatId, index)) {
      setState(() {
        ChatUiHelpers.replaceMessageField(
          _messages,
          index,
          'toolCalls',
          toolCallsJson,
        );
      });
      unawaited(persistChat(commit: false));
      _voice?.noteTurnTools(chatId, toolCallsJson);
      return;
    }

    if (!isActiveChat) {
      _voice?.noteTurnTools(chatId, toolCallsJson);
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
                  'updateBackgroundChatMessage (toolCalls) failed: $error',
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

    final isActiveChat = _activeChatId == chatId;
    final Map<String, String> images = <String, String>{
      'images': jsonEncode(imagePaths),
      'imageMetas': imageMetasJson,
      'toolCalls': toolCallsJson,
    };
    if (imageCostEur != null) images['imageCostEur'] = imageCostEur;
    if (imageGeneratedAt != null) images['imageGeneratedAt'] = imageGeneratedAt;
    if (mounted && isActiveChat && index >= 0 && index < _messages.length) {
      final Map<String, String> message = Map<String, String>.from(
        _messages[index],
      )..addAll(images);
      setState(() {
        _messages[index] = message;
      });
      unawaited(persistChat(commit: false));
      _voice?.noteTurnImages(chatId, message);
    } else if (!isActiveChat) {
      _voice?.noteTurnImages(chatId, images);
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
                  'updateBackgroundChatMessage (toolImages) failed: $error',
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
    final bool isActiveChat = _activeChatId == chatId;
    if (mounted && isActiveChat && _streamRowReady(chatId, index)) {
      setState(() {
        final message = Map<String, String>.from(_messages[index]);
        message['contentBlocks'] = contentBlocksJson;
        _messages[index] = message;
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
                  'updateBackgroundChatMessage (contentBlocks) failed: $error',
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
    final bool isActiveChat = _activeChatId == chatId;
    if (!(mounted && isActiveChat && index >= 0 && index < _messages.length)) {
      return;
    }

    setState(() {
      ChatUiHelpers.replaceMessageField(
        _messages,
        index,
        'debugRequests',
        ChatUiHelpers.appendDebugRequest(
          _messages[index]['debugRequests'],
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
    _voice?.completeTurn(chatId, index, content);
    // The turn is over (done, cut, stopped, failed): its payload must not
    // be queued later by another send of this chat.
    _sendsInFlight.remove(chatId);
    if (kDebugMode) {
      debugPrint(
        '✅ [FinalizeMessage] chatId: $chatId, index: $index, _activeChatId: $_activeChatId',
      );
    }

    // CRITICAL: Clear flags now that streaming is complete
    // This allows realtime updates and didUpdateWidget to proceed
    if (_isSendingMessage) {
      _isSendingMessage = false;
      if (kDebugMode) {
        debugPrint('✅ [FinalizeMessage] Cleared _isSendingMessage flag');
      }
    }
    // RELEASE GLOBAL LOCK when streaming completes
    if (ChatStorageService.isMessageOperationInProgress) {
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint(
          '🔓 [FinalizeMessage] GLOBAL LOCK RELEASED (stream complete)',
        );
      }
    }

    // Streaming ended: drop the per-token live snapshot so the finalized
    // bubble renders from the persisted message text, not a stale live value.
    ChatRuntimeRegistry.instance.lookup(chatId)?.streamingLive.value = null;

    // Check if this is the active chat (for UI updates)
    final bool isActiveChat = _activeChatId == chatId;

    if (mounted && isActiveChat) {
      // Only check bounds for active chat (where _messages belongs to this chat)
      if (index < 0 || index >= _messages.length) return;

      // Update UI only for active chat
      setState(() {
        final Map<String, String> message = Map<String, String>.from(
          _messages[index],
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
        _messages[index] = message;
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
                    'updateBackgroundChatMessage (background-final) failed: $error',
                  );
                }
              }),
        );
      }

      // Drain the message queue — if the user typed while AI was responding.
      _drainPendingMessage();
    } else if (!isActiveChat) {
      // User switched to a different chat - _messages belongs to the OTHER chat!
      // DO NOT check _messages.length - it's the wrong chat's message list.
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
        final List<Map<String, String>> fullMessages = bgMessages.map((m) {
          final converted = <String, String>{};
          m.forEach((key, value) {
            if (value == null) return;
            converted[key] = value is String ? value : value.toString();
          });
          return converted;
        }).toList();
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
                  debugPrint('persistChat (chat-switched full) failed: $error');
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
                    'updateBackgroundChatMessage (chat-switched) failed: $error',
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
    _followUps.leaveChat(_activeChatId);
    restoredAttachmentIds.clear();
    _flyInKey = null;
  }

  /// Cancel the queued follow-ups and put their text back into the
  /// composer, in the order they were typed, so the user can edit or discard
  /// it instead of losing it. A draft typed meanwhile stays first.
  void _cancelPendingMessage() {
    final String? queued = _followUps.drainToText();
    if (queued == null) return;
    final String draft = composerController.text;
    final String restored = draft.trim().isEmpty ? queued : '$draft\n\n$queued';
    void apply() {
      composerController.text = restored;
      composerController.selection = TextSelection.collapsed(
        offset: restored.length,
      );
    }

    if (mounted) {
      setState(apply);
    } else {
      apply();
    }
  }

  // --- OFFLINE OUTBOX (docs/OFFLINE_SEND.md) ---

  /// The document attachments of a send as JSON (file name + markdown), or
  /// null when there are none.
  String? _documentsJsonFor(List<AttachedFile> files) {
    final docs = files
        .where((f) => !f.isImage && f.markdownContent != null)
        .map(
          (f) => {
            'fileName': f.fileName,
            'markdownContent': f.markdownContent!,
          },
        )
        .toList();
    return docs.isEmpty ? null : jsonEncode(docs);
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
        _messages,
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
        _messages,
        userIdx: userIdx,
        placeholderIdx: placeholderIdx,
        error: e.toString(),
      );
      mounted ? setState(fail) : fail();
    }
    unawaited(
      persistenceHandler.persistChat(
        messages: _messages,
        chatId: payload.chatId,
        isOffline: true,
      ),
    );
    return ok;
  }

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
        debugPrint('[Mobile-Voice] enqueue failed: ${e.runtimeType}');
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
      unawaited(
        persistenceHandler.persistChat(
          messages: offScreen,
          chatId: chatId,
          isOffline: true,
          silent: true,
        ),
      );
      return;
    }
    setState(() => _messages.add(bubble));
    unawaited(
      persistenceHandler.persistChat(
        messages: _messages,
        chatId: chatId,
        isOffline: true,
      ),
    );
    if (isNewChat) widget.onChatIdChanged(chatId);
    scrollChatToBottom(force: true);
  }

  /// The streaming handler's hook: the send failed on the network before
  /// the server accepted it. Queue it instead of showing an error.
  Future<bool> _onSendNotAccepted(String chatId, int placeholderIndex) async {
    final payload = _sendsInFlight.remove(chatId);
    if (payload == null || _activeChatId != chatId) return false;
    final userIdx = placeholderIndex - 1;
    if (userIdx < 0 ||
        userIdx >= _messages.length ||
        _messages[userIdx]['sender'] != 'user') {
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
    _isSendingMessage = false;
    ChatStorageService.isMessageOperationInProgress = false;
    _drainPendingMessage();
    return true;
  }

  /// Whether a stream update for row [index] can be written now, after a
  /// rebuild of the window when the row moved (stream_window_guard.dart).
  bool _streamRowReady(String chatId, int index) =>
      StreamWindowGuard.canApply(_messages, index) ||
      (rebuildStreamWindow(chatId, index) &&
          StreamWindowGuard.canApply(_messages, index));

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
      _streamingHandler.getBackgroundMessages(chatId),
      index,
    );
    if (rows == null) return false;
    setState(() {
      _messages
        ..clear()
        ..addAll(rows);
      _messageRenderCache.clear();
      _rowMemo.clear();
      _rowExtents.clear();
    });
    return true;
  }

  /// A failed message of the chat on screen came back for editing: its
  /// text goes after the draft in the composer.
  void _onComposerRecall(ComposerRecallEvent event) {
    if (!mounted || event.chatId != _activeChatId) return;
    final String merged = ComposerRecall.merge(
      composerController.text,
      event.text,
    );
    composerController.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
    composerFocusNode.requestFocus();
  }

  /// The outbox wrote into [chatId] (a reply, a transcript, an uploaded
  /// image, a deleted row). The open chat reloads from storage unless a
  /// turn runs, which saves its own list and would be overwritten.
  Future<void> _onOutboxChangedChat(String chatId) async {
    if (chatId != _activeChatId) return;
    if (_isSendingMessage || _isCurrentChatStreaming) return;
    final chat = await ChatStorageService.loadFullChat(chatId);
    if (!mounted || chat == null || !chat.isFullyLoaded) return;
    if (chatId != _activeChatId ||
        _isSendingMessage ||
        _isCurrentChatStreaming) {
      return;
    }
    setState(() {
      _messages
        ..clear()
        ..addAll(chat.messages.map(ChatUiHelpers.messageToRawMap));
      _messageRenderCache.clear();
      _rowMemo.clear();
    });
  }

  /// Restores parked follow-ups of the chat just opened and sends them.
  Future<void> _restoreParkedFollowUps(String chatId) async {
    final bool restored = await _followUps.restoreParked(chatId);
    if (!restored || !mounted) return;
    setState(() {});
    if (!_isSendingMessage && !_isCurrentChatStreaming) {
      _drainPendingMessage();
    }
  }

  /// The turn ended: steers it did not take become queued, then the oldest
  /// queued message goes out as its own turn. It is sent as given (the
  /// voice-task path), so a draft in the composer is never touched (bead
  /// cowork-vc1l).
  ///
  /// [turnChatId] is the chat whose turn ended, taken at the first call; a
  /// retry for a chat the screen no longer shows does nothing, and a
  /// screen that is gone touches nothing.
  void _drainPendingMessage([String? turnChatId, bool retry = false]) {
    if (!mounted) return;
    final String? chatId = retry ? turnChatId : _activeChatId;
    if (_activeChatId != chatId) return;
    if (!retry) _followUps.onTurnEnded();
    if (!_followUps.hasQueued) return;
    if (_isSendingMessage || _isCurrentChatStreaming) {
      // The send of the turn is still closing; try again shortly.
      if (_drainRetries++ < 20) {
        Future<void>.delayed(
          const Duration(milliseconds: 250),
          () => _drainPendingMessage(chatId, true),
        );
      }
      return;
    }
    _drainRetries = 0;
    final QueuedFollowUp? next = _followUps.takeNext();
    if (next == null) return;
    setState(() {});
    if (kDebugMode) {
      debugPrint(
        '📋 [DrainQueue] Sending queued message (${next.text.length} chars)',
      );
    }
    unawaited(_sendComposerOrVoice(voiceText: next.text));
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
        _sendsNextToWork &&
        (_isCurrentChatStreaming || _isSendingMessage) &&
        composerController.text.trim().isNotEmpty) {
      await _detachForSideSend();
    }
    // Prevent double-send on slow network (user tapping send repeatedly)
    if (_isSendingMessage) return;

    // SET GLOBAL LOCK IMMEDIATELY - before any async operations or early returns
    // This prevents didUpdateWidget from loading a different chat during send
    ChatStorageService.isMessageOperationInProgress = true;
    if (kDebugMode) {
      debugPrint('🔒 [SendMessage] GLOBAL LOCK SET');
    }

    if (_isCurrentChatStreaming) {
      // A voice task never queues here: the voice queue waits for the chat.
      if (voiceText != null) return;
      // AI is still streaming — queue the message instead of cancelling.
      final text = composerController.text.trim();
      if (text.isNotEmpty) {
        if (mounted) {
          setState(() => _followUps.enqueue(text));
        } else {
          _followUps.enqueue(text);
        }
        composerController.clear();
        if (kDebugMode) {
          debugPrint(
            '📋 [SendMessage] Queued pending message (${text.length} chars)',
          );
        }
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
      if (kDebugMode) {
        debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (uploading)');
      }
      return;
    }

    // Check if a model is selected
    if (selectedModelId.isEmpty) {
      showSnackBar('Please select a model first');
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (no model selected)');
      }
      return;
    }

    // Set flag to block realtime updates during send operation
    _isSendingMessage = true;
    if (kDebugMode) {
      debugPrint(
        '📨 [SendMessage] Starting send, _activeChatId BEFORE: $_activeChatId',
      );
    }

    // CRITICAL FIX: Sync _activeChatId with widget.selectedChatId if out of sync
    // This handles cases where _activeChatId was cleared but user is still on existing chat
    if (_activeChatId == null && widget.selectedChatId != null) {
      _activeChatId = widget.selectedChatId;
      // May be a return to a chat with a background regenerate still running.
      restoreVariantSeedForChat(widget.selectedChatId);
      if (kDebugMode) {
        debugPrint(
          '⚠️ [SendMessage] SYNCED _activeChatId with widget.selectedChatId: $_activeChatId',
        );
      }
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
      _isSendingMessage = false;
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (empty input)');
      }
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
          systemPrompt: _systemPrompt,
          getProviderSlug: ensureProviderSlugForCurrentModel,
        );

    if (!validationResult.isValid) {
      _isSendingMessage = false;
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (invalid message)');
      }
      showSnackBar(validationResult.errorMessage ?? 'Invalid message');
      return;
    }

    // Check if widget was disposed during async operation
    if (!mounted) {
      _isSendingMessage = false;
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint(
          '🔓 [SendMessage] GLOBAL LOCK RELEASED (widget disposed during prepareMessage)',
        );
      }
      return;
    }

    // Generate chat ID if new chat and capture it immediately
    // CRITICAL: Capture the chatId in a local variable to prevent race conditions.
    // _activeChatId could be changed by callbacks during async operations below.
    // An id a voice call made for a new chat is still a new chat here: it
    // is not stored yet and has no title.
    final bool isNewChat =
        _activeChatId == null || _activeChatId == _voiceChatId;
    _voiceChatId = null;
    _activeChatId ??= _uuid.v4();
    final String chatIdForThisMessage = _activeChatId!;
    if (kDebugMode) {
      debugPrint(
        '📨 [SendMessage] _activeChatId AFTER: $_activeChatId (isNewChat: $isNewChat)',
      );
    }
    if (kDebugMode) {
      debugPrint(
        '📨 [SendMessage] Using chatIdForThisMessage: $chatIdForThisMessage',
      );
    }

    // Extract prepared values from validation result
    final String displayMessageText = validationResult.displayMessageText!;
    final List<String>? imageDataUrls = validationResult.images;

    // CRITICAL: Capture attached files BEFORE clearing them
    // These need to be passed to the streaming handler for the API call
    final List<AttachedFile> attachedFilesForApi = voiceText == null
        ? List.from(_fileHandler.attachedFiles)
        : <AttachedFile>[];
    if (kDebugMode) {
      debugPrint(
        '📎 [SendMessage] Captured ${attachedFilesForApi.length} attached files for API call',
      );
    }

    // Add user message
    setState(() {
      if (replyForSend != null) _replyDrafts.remove(_messengerChatKey);
      // Store message with images and attachments (if any)
      final userMessage = {
        'sender': 'user',
        'text': displayMessageText,
        'reasoning': '',
        'modelId': selectedModelId,
        'provider': selectedProviderSlug ?? '',
        // The send time. The bubble no longer draws it, but the reaction
        // key, the roster's newest-message time and the model's
        // `[Sent: …]` line (prompt_context.dart) read it.
        'sentAt': DateTime.now().toIso8601String(),
      };
      // A dictated message draws as a voice bubble (no audio is stored).
      // Only a composer send was dictated: a voice-call task and an OpenUI
      // message both arrive as [voiceText] and must not take the mark.
      if (voiceText == null) {
        userMessage.addAll(
          DictationTracker.instance.takeFor(displayMessageText),
        );
      }

      // Store images as JSON-encoded string if present
      if (imageDataUrls != null && imageDataUrls.isNotEmpty) {
        userMessage['images'] = jsonEncode(imageDataUrls);
      }

      // Store document attachments as JSON-encoded string if present
      final documentAttachments = attachedFilesForApi
          .where((f) => !f.isImage && f.markdownContent != null)
          .map(
            (f) => {
              'fileName': f.fileName,
              'markdownContent': f.markdownContent!,
            },
          )
          .toList();

      if (documentAttachments.isNotEmpty) {
        userMessage['attachments'] = jsonEncode(documentAttachments);
        if (kDebugMode) {
          debugPrint(
            '📄 [AttachmentDebug] Storing ${documentAttachments.length} attachments',
          );
        }
      }

      // Store original AttachedFile objects for resend functionality
      if (attachedFilesForApi.isNotEmpty) {
        userMessage['attachedFilesJson'] = jsonEncode(
          attachedFilesForApi.map((f) => f.toJson()).toList(),
        );
        if (kDebugMode) {
          debugPrint(
            '💾 [AttachmentDebug] Storing ${attachedFilesForApi.length} attached files for resend',
          );
        }
      }

      _messages.add(userMessage);
      // Mark this message so its list item flies up on entrance, and pin it:
      // the question goes to the top of the viewport and the answer arrives
      // underneath it, instead of the list staying glued to the bottom and
      // scrolling the question away after the first few lines.
      _flyInKey = ChatUiHelpers.stableUiKey(userMessage, _uuid);
      _pinnedUiKey = _flyInKey;
      if (kDebugMode) {
        debugPrint(
          '💾 [MessageDebug] Message added to _messages list. Total messages: ${_messages.length}',
        );
      }

      // A voice task leaves the reader's draft and attachments alone.
      if (voiceText == null) {
        composerController.clear();
        // The text is a message now. A send the outbox refuses puts it
        // back, and the composer listener keeps it as the draft again.
        if (_draftsOn) unawaited(_draftAutosave.sent(_activeChatId));
        // Always clear attachments after sending (not just uploaded ones)
        // Clear directly without relying on callback since we're already in setState
        if (_fileHandler.attachedFiles.isNotEmpty) {
          _fileHandler.attachedFiles.clear();
        }
      }
      _messages.add({
        'sender': 'ai',
        'text': 'Thinking...',
        'reasoning': '',
        'modelId': selectedModelId,
        'provider': selectedProviderSlug ?? '',
        'startedAt': DateTime.now().toIso8601String(),
      });
    });

    final int placeholderIndex = _messages.length - 1;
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
    final String? documentsForQueue = _documentsJsonFor(attachedFilesForApi);
    final String? attachedFilesForQueue = attachedFilesForApi.isEmpty
        ? null
        : jsonEncode(attachedFilesForApi.map((f) => f.toJson()).toList());
    if (OfflineSendBridge.mustQueue(
      chatIdForThisMessage,
      imagePaths: imageDataUrls,
    )) {
      // Resolve the system prompt the same way the online path does, so the
      // replay later behaves identically (workspace context, etc.).
      final resolvedSystemPrompt = await _resolveSystemPromptForSend();
      final payload = OfflineSendPayload(
        chatId: chatIdForThisMessage,
        messageText: validationResult.aiPromptContent ?? displayMessageText,
        modelId: selectedModelId,
        providerSlug: selectedProviderSlug ?? '',
        systemPrompt: resolvedSystemPrompt,
        imagesJson: imageDataUrls != null && imageDataUrls.isNotEmpty
            ? jsonEncode(imageDataUrls)
            : null,
        attachmentsJson: documentsForQueue,
        attachedFilesJson: attachedFilesForQueue,
        maxTokens: validationResult.maxResponseTokens,
        reasoningEffort: clampedReasoningEffort(
          selectedModelId,
          selectedProviderSlug,
        ),
      );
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
      _isSendingMessage = false;
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (queued offline)');
      }
      return;
    }

    // Save the chat before the turn starts, for a reliable chat ID. On this
    // device only: the cloud gets the chat once, when the turn ends.
    // Use the captured chatIdForThisMessage to ensure consistency
    final storedChat = await persistenceHandler.persistChat(
      messages: _messages,
      chatId: chatIdForThisMessage,
      waitForCompletion: true,
      isOffline: _isOffline,
      commit: false,
    );

    // Check if widget was disposed during persist operation
    if (!mounted) {
      _isSendingMessage = false;
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint(
          '🔓 [SendMessage] GLOBAL LOCK RELEASED (widget disposed during persistChat)',
        );
      }
      return;
    }

    // Verify the stored chat ID matches what we expected
    if (storedChat != null && storedChat.id != chatIdForThisMessage) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ [ChatDebug] Chat ID mismatch! Expected: $chatIdForThisMessage, Got: ${storedChat.id}',
        );
      }
    }

    // Keep _activeChatId in sync (should already be correct, but ensure consistency)
    if (storedChat != null) {
      if (storedChat.id != chatIdForThisMessage) {
        ChatTurnStats.instance.rename(chatIdForThisMessage, storedChat.id);
      }
      _activeChatId = storedChat.id;

      // ID-BASED: Notify parent when a new chat is created
      if (isNewChat) {
        if (kDebugMode) {
          debugPrint('');
        }
        if (kDebugMode) {
          debugPrint(
            '┌─────────────────────────────────────────────────────────────',
          );
        }
        if (kDebugMode) {
          debugPrint('│ 🆕 [SEND-MOBILE] NEW CHAT CREATED!');
        }
        if (kDebugMode) {
          debugPrint('│ 🆕 [SEND-MOBILE] New chat ID: ${storedChat.id}');
        }
        if (kDebugMode) {
          debugPrint(
            '│ 🆕 [SEND-MOBILE] Calling widget.onChatIdChanged(${storedChat.id})',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '│ 🆕 [SEND-MOBILE] This should update ChatStorageService.selectedChatId',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '└─────────────────────────────────────────────────────────────',
          );
        }
        widget.onChatIdChanged(storedChat.id);

        // Auto-generate title for new chats (fire and forget)
        unawaited(
          TitleGenerationService.generateAndApplyTitle(
            storedChat.id,
            displayMessageText,
          ).catchError((error) {
            if (kDebugMode) {
              debugPrint('Title generation failed: $error');
            }
          }),
        );
      }
    }

    // Resolve system prompt with workspace context (if any)
    final resolvedSystemPrompt = await _resolveSystemPromptForSend();

    // Send with streaming handler using the CAPTURED chatId, not _activeChatId
    // This prevents race conditions where _activeChatId could be changed by callbacks
    if (kDebugMode) {
      debugPrint(
        '📤 [ChatDebug] Sending to streaming handler with chatId: $chatIdForThisMessage',
      );
    }
    if (kDebugMode) {
      debugPrint(
        '📤 [ChatDebug] Sending ${attachedFilesForApi.length} attached files to API',
      );
    }
    if (_selectedWorkspaceId != null) {
      if (kDebugMode) {
        debugPrint(
          '📁 [ChatDebug] Workspace context included: $_selectedWorkspaceId',
        );
      }
    }
    // Kept until the turn ends: a send that never reaches the server goes
    // into the outbox with exactly these values ([_onSendNotAccepted]).
    _sendsInFlight[chatIdForThisMessage] = OfflineSendPayload(
      chatId: chatIdForThisMessage,
      messageText: validationResult.aiPromptContent ?? displayMessageText,
      modelId: selectedModelId,
      providerSlug: selectedProviderSlug ?? '',
      systemPrompt: resolvedSystemPrompt,
      imagesJson: imageDataUrls != null && imageDataUrls.isNotEmpty
          ? jsonEncode(imageDataUrls)
          : null,
      attachmentsJson: documentsForQueue,
      attachedFilesJson: attachedFilesForQueue,
      maxTokens: validationResult.maxResponseTokens,
      reasoningEffort: clampedReasoningEffort(
        selectedModelId,
        selectedProviderSlug,
      ),
    );
    // The turn is under way: a voice task learns which row answers it.
    onVoiceTurnStarted?.call(chatIdForThisMessage, placeholderIndex);
    // NOTE: _isSendingMessage is cleared in _finalizeAiMessage() when streaming completes,
    // NOT here. This prevents race conditions where didUpdateWidget fires while streaming.
    await _streamingHandler.sendMessage(
      userInput: originalUserInput,
      attachedFiles: attachedFilesForApi,
      selectedModelId: selectedModelId,
      selectedProviderSlug: selectedProviderSlug,
      messages: _messages,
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
    for (final Map<String, String> message in _messages) {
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

  /// Resolve system prompt with workspace context (if any)
  Future<String?> _resolveSystemPromptForSend() async {
    // Always reload the system prompt from the database so that changes
    // made in SystemPromptPage take effect without restarting the app.
    String? basePrompt;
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
      // Fall back to cached value if reload fails (e.g. offline).
      basePrompt = _systemPrompt;
    }

    var resolvedPrompt = basePrompt;

    // If a workspace is active, prepend workspace context
    if (_selectedWorkspaceId != null && _workspacesEnabled) {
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

  void _updateCancelledMessage() {
    // Clear flags since stream was cancelled
    if (_isSendingMessage) {
      _isSendingMessage = false;
      if (kDebugMode) {
        debugPrint('🚫 [CancelledMessage] Cleared _isSendingMessage flag');
      }
    }
    // RELEASE GLOBAL LOCK when stream is cancelled
    if (ChatStorageService.isMessageOperationInProgress) {
      ChatStorageService.isMessageOperationInProgress = false;
      if (kDebugMode) {
        debugPrint(
          '🔓 [CancelledMessage] GLOBAL LOCK RELEASED (stream cancelled)',
        );
      }
    }

    if (mounted) {
      setState(() {
        if (_messages.isNotEmpty &&
            (_messages.last['sender'] == 'ai' ||
                _messages.last['sender'] == 'assistant')) {
          final lastMessage = Map<String, String>.from(_messages.last);
          final currentText = lastMessage['text'] ?? '';
          if (currentText.isEmpty || currentText == 'Thinking...') {
            lastMessage['text'] = '[Cancelled]';
          } else if (!currentText.contains('[Response cancelled]')) {
            // Idempotent, as on desktop: cancelling twice (or cancelling a
            // resend of an already-cancelled turn) used to stack the marker.
            lastMessage['text'] = '$currentText\n\n[Response cancelled]';
          }
          _messages[_messages.length - 1] = lastMessage;
        }
      });
      unawaited(persistChat());
    }
  }

  /// Cancel any ongoing operation (streaming or sending)
  Future<void> _cancelCurrentOperation() async {
    // An explicit stop does not send the queue on its own: the waiting
    // messages go back into the composer. Nothing typed is lost.
    _cancelPendingMessage();

    if (_isCurrentChatStreaming) {
      // Stream is active - cancel via handler
      await _streamingHandler.cancelStream(_activeChatId);
      _updateCancelledMessage();
    } else if (_isSendingMessage) {
      // Only sending flag is set (stream not yet started) - reset state
      _streamingHandler.resetState();
      _isSendingMessage = false;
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
    final String? chatId = _activeChatId;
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
    if (index < 0 || index >= _messages.length) return;
    if (_streamingHandler.isStreaming || _streamingHandler.isSending) {
      showSnackBar('Please wait');
      return;
    }
    final String? chatIdAtStart = _activeChatId;
    // An edit, resend or outbox send is not the fresh send whose payload
    // may still be recorded: it must never queue that one.
    if (chatIdAtStart != null) _sendsInFlight.remove(chatIdAtStart);

    setState(() {
      // Past the guard: the edit goes through. Voice keys first, they
      // compare against the old text.
      if (applyDictation) {
        DictationTracker.instance.applyToEdit(_messages[index], newText);
      }
      _messages[index]['text'] = newText;
      // Reflect the attachment set chosen during editing (the user may have
      // removed images) so the saved bubble and any future edit match it.
      if (attachedFilesOverride != null) {
        ChatUiHelpers.writeAttachmentsToMessage(
          _messages[index],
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

    // Before removing AI messages, collect:
    //   * artifact ids they created (legacy fallback for chats whose
    //     version snapshots pre-date message_id stamping),
    //   * message ids so we can roll back the artifact versions those
    //     messages produced. The rollback resets `artifacts.content` to
    //     the latest remaining snapshot, or deletes the artifact entirely
    //     if no prior snapshot exists.
    final artifactIdsToDelete = <String>{};
    final discardedMessageIds = <String>{};
    void collectArtifactsFrom(int start, int end) {
      for (int i = start; i < end && i < _messages.length; i++) {
        if (_messages[i]['sender'] != 'ai') continue;
        artifactIdsToDelete.addAll(
          ChatUiHelpers.extractArtifactIdsFromRawMessage(_messages[i]),
        );
        final mid = _messages[i]['messageId'];
        if (mid != null && mid.isNotEmpty) {
          discardedMessageIds.add(mid);
        }
      }
    }

    if (clearMessagesBelow && index + 1 < _messages.length) {
      collectArtifactsFrom(index + 1, _messages.length);
      setState(() {
        _messages.removeRange(index + 1, _messages.length);
      });
    } else if (removeFollowingAssistant &&
        index + 1 < _messages.length &&
        _messages[index + 1]['sender'] == 'ai') {
      collectArtifactsFrom(index + 1, index + 2);
      setState(() {
        _messages.removeAt(index + 1);
      });
    }

    final editedMessagesSnapshot = _messages
        .map(Map<String, String>.from)
        .toList(growable: false);

    // Roll back per-message version history first so prior snapshots
    // survive when an AI message only updated an existing artifact.
    if (discardedMessageIds.isNotEmpty) {
      await ArtifactStorageService.rollbackArtifactsForMessages(
        discardedMessageIds,
      );
    }

    if (artifactIdsToDelete.isNotEmpty) {
      // MUST await. deleteArtifactsByIds prunes the in-memory cache
      // only after the Supabase round-trip; firing it unawaited lets
      // the next loadArtifactsForChat return the ghost artifact which
      // ends up in the system prompt as a "still active" item. Idempotent
      // for ids the rollback above already deleted.
      await ArtifactStorageService.deleteArtifactsByIds(artifactIdsToDelete);
    }

    // Artifact rollback can outlive this State or a chat switch. Never append
    // the replacement assistant row to whichever conversation is visible now.
    if (!mounted || _activeChatId != chatIdAtStart) {
      if (chatIdAtStart != null) {
        await persistenceHandler.persistChat(
          messages: editedMessagesSnapshot,
          chatId: chatIdAtStart,
          waitForCompletion: true,
          isOffline: _isOffline,
          silent: true,
        );
      }
      return;
    }

    // Resend with new text
    final String originalUserInput = newText;
    late int placeholderIndex;

    // Always use the currently selected model and provider for resend
    // This allows users to switch models and resend with the new selection
    final String modelIdToUse = selectedModelId;
    final String? providerToUse = selectedProviderSlug;

    // Update the user message with the new model/provider
    _messages[index]['modelId'] = modelIdToUse;
    _messages[index]['provider'] = providerToUse ?? '';

    final List<AttachedFile> attachedFilesForResend =
        attachedFilesOverride ??
        ChatUiHelpers.reconstructAttachedFilesForResend(
          _messages[index],
          _uuid,
        );
    if (kDebugMode) {
      debugPrint(
        '[ResendDebug] Reconstructed ${attachedFilesForResend.length} attached files for resend',
      );
    }

    // Generate chat ID if needed BEFORE persisting
    _activeChatId ??= _uuid.v4();
    final String chatId = _activeChatId!;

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
      _messages.add({
        'sender': 'ai',
        'text': 'Thinking...',
        'reasoning': '',
        'modelId': modelIdToUse,
        'provider': providerToUse ?? '',
        'messageId': assistantMessageId,
        'startedAt': DateTime.now().toIso8601String(),
      });
      placeholderIndex = _messages.length - 1;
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
      messages: _messages,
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

  /// ask_user questions the reader skipped: the seat gives way to the
  /// composer, and the bubble's option chips stay as the way back.
  final Set<String> _skippedQuestionIds = <String>{};

  /// The open ask_user question of a plain chat: the last answer asked it,
  /// no turn runs, and the reader did not skip it. Agents threads bring
  /// their own card ([ChukChatUIMobile.composerSeat]).
  AgentsQuestionRequest? _openChatQuestion() {
    if (widget.messengerMode || _messages.isEmpty) return null;
    if (_isCurrentChatStreaming || _isSendingMessage) return null;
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: ChatQuestionSeat(
        request: request,
        onAnswer: (String text) {
          // The answer goes out as given; a draft in the composer stays.
          unawaited(_sendComposerOrVoice(voiceText: text));
        },
        onSkip: () =>
            setState(() => _skippedQuestionIds.add(request.questionId)),
      ),
    );
  }

  /// Returns a callback for the ask_user interactive buttons if [index] is
  /// the last AI message, is not streaming, and contains a completed
  /// ask_user tool call. Otherwise returns null.
  ValueChanged<String>? _askUserCallbackForMessage(
    int index,
    MessageRenderData data,
  ) {
    if (data.isUser ||
        data.isStreamingMessage ||
        _isCurrentChatStreaming ||
        _isSendingMessage) {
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
      sendMessage();
    };
  }

  /// Sends the message an OpenUI view composed (a button, a follow-up, a
  /// form submit) as a user message in this chat. It goes the way a voice
  /// task goes: no attachments, no reply quote, and the reader's draft
  /// stays in the composer. While an answer is still on the way, it waits.
  void _sendOpenUiMessage(String text) {
    if (text.trim().isEmpty) return;
    if (_isSendingMessage || _isCurrentChatStreaming) {
      showSnackBar(AppLocalizations.of(context)!.openUiPleaseWait);
      return;
    }
    unawaited(_sendComposerOrVoice(voiceText: text));
  }

  /// Returns a callback for the inline MCP Connect card if [index] is the last
  /// AI message, is idle, and contains a completed request_mcp_server call.
  /// Resumes the same conversation with a fresh send once the server is live.
  ValueChanged<String>? _connectMcpCallbackForMessage(
    int index,
    MessageRenderData data,
  ) {
    if (data.isUser ||
        data.isStreamingMessage ||
        _isCurrentChatStreaming ||
        _isSendingMessage) {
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
      sendMessage();
    };
  }

  late final Listenable _continueDockListenable = Listenable.merge(<Listenable>[
    composerController,
    _followUps.queue,
  ]);

  /// The composer's Continue row (turn_continuation.dart). It follows the
  /// draft and the queue, so typing hides it at once.
  Widget _buildContinueDock() {
    return ListenableBuilder(
      listenable: _continueDockListenable,
      builder: (BuildContext context, _) => ContinueDock(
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

  /// Continue an interrupted assistant message — appends new tokens onto the
  /// existing message instead of creating a fresh placeholder.
  ///
  /// Triggered by the "Continue generation" affordance the bubble renders on
  /// any AI message whose persisted status is [ChatMessageStatus.interrupted].
  Future<void> _continueGenerationAt(int aiIndex) async {
    if (_streamingHandler.isStreaming || _streamingHandler.isSending) {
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

    // Persist the active chat id even if widget.selectedChatId is null
    // during this async flow — same protection as resend.
    _activeChatId ??= _uuid.v4();
    final String chatId = _activeChatId!;
    final runtime = ChatRuntimeRegistry.instance.get(chatId);
    if (runtime.isSending.value || _streamingHandler.isChatStreaming(chatId)) {
      showSnackBar('Please wait');
      return;
    }
    runtime.isSending.value = true;
    ChatStorageService.activeMessageChatId = chatId;
    ChatStorageService.selectedChatId ??= chatId;
    // A continue is never queued; no older payload may be either.
    _sendsInFlight.remove(chatId);

    final continuationKey = ChatUiHelpers.stableUiKey(
      _messages[request.messageIndex],
      _uuid,
    );
    final originalStatus = _messages[request.messageIndex]['status'];
    var handedToStreamingHandler = false;
    setState(() {
      // Flip the status off immediately so the Continue button doesn't
      // double-trigger while the new stream is running.
      final m = Map<String, String>.from(_messages[request.messageIndex]);
      m.remove('status');
      _messages[request.messageIndex] = m;
    });

    try {
      final resolvedSystemPrompt = await _resolveSystemPromptForSend();
      if (!mounted ||
          _activeChatId != chatId ||
          _streamingHandler.isStreaming ||
          _streamingHandler.isSending ||
          request.messageIndex != _messages.length - 1 ||
          _messages[request.messageIndex]['sender'] != 'ai' ||
          ChatUiHelpers.stableUiKey(_messages[request.messageIndex], _uuid) !=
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
          _activeChatId == chatId &&
          request.messageIndex < _messages.length) {
        setState(() {
          final message = Map<String, String>.from(
            _messages[request.messageIndex],
          );
          if (originalStatus == null) {
            message.remove('status');
          } else {
            message['status'] = originalStatus;
          }
          _messages[request.messageIndex] = message;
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

  Future<void> _loadSystemPrompt() async {
    try {
      final systemPrompt =
          await UserPreferencesService.loadSystemPromptForMount(
            reuseCached: widget.messengerMode,
          );
      if (!mounted) return;
      setState(() {
        _systemPrompt = systemPrompt;
      });
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading system prompt: $e');
      }
    }
  }

  /// [commit] false: a checkpoint inside a running turn, saved on this
  /// device only. See [ChatPersistenceHandler.persistChat].
  @override
  Future<StoredChat?> persistChat({
    bool waitForCompletion = false,
    bool commit = true,
  }) async {
    return await persistenceHandler.persistChat(
      messages: _messages,
      chatId: _activeChatId,
      waitForCompletion: waitForCompletion,
      isOffline: _isOffline,
      commit: commit,
    );
  }

  /// A voice call from a chat with no id yet. The chat gets its id the way
  /// the first send gives it one: the selected chat (an Agents thread key)
  /// when there is one, else a fresh UUID. Nothing is stored here: the
  /// first message stores the chat, through the normal send path (storage
  /// keeps no chat without messages).
  Future<String?> _ensureChatIdForVoice() async {
    if (!mounted) return null;
    final String? current = _activeChatId ?? widget.selectedChatId;
    if (current != null && current.isNotEmpty) {
      if (_activeChatId != current) setState(() => _activeChatId = current);
      return current;
    }
    final String chatId = _uuid.v4();
    _voiceChatId = chatId;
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
    return chatId;
  }

  /// The call that [_ensureChatIdForVoice] made [chatId] for is over and
  /// the chat is still empty: give the id back, so no empty chat is left.
  /// Only that id, and only while no message stored it.
  Future<void> _discardVoiceChat(String chatId) async {
    if (chatId != _voiceChatId) return;
    _voiceChatId = null;
    // A stored chat always has messages: it stays.
    if (ChatStorageService.getChatById(chatId) != null) return;
    if (!mounted || _activeChatId != chatId || _messages.isNotEmpty) return;
    setState(() {
      _activeChatId = null;
    });
    widget.onChatIdChanged(null);
    MultiplexSession.closeForChat(chatId);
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
      // The next typed turn continues this ordinary conversation.
      _voiceChatId = null;
    }
    scrollChatToBottom(force: true);
    unawaited(persistChat());
  }

  /// The message list. Upstream: the plain [ListView]. Messenger mode: the
  /// bottom-anchored transcript ([ChatScrollMixin.buildAnchoredTranscript]),
  /// which opens a thread at its bottom without laying out the rows above.
  // ── unread pill (bead chuk_chat-f5wd) ──
  final GlobalKey _firstUnreadKey = GlobalKey(debugLabel: 'first unread row');

  /// The [ChukChatUIMobile.unreadSince] whose first new row was on screen.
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

  Widget _buildMessageList({
    required EdgeInsets padding,
    required double expandedInputWidth,
    required bool showHostTyping,
  }) {
    final int firstUnreadIndex = _firstUnreadIndex;
    _rowMemo.trimTo(_messages.length);
    // 1000 px built roughly two extra tall bubbles off each end of the
    // viewport, and the viewport resizes while the keyboard animates.
    const ScrollCacheExtent cacheExtent = ScrollCacheExtent.pixels(400.0);
    final Widget? footer = widget.transcriptFooter;
    final int footerIndex = _messages.length + (showHostTyping ? 1 : 0);
    final int itemCount = footerIndex + (footer != null ? 1 : 0);
    Widget rowBuilder(BuildContext _, int i) {
      if (footer != null && i == footerIndex) {
        return Padding(
          key: const ValueKey<String>('transcript-footer'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: footer,
        );
      }
      if (i == _messages.length) {
        final String? hostKey = _activeChatId ?? widget.selectedChatId;
        return Padding(
          key: const ValueKey<String>('host-run-typing'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            // Only the dots. A tap on them opens what the host's run is
            // doing, step by step, with its clock.
            child: hostKey != null && hostKey.isNotEmpty
                ? AgentsLiveStatusLine(sessionKey: hostKey)
                : const MessengerTypingIndicator(),
          ),
        );
      }
      // Everything the row below reads besides its own message map. Equal
      // inputs and an equal map hand back the row built last time, so a
      // rebuild of this screen does not rebuild every bubble on it
      // ([TranscriptRowMemo]).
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
      final bool rowNeedsStreamingFlag =
          isLast || (widget.messengerMode && raw['sender'] == 'user');
      final List<Object?> rowInputs = <Object?>[
        _activeChatId,
        isLast,
        i == 0 ? null : _messages[i - 1]['sender'],
        i + 1 < _messages.length ? _messages[i + 1]['sender'] : null,
        rowNeedsStreamingFlag ? _isCurrentChatStreaming : false,
        isLast ? _isSendingMessage : false,
        expandedInputWidth,
        isFlyInRow,
        widget.showToolCalls,
        widget.showReasoningTokens,
        widget.showModelInfo,
        widget.showTps,
        widget.messengerMode,
        messageActionsHandler.editingMessageIndex == i,
        rowTtsPhase,
        hasTopPin,
        _pinnedUiKey,
        i == firstUnreadIndex,
        // The ask_user chips of the last answer hide while a question
        // holds the composer's seat.
        isLast ? _openChatQuestion() != null : null,
        widget.messengerMode
            ? ChatReactionService.instance.peek(
                _messengerChatKey,
                _reactionKeyAt(i),
              )
            : null,
        widget.messengerMode ? _agentReactionAt(i) : null,
      ];
      final Widget? kept = _rowMemo.lookup(i, raw, rowInputs);
      if (kept != null) return kept;
      final data = _messageRenderCache.build(
        messages: _messages,
        index: i,
        isStreaming: _isCurrentChatStreaming,
      );
      final actions = withReadAloudAction(
        messageActionsHandler.buildActionsForMessage(
          index: i,
          messageText: data.displayText,
          isUser: data.isUser,
          isStreaming: data.isStreamingMessage,
          onEdit: editMessageAt,
          onResendMessage: resendMessageAt,
          onBranch: branchFromIndex,
          failed:
              isTurnError(_messages[i]) ||
              data.status == ChatMessageStatus.interrupted,
          agentsThread: ChatOrigin.isAgentsThread(_activeChatId),
        ),
        messageText: data.displayText,
        isUser: data.isUser,
        isStreaming: data.isStreamingMessage,
        activeText: TtsAudioService.activeText.value,
        phase: TtsAudioService.phase.value,
        onSpeak: _speakMessage,
      );
      final userActions = data.isUser
          ? messageActionsHandler.buildUserMessageActions(
              index: i,
              messageText: data.displayText,
              onEdit: editMessageAt,
              forkFromHere: agentsForkAction(
                context,
                _activeChatId,
                _messages[i],
              ),
            )
          : const <MessageBubbleAction>[];
      // The message the reader just sent carries
      // the pin key, so the scroll mixin can put
      // it at the top and hold it there while the
      // answer arrives underneath.
      final bool isPinned =
          hasTopPin &&
          _pinnedUiKey != null &&
          ChatUiHelpers.stableUiKey(_messages[i], _uuid) == _pinnedUiKey;
      final Widget item = ChatMessageListItem(
        key: isPinned ? pinnedTopKey : null,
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
        actions: actions,
        userMessageActions: userActions,
        onAskUserAnswer: _askUserCallbackForMessage(i, data),
        onConnectMcpServer: _connectMcpCallbackForMessage(i, data),
        onOpenUiMessage: _sendOpenUiMessage,
        onSwitchVariant: (variant) => switchVariantAt(i, variant),
        onContinueGeneration:
            !data.isUser &&
                i == _messages.length - 1 &&
                data.status == ChatMessageStatus.interrupted &&
                !_isCurrentChatStreaming &&
                !_isSendingMessage
            ? () => _continueGenerationAt(i)
            : null,
        messengerMode: widget.messengerMode,
        reaction: widget.messengerMode
            ? ChatReactionService.instance.peek(
                _messengerChatKey,
                _reactionKeyAt(i),
              )
            : null,
        onReaction: widget.messengerMode && !data.isStreamingMessage
            ? (emoji) => unawaited(
                _toggleReaction(
                  _reactionKeyAt(i),
                  emoji,
                  // An agent message: the reaction is feedback it reads on
                  // its next turn. The user's own message: only a badge.
                  feedbackText: data.isUser ? null : data.displayText,
                ),
              )
            : null,
        agentReaction: widget.messengerMode ? _agentReactionAt(i) : null,
        onReply: widget.messengerMode && data.displayText.trim().isNotEmpty
            ? () => _replyToMessage(i)
            : null,
        onEditRequested:
            widget.messengerMode && data.isUser && !_isCurrentChatStreaming
            ? () => editMessageAt(i)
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
      // The first row the reader has not seen carries the unread pill's key.
      final Widget row = i == firstUnreadIndex
          ? KeyedSubtree(key: _firstUnreadKey, child: measured)
          : measured;
      _rowMemo.store(i, raw, rowInputs, row);
      return row;
    }

    Widget itemBuilder(BuildContext context, int i) => rowBuilder(context, i);

    // The pin room comes and goes; the bottom of the thread does not.
    transcriptBottomInset = padding.bottom - pinnedExtraSpace;
    transcriptTopInset = padding.top;
    return buildAnchoredTranscript(
      split: resolveTranscriptSplit(),
      itemCount: itemCount,
      padding: padding,
      itemBuilder: itemBuilder,
      scrollCacheExtent: cacheExtent,
      addAutomaticKeepAlives: false,
      extentOf: _rowExtentOf,
    );
  }

  // --- BUILD METHOD ---

  @override
  Widget build(BuildContext context) {
    const bool isCompactModeForModelDropdown = true;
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
      isCompactModeForModelDropdown: isCompactModeForModelDropdown,
    );
  }

  Widget _buildChatContent({
    required BuildContext context,
    required double bottomPadding,
    required ThemeData theme,
    required Color iconFg,
    required double expandedInputWidth,
    required double effectiveHorizontalPadding,
    required bool isCompactModeForModelDropdown,
  }) {
    final bool hasAttachments = _fileHandler.hasAttachments;
    final bool hasMessages = _messages.isNotEmpty;
    // Messenger mode: the agent's run on the host outlives this screen's
    // own stream (a remount, a reconnect), so its typing bubble follows
    // [ChukChatUIMobile.hostRunActive] — unless the local stream already
    // shows the answer being written.
    final bool hasLocalTypingBubble =
        hasMessages &&
        _messages.last['sender'] != 'user' &&
        (_isCurrentChatStreaming || _isSendingMessage);
    final bool showHostTyping =
        widget.messengerMode && widget.hostRunActive && !hasLocalTypingBubble;
    // Fallback estimate, used only for the first frame before MeasureSize
    // reports the composer's real height. Kept close to the real value so
    // there's no visible jump when the measured height lands.
    final double composerEstimate =
        // 46 pill + 8 gap + ~10 disclaimer. Was 153 while the composer was the
        // tall boxed variant; leaving it there over-reserved the first frame.
        64.0 +
        (hasAttachments ? 80.0 : 0.0) +
        40.0 * _followUps.queue.length +
        bottomPadding;
    // Distance from the bottom edge to the top of the composer, plus a small
    // gap so the last message never sits flush against the input box. The
    // composer is offset `effectiveHorizontalPadding` from the bottom edge.
    // The measured height stops at the composer's own column: the SafeArea
    // that lifts it above the gesture bar sits outside MeasureSize, so its
    // inset has to be added here. Without it the last card of a message
    // ends up behind the input box.
    final double composerReservedSpace =
        effectiveHorizontalPadding +
        (composerHeight > 0
            ? composerHeight + bottomPadding
            : composerEstimate) +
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
                                    child: _buildMessageList(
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
                            // The alpha lives in the tint colour instead of
                            // an Opacity widget: Opacity pushes an offscreen
                            // save layer on every paint, and cacheWidth stops
                            // a 512 px asset being rescaled to 180 each time.
                            // On an empty chat this watermark is the only
                            // thing on screen while the keyboard animates.
                            child: RepaintBoundary(
                              child: Image.asset(
                                'web/icons/Icon-512.png',
                                width: 180,
                                height: 180,
                                cacheWidth: 360,
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.08,
                                ),
                              ),
                            ),
                          ),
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
                          onSeen: _onUnreadSeen,
                        ),
                      ),
                    ),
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
                      height:
                          effectiveHorizontalPadding +
                          (composerHeight > 0
                              ? composerHeight + bottomPadding
                              : composerEstimate) +
                          ComposerBottomBand.fadeHeight,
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
                      child: ValueListenableBuilder<bool>(
                        valueListenable: scrollToBottomVisible,
                        builder: (context, visible, _) => !visible
                            ? const SizedBox.shrink()
                            : Center(
                                child: Material(
                                  elevation: 4,
                                  shape: const CircleBorder(),
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () =>
                                        scrollChatToBottom(force: true),
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: AppIcon(
                                        Icons.keyboard_arrow_down,
                                        size: 24,
                                        color: theme.colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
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
                                    _buildQuestionSeat() ??
                                    _buildSearchBar(
                                      isCompactMode:
                                          isCompactModeForModelDropdown,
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
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        if (!widget.messengerMode &&
                                            _messages.isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: ChatStatsRow(
                                              chatId: _activeChatId,
                                              modelId: selectedModelId,
                                              providerSlug:
                                                  selectedProviderSlug,
                                            ),
                                          ),
                                        const SizedBox(height: 8),
                                        Text(
                                          AppLocalizations.of(footerCtx)!
                                              .aiDisclaimer,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: iconFg.withValues(
                                              alpha: 0.7,
                                            ),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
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

  /// The composer's mode control: Fast or Thinking.
  ///
  /// The model list is one level deeper, inside the mode sheet. A reader
  /// who has never heard of DeepSeek should not have to choose between
  /// twenty model names before they can ask a question — and the merged
  /// `[bulb | #model]` pill it replaces showed a bare `#` on a narrow
  /// screen, which told them nothing at all.
  Widget _buildModelControl({
    required bool isCompactMode,
    required Color iconFg,
  }) {
    // An Agents thread has no model picker: the agent's model is set in its
    // settings ("Model", AgentModelPage) and nowhere else.
    if (widget.messengerMode) return const SizedBox.shrink();
    // Rebuild when capability data hydrates: the reasoning levels below are
    // read synchronously, so a cold start would otherwise keep the graded
    // ladder for a binary/non-reasoning model until an unrelated rebuild.
    return ValueListenableBuilder<int>(
      valueListenable: ModelCapabilitiesService.revision,
      builder: (context, _, _) => KeyedSubtree(
        key: TourKeyRegistry.instance.anchorFor(TourSlots.modelDropdown),
        child: ChatModeSelector(
          mode: chatMode,
          showLabel: false,
          // The same height as the round buttons beside it in the composer
          // row; a pill that stands two pixels taller reads as a mistake.
          height: ComposerMetrics.targetSize,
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

  // NOTE: this is the pre-aef13a5 composer, restored deliberately.
  //
  // The 'one tall desktop-style box' redesign made the composer's height
  // content-driven, which put it back into the MeasureSize -> setState ->
  // full-screen rebuild loop on every keyboard frame (SafeArea sits inside
  // MeasureSize, so the keyboard's inset change re-measures it). That is why
  // it stopped rising instantly. It also deleted the AnimatedSize around the
  // left pill, which is the animation that felt broken afterwards.
  //
  // The merged model/reasoning pill (_buildModelControl) is kept — only the
  // layout is reverted.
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
  Widget _buildSearchBar({
    required bool isCompactMode,
    required ThemeData theme,
    required Color iconFg,
  }) {
    final Color bg = theme.scaffoldBackgroundColor;
    final Color accent = theme.colorScheme.primary;
    final bool hasAttachments = _fileHandler.hasAttachments;
    // The Agents thread never turns send into a red stop: working is said by
    // the typing line in the thread, and a send while it works is queued.
    // That is the original app's composer.
    final bool showStopAction =
        !widget.messengerMode && (_isCurrentChatStreaming || _isSendingMessage);
    final bool hasTypedText = composerController.text.trim().isNotEmpty;
    final bool isRecording = _audioHandler.isMicActive;

    final Color borderColor = isRecording
        ? Colors.red.withValues(alpha: 0.4)
        : iconFg.withValues(alpha: 0.25);

    return Container(
      decoration: BoxDecoration(
        color: bg.withValues(alpha: 0.98),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: borderColor, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      // Send / stop / voice is pinned to the top right of the box, over the
      // text, at the desktop composer's size: the two composers draw the
      // same target in the same place (chat_ui_desktop.dart _buildSearchBar).
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Everything above the action row keeps clear of the pinned
              // target, as on the desktop.
              Padding(
                padding: const EdgeInsets.only(
                  right: _kComposerSendWidth + _kComposerSendGap,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: _kComposerSendHeight,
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
                        _buildComposerNotice(
                          theme: theme,
                          icon: Icons.edit,
                          label: 'Editing message',
                          actionLabel: 'Cancel',
                          onAction: cancelEditMessage,
                        ),
                      // Messenger mode: the message the next send quotes, on the same
                      // one-line notice as an edit or a queued message.
                      if (widget.messengerMode)
                        if (_replyDrafts[_messengerChatKey] case final reply?)
                          _buildComposerNotice(
                            theme: theme,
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
                      ComposerTriggerMenu(controller: _trigger),
                      // "Continue generating" after a transient failure.
                      _buildContinueDock(),
                      // The queue dock: messages sent while the reply runs.
                      QueueDock(
                        queue: _followUps.queue,
                        onEdit: (String id, String text) =>
                            setState(() => _followUps.edit(id, text)),
                        onRemove: (String id) =>
                            setState(() => _followUps.remove(id)),
                        onSteerNow: _followUps.steerAvailable
                            ? (String id) =>
                                  setState(() => _followUps.steerNow(id))
                            : null,
                      ),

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
                        accentColor: Colors.red,
                        timeColor: theme.colorScheme.onSurface.withValues(
                          alpha: 0.7,
                        ),
                        child: buildKeyboardListener(
                          focusNode: _rawKeyboardListenerFocusNode,
                          controller: composerController,
                          onSend: () {
                            // A hardware Enter picks from the open menu.
                            if (_trigger.isOpen &&
                                _trigger.visible.isNotEmpty) {
                              _trigger.pick(
                                _trigger.visible[_trigger.highlight],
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
                                  scrollController: _composerScrollController,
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
                  _buildModelControl(
                    isCompactMode: isCompactMode,
                    iconFg: iconFg,
                  ),
                  if (_workspacesEnabled && _selectedWorkspaceId != null) ...[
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
                      onTap: _handleMicTap,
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
                      onTap: _handleMicTap,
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
          Positioned(
            top: 0,
            right: 0,
            child: ComposerSendButton(
              controller: composerController,
              hasOtherContent: hasAttachments || isRecording,
              loading: _audioHandler.isTranscribingAudio,
              stopping: ComposerSendButton.stopsWhile(
                busy: showStopAction,
                micActive: isRecording,
              ),
              onStop: _cancelCurrentOperation,
              onSend: isRecording ? _handleAudioSend : sendOrSubmitEdit,
              // No call while a message is edited: the field is the edit.
              onVoice: messageActionsHandler.isEditing
                  ? null
                  : composerVoiceAction(
                      context,
                      _voice,
                      agentName: widget.messengerMode
                          ? widget.agentsTitle
                          : null,
                    ),
              // The desktop composer's numbers, one for one.
              width: _kComposerSendWidth,
              height: _kComposerSendHeight,
              radius: 20,
              sendIcon: Icons.arrow_upward_rounded,
              iconSize: 26,
              stopIconSize: 22,
              sendIconScaleY: 0.95,
              spinnerSize: 20,
              spinnerStroke: 2.5,
              semanticsId: 'send_button',
            ),
          ),
        ],
      ),
    );
  }

  /// A one-line notice inside the composer: editing, or a queued message.
  Widget _buildComposerNotice({
    required ThemeData theme,
    required IconData icon,
    required String label,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    final Color color = theme.colorScheme.primary.withValues(alpha: 0.75);

    return Padding(
      padding: const EdgeInsets.only(bottom: 4, right: 6),
      child: Row(
        children: [
          AppIcon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onAction,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                actionLabel,
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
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
