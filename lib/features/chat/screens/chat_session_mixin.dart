import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_composer.dart';
import 'package:chuk_chat/features/chat/composer/chip_text_controller.dart';
import 'package:chuk_chat/features/chat/composer/composer_caret_follower.dart';
import 'package:chuk_chat/features/chat/composer/composer_send_button.dart';
import 'package:chuk_chat/features/chat/composer/composer_trigger.dart';
import 'package:chuk_chat/features/chat/composer/follow_up_queue.dart';
import 'package:chuk_chat/features/chat/composer/queue_dock.dart';
import 'package:chuk_chat/features/chat/controllers/chat_persistence_handler.dart';
import 'package:chuk_chat/features/chat/controllers/chat_selection_loader.dart';
import 'package:chuk_chat/features/chat/controllers/message_actions_handler.dart';
import 'package:chuk_chat/features/chat/offline/chat_outbox_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/voice/chat_voice_binding.dart';
import 'package:chuk_chat/features/chat/voice/chat_voice_call_button.dart';
import 'package:chuk_chat/features/chat/voice/voice_turn_queue.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart';
import 'package:chuk_chat/features/settings/services/workspaces_setting.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/voice/services/tts_audio_service.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_dock.dart';

/// Connections owned by one mounted chat pane. The platform supplies focus,
/// attachment handling and the actual send path.
mixin ChatSessionMixin<T extends ChatScreen> on ChatOutboxMixin<T> {
  @override
  final List<Map<String, String>> messages = [];
  @override
  String? activeChatId;

  @override
  final ChipTextEditingController composerController =
      ChipTextEditingController();
  late final composerTrigger = ComposerTriggerController(
    text: composerController,
    source: buildTriggerSource,
  );
  final composerScrollController = ScrollController();
  late final ComposerCaretFollower _caretFollower;
  @override
  late final MessageActionsHandler messageActionsHandler;
  @override
  late final ChatPersistenceHandler persistenceHandler;
  @override
  Function(String?) get onChatIdChanged => widget.onChatIdChanged;
  @override
  List<AttachedFile> get composerAttachedFiles => fileHandler.attachedFiles;
  @override
  void deleteComposerAttachment(String fileId) =>
      fileHandler.removeFile(fileId);

  // Removing a restored attachment during an edit must leave the original
  // intact in storage in case that edit is cancelled.
  @override
  final Set<String> restoredAttachmentIds = <String>{};

  final chatLoader = ChatSelectionLoader();
  ChatVoiceBinding? voiceBinding;
  VoiceCallDockPresence? voiceDock;
  bool get loadingAgentThread => false;
  void takeSharedAttachments(String? shareChat) {}

  @override
  bool get skipRepeatedModelSave => widget.isAgentsChat;

  @override
  void initState() {
    super.initState();
    WorkspacesSetting.instance.addListener(_refresh);
    unawaited(ComposerBusySetting.load());
    if (!widget.isAgentsChat) ToolCallHandler.warmUp();
    messageActionsHandler = MessageActionsHandler()
      ..onShowSnackBar = showSnackBar;
    persistenceHandler = ChatPersistenceHandler()
      ..onShowSnackBar = showSnackBar
      ..onChatIdAssigned = onPersistedId;
  }

  /// Called after platform-specific focus and attachment setup.
  void bindChatSession(VoiceTurnSend send) {
    scrollController.addListener(onScrollChanged);
    _caretFollower = ComposerCaretFollower(
      controller: composerController,
      focusNode: composerFocusNode,
      scrollController: composerScrollController,
    );
    TtsAudioService.activeText.addListener(onSpeechPlaybackChanged);
    TtsAudioService.phase.addListener(onSpeechPlaybackChanged);
    if (voiceCallUiEnabled) {
      voiceBinding = ChatVoiceBinding(
        currentChatId: () => activeChatId,
        isAgentsScreen: widget.isAgentsChat,
        agentName: () => widget.isAgentsChat ? widget.agentsTitle : null,
        messages: () => messages,
        onVoiceCallRow: upsertVoiceCallRow,
        systemPrompt: commonResolveSystemPrompt,
        isBusy: () => composerBusy,
        send: send,
        onRecordsChanged: _refresh,
        ensureChatId: _ensureChatIdForVoice,
        discardChat: _discardVoiceChat,
      );
      voiceDock = VoiceCallDockPresence(
        chatId: () => activeChatId,
        onChanged: _refresh,
      );
    }
    if (widget.isAgentsChat) {
      AgentsThreadComposer.attach(_agentsThreadSend);
      AgentsThreadComposer.prefillChanges.addListener(takeAgentsPrefill);
      WidgetsBinding.instance.addPostFrameCallback((_) => takeAgentsPrefill());
    }
  }

  // A stale parent rebuild may briefly select null while the active
  // conversation is already populated. Never save a chat during a switch:
  // its list may already contain the incoming conversation.
  bool shouldSwitchChat({bool loading = false}) {
    final current = activeChatId;
    if (!loading && widget.selectedChatId == current) return false;
    if (widget.selectedChatId == null &&
        current != null &&
        messages.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            activeChatId == current &&
            widget.selectedChatId == null) {
          widget.onChatIdChanged(current);
        }
      });
      return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A card at the end of the thread (a skill proposal, a takeover, an
    // answered question) comes into view for a reader at the end. Forced, it
    // pulled a reader who had scrolled up to read down to the bottom.
    if (widget.transcriptFooter != null && oldWidget.transcriptFooter == null) {
      scrollChatToBottom();
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void listenForModelSelection() => ModelSelectionDropdown
      .selectedModelListenable
      .addListener(_onModelSelected);

  void _onModelSelected() {
    final id = ModelSelectionDropdown.selectedModelNotifier.value;
    if (id != selectedModelId) setState(() => selectedModelId = id);
    unawaited(refreshSelectedModelName(id));
    unawaited(loadProviderSlugForModel(id));
  }

  bool _agentsThreadSend(String chatId, String text) {
    if (!mounted || composerBusy || loadingAgentThread) return false;
    if ((activeChatId ?? widget.selectedChatId) != chatId) return false;
    unawaited(commonSendVoiceOrSynthetic(text));
    return true;
  }

  /// AGENTS: the prefill parked for the thread on screen goes into the
  /// composer, unsent, with the caret at its end ([AgentsThreadComposer]).
  void takeAgentsPrefill() {
    if (!mounted) return;
    // The chat the shell asked for first: the active one can still be the
    // thread being left while the switch loads.
    final String? text =
        AgentsThreadComposer.takePrefill(widget.selectedChatId) ??
        AgentsThreadComposer.takePrefill(activeChatId);
    if (text == null) return;
    takeSharedAttachments(widget.selectedChatId ?? activeChatId);
    // Empty: only the focus (Home's "Ask" pill); the draft stays.
    if (text.isNotEmpty) {
      composerController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    composerFocusNode.requestFocus();
  }

  /// Desktop also notifies the shell on the first save. On the phone the
  /// send operation does that after persistence completes.
  void onPersistedId(String chatId) => adoptChatId(chatId);

  void adoptChatId(String chatId, {bool notifyParent = true}) {
    if (!mounted || activeChatId == chatId) return;
    setState(() => activeChatId = chatId);
    if (notifyParent) widget.onChatIdChanged(chatId);
    openChatSession(chatId);
  }

  void openChatSession(String chatId) {
    unawaited(
      MultiplexSession.openForChat(chatId).catchError((Object error) {
        if (kDebugMode) {
          debugPrint('Chat session open failed: ${error.runtimeType}');
        }
      }),
    );
  }

  /// A voice call from a chat with no id yet. The chat gets its id the way
  /// the first send gives it one: the selected chat (an Agents thread key)
  /// when there is one, else a fresh UUID. Nothing is stored here: the
  /// first message stores the chat, through the normal send path (storage
  /// keeps no chat without messages).
  Future<String?> _ensureChatIdForVoice() async {
    if (!mounted) return null;
    final String? current = activeChatId ?? widget.selectedChatId;
    if (current != null && current.isNotEmpty) {
      if (activeChatId != current) setState(() => activeChatId = current);
      return current;
    }
    final String chatId = const Uuid().v4();
    voiceChatId = chatId;
    adoptChatId(chatId);
    return chatId;
  }

  /// The call that [_ensureChatIdForVoice] made [chatId] for is over and
  /// the chat is still empty: give the id back, so no empty chat is left.
  /// Only that id, and only while no message stored it.
  Future<void> _discardVoiceChat(String chatId) async {
    if (chatId != voiceChatId) return;
    voiceChatId = null;
    // A stored chat always has messages: it stays.
    if (ChatStorageService.getChatById(chatId) != null) return;
    if (!mounted || activeChatId != chatId || messages.isNotEmpty) return;
    setState(() {
      activeChatId = null;
    });
    widget.onChatIdChanged(null);
    MultiplexSession.closeForChat(chatId);
  }

  /// Keep an old chat's snapshot local while its turn runs. The completion
  /// will commit the final reply. Never resurrect a just-deleted chat or
  /// notify the shell of an ID change after leaving it.
  void savePreviousChat(
    String? chatId,
    List<Map<String, String>>? rows, {
    required bool turnRunning,
    bool offline = false,
  }) {
    if (chatId == null ||
        rows == null ||
        ChatStorageState.wasRecentlyDeleted(chatId)) {
      return;
    }
    unawaited(
      persistenceHandler
          .persistChat(
            messages: rows,
            chatId: chatId,
            silent: true,
            isOffline: offline,
            commit: !turnRunning,
          )
          .catchError((Object error) {
            if (kDebugMode) {
              debugPrint('Previous chat save failed: ${error.runtimeType}');
            }
            return null;
          }),
    );
  }

  Widget buildQueueDock({double trailingInset = 0}) => QueueDock(
    queue: followUps.queue,
    trailingInset: trailingInset,
    onEdit: (id, text) => setState(() => followUps.edit(id, text)),
    onRemove: (id) => setState(() => followUps.remove(id)),
    onSteerNow: followUps.steerAvailable
        ? (id) => setState(() => followUps.steerNow(id))
        : null,
  );

  /// The composer's voice action: null while a message is edited or when
  /// the chat cannot call.
  VoidCallback? get composerVoice => messageActionsHandler.isEditing
      ? null
      : composerVoiceAction(
          context,
          voiceBinding,
          agentName: widget.isAgentsChat ? widget.agentsTitle : null,
        );

  /// The right inset the composer keeps free for [buildSendButton]'s
  /// targets: wider while the voice target stands beside stop (CHAT-335).
  /// Pass the same [busy] as to [buildSendButton].
  double sendTargetInset({required bool busy}) =>
      ComposerSendButton.chatInsetFor(
        stopping: ComposerSendButton.stopsWhile(
          busy: busy,
          micActive: audioHandler.isMicActive,
        ),
        loading: audioHandler.isTranscribingAudio,
        voiceAvailable: composerVoice != null,
      );

  Widget buildSendButton({
    required bool hasAttachments,
    required bool busy,
    required VoidCallback onStop,
    required String semanticsId,
    String? sendTooltip,
  }) => Positioned(
    top: 0,
    right: 0,
    child: ComposerSendButton.chat(
      controller: composerController,
      hasAttachments: hasAttachments,
      recording: audioHandler.isMicActive,
      loading: audioHandler.isTranscribingAudio,
      busy: busy,
      onStop: onStop,
      sendRecording: handleAudioSend,
      sendText: sendOrSubmitEdit,
      // While a reply streams this also draws the voice target beside stop.
      // Starting the call there does not stop the reply: the call is a pill
      // over the chat, and its spoken tasks queue behind the running turn
      // (ChatVoiceBinding, VoiceTurnQueue.isBusy).
      onVoice: composerVoice,
      semanticsId: semanticsId,
      sendTooltip: sendTooltip,
    ),
  );

  @override
  void dispose() {
    chatLoader.cancel();
    WorkspacesSetting.instance.removeListener(_refresh);
    AgentsThreadComposer.detach(_agentsThreadSend);
    AgentsThreadComposer.prefillChanges.removeListener(takeAgentsPrefill);
    composerTrigger.dispose();
    fileHandler.dispose();
    if (activeChatId case final chatId?) MultiplexSession.closeForChat(chatId);
    scrollController.removeListener(onScrollChanged);
    TtsAudioService.activeText.removeListener(onSpeechPlaybackChanged);
    TtsAudioService.phase.removeListener(onSpeechPlaybackChanged);
    if (draftsOn) unawaited(draftAutosave.flush());
    draftAutosave.dispose();
    _caretFollower.dispose();
    composerController.dispose();
    scrollController.dispose();
    composerScrollController.dispose();
    composerFocusNode.dispose();
    persistenceHandler.dispose();
    ModelSelectionDropdown.selectedModelListenable.removeListener(
      _onModelSelected,
    );
    voiceBinding?.dispose();
    voiceDock?.dispose();
    super.dispose();
  }
}
