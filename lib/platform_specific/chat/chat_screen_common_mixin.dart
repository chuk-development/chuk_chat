// lib/platform_specific/chat/chat_screen_common_mixin.dart
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/models/chat_model.dart';
import 'package:chuk_chat/models/workspace_model.dart';
import 'package:chuk_chat/platform_specific/chat/chat_model_selection_mixin.dart';
import 'package:chuk_chat/platform_specific/chat/chat_scroll_mixin.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_helpers.dart';
import 'package:chuk_chat/platform_specific/chat/manual_compaction.dart';
import 'package:chuk_chat/platform_specific/chat/turn_continuation.dart';
import 'package:chuk_chat/platform_specific/chat/voice/chat_voice_binding.dart'
    show voiceTurnMessageId;
import 'package:chuk_chat/services/agents/agents_thread_modes.dart'
    show AgentsQuestionRequest;
import 'package:chuk_chat/services/chat_compaction.dart';
import 'package:chuk_chat/services/chat_mode_service.dart';
import 'package:chuk_chat/services/composer/follow_up_queue.dart';
import 'package:chuk_chat/services/mcp/mcp_availability.dart';
import 'package:chuk_chat/services/model_capabilities_service.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';
import 'package:chuk_chat/services/tour_key_registry.dart';
import 'package:chuk_chat/services/tts_audio_service.dart';
import 'package:chuk_chat/voice/voice_call_models.dart';
import 'package:chuk_chat/voice/voice_transcript_migration.dart';
import 'package:chuk_chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/widgets/composer/chat_question_seat.dart';
import 'package:chuk_chat/widgets/composer/continue_dock.dart';

