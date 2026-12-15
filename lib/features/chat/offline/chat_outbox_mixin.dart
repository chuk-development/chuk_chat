import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/chat/screens/chat_screen.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/platform_specific/chat/chat_screen_common_mixin.dart';
import 'package:chuk_chat/platform_specific/chat/chat_ui_helpers.dart';
import 'package:chuk_chat/platform_specific/chat/offline_send_bridge.dart';
import 'package:chuk_chat/services/chat_storage_service.dart';
import 'package:chuk_chat/services/composer/composer_follow_ups.dart';
import 'package:chuk_chat/services/composer/composer_recall.dart';
import 'package:chuk_chat/services/composer/follow_up_queue.dart';
import 'package:chuk_chat/services/network_status_service.dart';
import 'package:chuk_chat/services/offline_retry_manager.dart';
import 'package:chuk_chat/services/offline_send_coordinator.dart';
import 'package:chuk_chat/services/storage/chat_origin.dart';

/// Owns the outbox subscriptions and the follow-up queue for one chat screen.
mixin ChatOutboxMixin<T extends ChatScreen> on ChatScreenCommonMixin<T> {
  late final ComposerFollowUps followUps = ComposerFollowUps(
    chatId: () => activeChatId,
  );

  @override
  FollowUpQueue get commonFollowUpQueue => followUps.queue;

  late final StreamSubscription<OfflineRetryEvent> _outboxSub;
  late final StreamSubscription<ComposerRecallEvent> _recallSub;

  @override
  void initState() {
    super.initState();
    _outboxSub = OfflineSendBridge.listen(outboxReloadFromStorage);
    _recallSub = ComposerRecall.events.listen(_onComposerRecall);
  }

  @override
  void dispose() {
    _outboxSub.cancel();
    _recallSub.cancel();
    followUps.dispose();
    super.dispose();
  }

  bool get saveQueuedVoiceOffline => false;
  bool get deferFollowUp => composerBusy;
  int _drainRetries = 0;

  @override
  Future<void> queueOrSteerComposer({required bool alternate}) async {
    final String text = composerController.text.trim();
    if (text.isEmpty) return;
    // CHAT-80: an Agents thread has no queue. The message goes out now and
    // is answered next to the running work.
    if (sendsNextToWork) return sendMessage();
    setState(() => followUps.enqueue(text, alternate: alternate));
    composerController.clear();
  }

  /// CHAT-80: whether a send now goes out next to the running work instead
  /// of into the queue. Only an Agents thread; a plain chat keeps its queue.
  bool get sendsNextToWork =>
      widget.isAgentsChat && ChatOrigin.isAgentsThread(activeChatId);

  /// A recording that could not be transcribed now: a voice bubble that
  /// waits, and a voice row in the outbox (docs/OFFLINE_SEND.md).
  @override
  Future<void> queueVoiceRecording(String path, int? durationMs) async {
    final bool isNewChat = activeChatId == null;
    final String chatId = activeChatId ??= const Uuid().v4();
    final String modelId = selectedModelId;
    final String provider = selectedProviderSlug ?? '';
    // The chat as it is now: the awaits below may see a chat switch.
    final List<Map<String, String>> before = messages
        .map(Map<String, String>.from)
        .toList();
    final bool autoSend = widget.autoSendVoiceTranscription;
    final String effort = clampedReasoningEffort(modelId, provider);
    final String? systemPrompt = await commonResolveSystemPrompt();
    String queueId;
    try {
      queueId = await OfflineSendCoordinator.enqueueVoice(
        OfflineSendPayload(
          chatId: chatId,
          messageText: '',
          modelId: modelId,
          providerSlug: provider,
          systemPrompt: systemPrompt,
          reasoningEffort: effort,
          voicePath: path,
          voiceDurationMs: durationMs,
          autoSend: autoSend,
        ),
        kick: NetworkStatusService.isOnline,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Voice] enqueue failed: ${e.runtimeType}');
      }
      if (mounted && activeChatId == chatId) {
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
          activeChatId: activeChatId,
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
          isOffline: saveQueuedVoiceOffline,
          silent: true,
        ),
      );
      return;
    }
    setState(() => messages.add(bubble));
    unawaited(
      persistenceHandler.persistChat(
        messages: messages,
        chatId: chatId,
        isOffline: saveQueuedVoiceOffline,
      ),
    );
    if (isNewChat) widget.onChatIdChanged(chatId);
    scrollChatToBottom(force: true);
  }

  /// A failed message of the chat on screen came back for editing: its
  /// text goes after the draft in the composer.
  void _onComposerRecall(ComposerRecallEvent event) {
    if (!mounted || event.chatId != activeChatId) return;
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
  Future<void> outboxReloadFromStorage(String chatId) async {
    if (chatId != activeChatId) return;
    if (commonIsSending || commonIsStreaming) return;
    final chat = await ChatStorageService.loadFullChat(chatId);
    if (!mounted || chat == null || !chat.isFullyLoaded) return;
    if (chatId != activeChatId || commonIsSending || commonIsStreaming) {
      return;
    }
    setState(() {
      messages
        ..clear()
        ..addAll(chat.messages.map(ChatUiHelpers.messageToRawMap));
      messageRenderCache.clear();
      rowMemo.clear();
    });
  }

  /// Restores parked follow-ups of the chat just opened and sends them.
  Future<void> restoreParkedFollowUps(String chatId) async {
    final bool restored = await followUps.restoreParked(chatId);
    if (!restored || !mounted) return;
    setState(() {});
    if (!commonIsSending && !commonIsStreaming) {
      drainPendingMessage();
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
  void drainPendingMessage([String? turnChatId, bool retry = false]) {
    if (!mounted) return;
    final String? chatId = retry ? turnChatId : activeChatId;
    if (activeChatId != chatId) return;
    if (!retry) followUps.onTurnEnded();
    if (!followUps.hasQueued) return;
    if (deferFollowUp) {
      // The send of the turn is still closing; try again shortly.
      if (_drainRetries++ < 20) {
        Future<void>.delayed(
          const Duration(milliseconds: 250),
          () => drainPendingMessage(chatId, true),
        );
      }
      return;
    }
    _drainRetries = 0;
    final QueuedFollowUp? next = followUps.takeNext();
    if (next == null) return;
    setState(() {});
    if (kDebugMode) {
      debugPrint(
        '📋 [DrainQueue] Sending queued message (${next.text.length} chars)',
      );
    }
    unawaited(commonSendVoiceOrSynthetic(next.text));
  }

  /// Cancel the queued follow-ups and put their text back into the
  /// composer, in the order they were typed, so the user can edit or discard
  /// it instead of losing it. A draft typed meanwhile stays first.
  void cancelPendingMessage({bool focus = false}) {
    final String? queued = followUps.drainToText();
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
    if (focus && mounted) composerFocusNode.requestFocus();
  }
}