/// Shared behavior and reusable composer/turn builders for both
/// `ChukChatUIDesktop` and `ChukChatUIMobile`.
///
/// Desktop and mobile differ only in layout chrome and platform-specific
/// input handling; interactive turn callbacks, model/mode selector wiring,
/// continue dock, question seat, TTS playback, voice history migration, and
/// manual compaction live here once.
mixin ChatScreenCommonMixin<T extends StatefulWidget>
    on State<T>, ChatScrollMixin<T>, ChatModelSelectionMixin<T> {
  // ── Host state contract ───────────────────────────────────────────────

  String? get commonActiveChatId;
  List<Map<String, String>> get commonMessages;
  TextEditingController get commonComposerController;
  FollowUpQueue get commonFollowUpQueue;
  List<AttachedFile> get commonAttachedFiles;
  bool get commonIsStreaming;
  bool get commonIsSending;
  bool get commonComposerBusy;
  bool get commonIsAgentsMode;
  Set<String> get commonSkippedQuestionIds;

  // Host actions
  void showSnackBar(String message);
  Future<void> commonPersistChat();
  Future<String?> commonResolveSystemPrompt();
  Workspace? commonResolveWorkspace(String chatId);
  bool get commonToolCallingEnabled;
  bool get commonToolDiscoveryMode;
  bool get commonIncludeRecentImages;
  bool get commonIncludeAllImages;
  bool get commonIncludeReasoning;
  bool get commonIncludeToolResults;
  void commonStoreCompaction(String chatId, CompactionOutcome outcome);
  AgentsQuestionRequest? commonOpenChatQuestion();
  void commonSendPlainText();
  Future<void> commonSendVoiceOrSynthetic(String text);
  Future<void> commonContinueGenerationAt(int aiIndex);
  void commonOnQuestionSkipped();
  void commonClearVoiceChatLink(String chatId);

  // ── Shared listenables ────────────────────────────────────────────────

  late final Listenable _sharedContinueDockListenable = Listenable.merge(
    <Listenable>[commonComposerController, commonFollowUpQueue],
  );

  // ── Shared UI builders ────────────────────────────────────────────────

  /// Shared mode/model selector pill used by both desktop and mobile composers.
  Widget buildSharedModelControl({
    required double height,
    bool showLabel = true,
    bool menuAbove = false,
  }) {
    if (commonIsAgentsMode) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: ModelCapabilitiesService.revision,
      builder: (context, _, _) => KeyedSubtree(
        key: TourKeyRegistry.instance.anchorFor(TourSlots.modelDropdown),
        child: ChatModeSelector(
          mode: chatMode,
          showLabel: showLabel,
          height: height,
          menuAbove: menuAbove,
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
          messages: commonMessages,
          busy: commonComposerBusy,
          hasDraft: commonComposerController.text.trim().isNotEmpty,
          hasAttachments: commonAttachedFiles.isNotEmpty,
          hasQueued: commonFollowUpQueue.items.isNotEmpty,
          agentsThread: ChatOrigin.isAgentsThread(commonActiveChatId),
        ),
        onContinue: () => commonContinueGenerationAt(commonMessages.length - 1),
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
    if (index != commonMessages.length - 1) return null;
    if (!ChatUiHelpers.hasCompletedTool(data, 'ask_user')) return null;
    if (commonOpenChatQuestion() != null) return null;

    return (String answer) {
      commonComposerController.text = answer;
      commonSendPlainText();
    };
  }

  void sendOpenUiMessage(String text) {
    if (text.trim().isEmpty) return;
    if (commonComposerBusy) {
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
    if (index != commonMessages.length - 1) return null;
    if (!ChatUiHelpers.hasCompletedTool(data, 'request_mcp_server')) {
      return null;
    }

    return (String id) {
      final name = catalogueEntryById(id)?.name ?? 'the';
      commonComposerController.text =
          'Connected the $name server — its tools are now available. '
          'Continue with what I asked.';
      commonSendPlainText();
    };
  }

  // ── TTS & voice history ───────────────────────────────────────────────

  void onSpeechPlaybackChanged() {
    if (mounted) setState(() {});
  }

  Future<void> speakMessage(String text) async {
    try {
      await TtsAudioService.speak(text);
    } on Object catch (error) {
      if (mounted) showSnackBar(error.toString());
    }
  }

  void migrateLegacyVoiceHistory(String chatId) {
    unawaited(
      Future<void>(() async {
        if (!mounted || commonActiveChatId != chatId) return;
        final migrated = await VoiceTranscriptMigration.shared.migrate(chatId);
        if (!mounted || commonActiveChatId != chatId || migrated == null) {
          return;
        }
        setState(() {
          final ids = {for (final row in commonMessages) row['messageId']};
          for (final message in migrated.messages) {
            final id = message.messageId;
            if (id == null || !id.startsWith('voice:') || !ids.add(id)) {
              continue;
            }
            commonMessages.add(ChatUiHelpers.messageToRawMap(message));
          }
        });
      }),
    );
  }

  void appendVoiceTurns(List<VoiceTurn> turns) {
    final String? chatId = commonActiveChatId;
    if (!mounted || turns.isEmpty || chatId == null) return;
    setState(() {
      for (final VoiceTurn turn in turns) {
        final String id = voiceTurnMessageId(turn);
        final int existing = commonMessages.indexWhere(
          (row) => row['messageId'] == id,
        );
        final row = <String, String>{
          'sender': turn.isUser ? 'user' : 'ai',
          'text': turn.text,
          'voicePlayback': ?turn.playbackMetadata,
          'messageId': id,
          'sentAt': turn.at.toUtc().toIso8601String(),
        };
        if (existing < 0) {
          commonMessages.add(row);
        } else {
          commonMessages[existing] = {...commonMessages[existing], ...row};
        }
      }
    });
    commonClearVoiceChatLink(chatId);
    scrollChatToBottom(force: true);
    unawaited(commonPersistChat());
  }

  // ── Manual compaction ─────────────────────────────────────────────────

  Future<void> compactChatNow() async {
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final String? chatId = commonActiveChatId;
    if (chatId == null || commonMessages.isEmpty) return;
    if (commonIsSending || commonIsStreaming) {
      showSnackBar(l.composerCompactBusy);
      return;
    }
    showSnackBar(l.composerCompactRunning);
    final String? provider = await ensureProviderSlugForCurrentModel();
    final String? systemPrompt = await commonResolveSystemPrompt();
    if (!mounted || commonActiveChatId != chatId) return;
    final Workspace? workspace = commonResolveWorkspace(chatId);
    final CompactionOutcome outcome = await runManualCompaction(
      ManualCompactionRequest(
        messages: commonMessages,
        chatId: chatId,
        modelId: selectedModelId,
        providerSlug: provider ?? 'openai',
        baseSystemPrompt: systemPrompt,
        workspace: workspace,
        toolCallingEnabled: commonToolCallingEnabled,
        discoveryMode: commonToolDiscoveryMode,
        skipIdentity: workspace != null && !workspace.memoryEnabled,
        includeRecentImages: commonIncludeRecentImages,
        includeAllImages: commonIncludeAllImages,
        includeReasoning: commonIncludeReasoning,
        includeToolResults: commonIncludeToolResults,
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
