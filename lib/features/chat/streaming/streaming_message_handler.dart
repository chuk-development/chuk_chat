// lib/features/chat/streaming/streaming_message_handler.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction.dart';
import 'package:chuk_chat/features/chat/services/chat_compaction_runner.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/features/chat/services/chat_turn_stats.dart';
import 'package:chuk_chat/features/chat/services/chat_history_builder.dart';
import 'package:chuk_chat/core/network/client_request_ids.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/app/bootstrap/app_lifecycle_service.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_tag_processor.dart';
import 'package:chuk_chat/features/chat/composer/message_composition_service.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/features/tools/services/tool_image_result_service.dart';
import 'package:chuk_chat/features/tools/services/tool_result_cache_registry.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_foreground_service.dart';
import 'package:chuk_chat/features/chat/services/round_content_block_service.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/core/network/retry_backoff.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/features/chat/streaming/turn_continuation.dart';

/// Handles message streaming and sending
class StreamingMessageHandler {
  StreamingMessageHandler() {
    // Hook app lifecycle so we can flush the in-progress snapshot to disk
    // before the OS suspends us. Without this the last few hundred ms of
    // streamed text get dropped when the user backgrounds the app mid-stream.
    AppLifecycleService.instance.addOnPauseCallback(_handleAppPaused);
  }

  final StreamingManager _streamingManager = StreamingManager();

  // Callbacks
  Function(String)? onShowSnackBar;
  Function()? onUpdateUI;
  Function(int index, String content, String reasoning, String chatId)?
  onMessageUpdate;
  Function(
    int index,
    String content,
    String reasoning,
    String chatId,
    double? tps,
  )?
  onMessageFinalize;
  Function(int index, List<ToolCall> toolCalls, String chatId)?
  onToolCallsUpdate;
  Function(
    int index,
    List<String> imagePaths,
    String imageMetasJson,
    String? imageCostEur,
    String? imageGeneratedAt,
    String toolCallsJson,
    String chatId,
  )?
  onToolImagesProcessed;

  /// Called when content blocks are updated during or after the tool loop.
  /// [contentBlocksJson] is a JSON-encoded list of [ContentBlock] objects.
  Function(int index, String contentBlocksJson, String chatId)?
  onContentBlocksUpdate;

  /// Called when an outbound request payload is prepared for a streaming pass.
  /// Used by debug export to inspect exactly what was sent.
  Function(int index, String requestPayloadJson, String chatId)?
  onRequestPayloadUpdate;

  Function(String chatId, int index, String content, String reasoning)?
  onBackgroundUpdate;

  /// Called when the active stream is torn down (dispose / cancel /
  /// untrapped error) before [onMessageFinalize] had a chance to run.
  /// Hosts use this to flag the persisted assistant message with
  /// `ChatMessageStatus.interrupted` so the UI can offer "Continue
  /// generation" on next render.
  Function(String chatId, int index)? onStreamInterrupted;

  /// Fires on a periodic timer (and immediately on lifecycle pause /
  /// dispose) while a stream is active. Carries the most recent
  /// snapshot of the in-progress assistant message so the host can
  /// persist it to disk — even when the chat is foregrounded and
  /// [onBackgroundUpdate] would be a no-op. Hosts should write
  /// [content] + [reasoning] (+ [contentBlocksJson] when present)
  /// onto the message row at [index] in chat [chatId] without
  /// triggering a full chat re-encode each tick. [forceImmediate]
  /// is true when the flush is triggered by lifecycle-pause or
  /// dispose — the host should bypass any debounce in that case.
  Function(
    String chatId,
    int index,
    String content,
    String reasoning,
    String? contentBlocksJson,
    bool forceImmediate,
  )?
  onStreamTick;

  Function()? onPaymentRequired;

  /// The turn compacted a copy of chat [chatId]'s rows. [row] is the
  /// summarized row with its stored summary ([ChatCompaction.fieldKey],
  /// JSON [CompactionRecord]); the host puts it on its own row at [index]
  /// only when that row is still the same message
  /// ([ChatCompaction.sameMessage]) and the host still shows [chatId].
  void Function(String chatId, int index, Map<String, String> row)?
  onCompactionStored;

  /// The send failed before the server accepted it (no frame came back) on
  /// a network error, after the pass's own reconnect retries. The host
  /// moves the message into the offline outbox and answers true; then this
  /// handler only ends the turn, without an error text in the chat
  /// (docs/OFFLINE_SEND.md). False or null: the normal error path runs.
  Future<bool> Function(String chatId, int placeholderIndex)? onSendNotAccepted;

  /// The turn ended on an error after its retries (the error text is in the
  /// answer). [code] is the server's or the stream's error code. The
  /// headless outbox turn reads it: a turn the server can de-duplicate
  /// ([StreamErrorCodes.resendSameId]) goes back to the outbox instead of
  /// keeping the error (docs/OFFLINE_SEND.md).
  void Function(
    String chatId,
    int placeholderIndex,
    String error,
    String? code,
  )?
  onTurnError;

  bool _isStreaming = false;
  bool _isSending = false;
  bool _isDisposed = false;
  // Set by cancelStream(); checked at every agentic-pass boundary so a
  // cancel that lands while a tool is still running (e.g. image gen, 3-5s)
  // stops the loop instead of firing one more streaming pass once the tool
  // resolves. Reset at the start of each sendMessage().
  bool _cancelRequested = false;

  /// The chat whose stop this handler declared last. Only that one is taken
  /// back when the page goes away — another thread's stop is not this page's
  /// to withdraw.
  String? _stopIntentChatId;
  bool _hasForegroundKeepAliveLock = false;
  Future<void>? _activeToolLoopFuture;

  // --- Periodic streaming snapshot persistence ---
  //
  // The streaming callbacks emit interim text into the active chat UI on
  // every token, but the chat is only written to disk on round boundaries
  // (and via the debounced background path). When the app is suspended
  // mid-token the trailing text is lost.  We mirror the most recent
  // (content, reasoning) into [_currentSnapshot] and flush it every
  // [_snapshotInterval] (or immediately on lifecycle pause / dispose).
  static const Duration _snapshotInterval = Duration(milliseconds: 500);
  Timer? _snapshotTimer;
  _StreamingSnapshot? _currentSnapshot;
  bool _streamFinalized = false;

  bool get isStreaming => _isStreaming;
  bool get isSending => _isSending;

  /// The chat whose turn this handler runs, from send to the turn's end.
  /// Set even between passes, while tools run or the network is gone, so
  /// the composer keeps its stop button for the whole turn.
  String? _turnChatId;

  /// Ends the turn in the [StreamingManager]. With [notify] it announces the
  /// answer (see [StreamingManagerBase.endTurn]); every other end only closes
  /// the turn. Idempotent.
  void _endTurn({
    bool notify = false,
    String preview = '',
    bool stopped = false,
  }) {
    final String? chatId = _turnChatId;
    _turnChatId = null;
    if (chatId == null) return;
    unawaited(
      _streamingManager.endTurn(
        chatId,
        notify: notify,
        contentPreview: preview,
        chatTitle: ChatStorageService.getChatById(chatId)?.title,
        stopped: stopped,
      ),
    );
  }

  String? _turnRequestBase;

  /// The `client_request_id` base of the latest turn (pass n sends
  /// `<base>-p<n>`). A send that goes into the outbox after it never
  /// reached the server stores it, so the re-send uses the same ids.
  String? get turnRequestBase => _turnRequestBase;
  Future<void>? get activeToolLoopFuture => _activeToolLoopFuture;

  // In-memory cache for resolved Base64 images (storage path -> data URL)

  /// Send a message with streaming response
  Future<void> sendMessage({
    required String userInput,
    required List<AttachedFile> attachedFiles,
    required String selectedModelId,
    required String? selectedProviderSlug,
    required List<Map<String, String>> messages,
    required String? systemPrompt,
    required String? activeChatId,
    required int placeholderIndex,
    required Future<String?> Function() getProviderSlug,
    required bool isOffline,
    bool includeRecentImagesInHistory = true,
    bool includeAllImagesInHistory = false,
    bool includeReasoningInHistory = false,
    bool includeToolResultsInHistory = true,
    bool toolCallingEnabled = true,
    bool toolDiscoveryMode = true,
    String? reasoningEffort,
    String? continuePriorText,
    String? continuePriorContentBlocksJson,
    bool regenerate = false,
    bool modelSelectionCaptured = false,
  }) async {
    if (_isDisposed) return;
    DebugTrace.sendPressed(); // CHAT-258 debug panel: turn start

    // Check if THIS specific chat is currently streaming (not some other chat)
    final bool thisChatIsStreaming =
        activeChatId != null && _streamingManager.isStreaming(activeChatId);

    if (thisChatIsStreaming) {
      await cancelStream(activeChatId);
      return;
    }

    // The caller has already put the question and its placeholder into
    // the chat. A send that stops here ends the placeholder as a failed
    // turn with Retry, so the question and its files stay (CHAT-434).
    void notStarted(String sentence) {
      onShowSnackBar?.call(sentence);
      if (activeChatId == null || activeChatId.isEmpty) return;
      _failPlaceholderBeforeStart(
        messages,
        chatId: activeChatId,
        placeholderIndex: placeholderIndex,
        sentence: sentence,
        continuation: continuePriorText != null,
      );
    }

    if (_isSending) {
      notStarted(
        'The question was not sent: the last one is still on its way. '
        'Tap Retry to ask again.',
      );
      return;
    }

    // Check network status before sending
    if (isOffline) {
      notStarted(
        'The question was not sent: there is no internet connection. '
        'Tap Retry when you are online again.',
      );
      return;
    }

    if (attachedFiles.any((f) => f.isUploading)) {
      notStarted(
        'The question was not sent: a file is still uploading. '
        'Tap Retry when the upload is done.',
      );
      return;
    }

    if (activeChatId == null || activeChatId.isEmpty) {
      onShowSnackBar?.call('Cannot send message without an active chat.');
      return;
    }

    // Debug: Log attached files
    if (kDebugMode) {
      debugPrint(
        '📎 [StreamingHandler] Received ${attachedFiles.length} attached files',
      );
      for (final f in attachedFiles) {
        debugPrint(
          '  - ${f.fileName}: isImage=${f.isImage}, encryptedPath=${f.encryptedImagePath}, isUploading=${f.isUploading}',
        );
      }
    }

    // Build API history (with optional images and reasoning)
    List<Map<String, dynamic>> apiHistory = await _buildApiHistory(
      messages,
      userInput,
      includeRecentImages: includeRecentImagesInHistory,
      includeAllImages: includeAllImagesInHistory,
      includeReasoning: includeReasoningInHistory,
      includeToolResults: includeToolResultsInHistory,
    );

    // Prepare message using MessageCompositionService
    final result = await MessageCompositionService.prepareMessage(
      userInput: userInput,
      attachedFiles: attachedFiles,
      selectedModelId: selectedModelId,
      apiHistory: apiHistory,
      systemPrompt: systemPrompt,
      getProviderSlug: getProviderSlug,
      continuation: continuePriorText != null,
    );

    if (!result.isValid) {
      notStarted(
        result.errorMessage ??
            'The question was not sent. Tap Retry to ask again.',
      );
      return;
    }

    // Extract prepared values
    final String accessToken = result.accessToken!;
    final String providerSlug = result.providerSlug!;
    final int maxResponseTokens = result.maxResponseTokens!;
    final String? effectiveSystemPrompt = result.effectiveSystemPrompt;
    final String aiPromptContent = result.aiPromptContent!;
    final List<String>? images = result.images;

    // Debug: Log what images we're sending
    if (kDebugMode) {
      debugPrint('🚀 [StreamingHandler] Sending to API:');
      debugPrint('  - images: ${images?.length ?? 0}');
      if (images != null && images.isNotEmpty) {
        for (int i = 0; i < images.length; i++) {
          final preview = images[i].length > 50
              ? images[i].substring(0, 50)
              : images[i];
          debugPrint('  - image[$i]: $preview...');
        }
      }
    }

    _isSending = true;
    _isStreaming = true;
    _cancelRequested = false;
    _streamFinalized = false;
    _clearSnapshot();
    // A previous turn of this handler that never reached its end (a
    // teardown) must not hold its chat open.
    _endTurn();
    _turnChatId = activeChatId;
    _streamingManager.beginTurn(activeChatId);
    onUpdateUI?.call();
    await _acquireForegroundKeepAlive();

    final chatId = activeChatId;

    // Request idempotency: an outbox row armed its base for this turn, so
    // its passes keep the same `client_request_id` across app restarts. A
    // Retry of a message whose turn ended while the server still held it
    // (`connection_lost`, `request_pending`) asks with that turn's ids, so
    // the server answers from its record instead of billing again. Any
    // other turn gets a fresh base; pass n sends `<base>-p<n>`.
    Map<String, String>? turnUserRow;
    if (continuePriorText == null) {
      for (var i = messages.length - 1; i >= 0; i--) {
        if (messages[i]['sender'] == 'user') {
          turnUserRow = messages[i];
          break;
        }
      }
    }
    final String? turnMessageKey = ClientRequestIds.messageKeyOf(turnUserRow);
    final String requestBase =
        ClientRequestIds.take(chatId) ??
        ClientRequestIds.takeForRetry(chatId, turnMessageKey) ??
        ClientRequestIds.freshBase();
    _turnRequestBase = requestBase;
    // The usage stamped on this turn's answer is only what this turn
    // records.
    ChatTurnStats.instance.beginTurn(chatId);

    // The chat picks the tool loop: the host's fold for an Agents thread,
    // upstream's client-side loop for a chuk_chat chat.
    final ToolCallHandler toolCallHandler = ToolCallHandler.forChat(chatId);

    // Capture an immutable copy of `messages` at send start. The caller
    // passes the widget's live _messages list by reference; if the user
    // switches chats during a tool-loop multi-pass turn the live list is
    // cleared and refilled with another chat's content. Using the
    // captured copy keeps the background snapshot anchored to *this*
    // chat's user message + placeholder pair, no matter what the widget
    // does afterwards.
    final List<Map<String, dynamic>> capturedMessagesSnapshot = messages
        .map((m) => Map<String, dynamic>.from(m))
        .toList();

    // The send time stored on this turn's user message (the last user row;
    // the list already holds it): its `[Sent: …]` line. None for a
    // "continue generation" turn, which sends no user message of its own.
    String? turnSentAt;
    if (continuePriorText == null) {
      for (var i = messages.length - 1; i >= 0; i--) {
        if (messages[i]['sender'] == 'user') {
          turnSentAt = messages[i]['sentAt'];
          break;
        }
      }
    }

    late ToolLoopSession toolSession;
    late String initialSystemPrompt;
    try {
      toolSession = toolCallHandler.createSession(
        initialUserMessage: aiPromptContent,
        userSentAt: turnSentAt,
        history: apiHistory,
        accessToken: accessToken,
        discoveryContextKey: chatId,
        baseSystemPrompt: effectiveSystemPrompt,
        modelId: selectedModelId,
        toolCallingEnabled: toolCallingEnabled,
        discoveryMode: toolDiscoveryMode,
        // Native OpenAI tool calling over the /v2/ws transport. Web falls back
        // to the prompt-based scheme (its stream manager does not consume
        // native tool_calls frames).
        nativeToolCalling: !kIsWeb,
      );
      toolSession.applyWorkspace(
        WorkspaceStorageService.getWorkspaceForChat(chatId),
      );
      initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
        toolSession,
      );
    } catch (error, stack) {
      logUserError(error, stack, 'tool session');
      final String failureMessage = _failedTurnText(
        chatId,
        'The question was not sent. Tap Retry to ask again.',
      );
      if (onMessageFinalize != null) {
        onMessageFinalize!(placeholderIndex, failureMessage, '', chatId, null);
      }
      onTurnError?.call(chatId, placeholderIndex, '$error', null);
      onShowSnackBar?.call('The question was not sent.');
      _markStreamFinalized();
      _isStreaming = false;
      _isSending = false;
      onUpdateUI?.call();
      await _releaseForegroundKeepAlive();
      return;
    }

    // Long chat: summarize the older turns first (docs/GOTCHAS.md, "Chat
    // compaction"). Replaces the old hard "Too much context" stop. A send,
    // a resend and a regenerate end with the user row before the
    // placeholder; a "continue generation" turn's rows end with the answer
    // it continues (the placeholder), and they may be read-only, so it
    // compacts a copy and hands the summary to the host.
    final bool continuing = continuePriorText != null;
    final int compactEnd = continuing ? messages.length : placeholderIndex - 1;
    final bool canCompact = continuing
        ? compactEnd >= 2 && placeholderIndex == messages.length - 1
        : compactEnd >= 1 &&
              compactEnd < messages.length &&
              messages[compactEnd]['sender'] == 'user';
    if (canCompact) {
      // The runner works on a copy of `0..compactEnd-1` (the live list may
      // hold another chat when the summary returns); the history is rebuilt
      // from that copy and the host writes the summary back after checking
      // the chat and the row ([onCompactionStored]).
      Future<List<Map<String, dynamic>>> buildBefore(
        List<Map<String, String>> rows, [
        List<int>? starts,
      ]) => ChatHistoryBuilder.build(
        messages: rows,
        pendingUserText: userInput,
        includeRecentImages: includeRecentImagesInHistory,
        includeAllImages: includeAllImagesInHistory,
        includeReasoning: includeReasoningInHistory,
        includeToolResults: includeToolResultsInHistory,
        messageStarts: starts,
      );
      final compaction = await ChatCompactionRunner.beforeSend(
        messages: messages,
        end: compactEnd,
        chatId: chatId,
        modelId: selectedModelId,
        providerSlug: providerSlug,
        accessToken: accessToken,
        systemPrompt: initialSystemPrompt,
        tools: toolCallHandler.nativeToolDefinitions(toolSession),
        history: apiHistory,
        pendingMessage: toolSession.firstPassMessage,
        buildHistory: buildBefore,
        // A continue: the answer it continues is measured again after the
        // summary.
        madeAt: continuing ? compactEnd - 1 : compactEnd,
      );
      if (compaction.overflow) {
        final String failureMessage = compaction.overflowMessage;
        onMessageFinalize?.call(
          placeholderIndex,
          failureMessage,
          '',
          chatId,
          null,
        );
        onShowSnackBar?.call(failureMessage);
        _markStreamFinalized();
        _isStreaming = false;
        _isSending = false;
        onUpdateUI?.call();
        await _releaseForegroundKeepAlive();
        return;
      }
      final int? tailStart = compaction.tailStart;
      final Map<String, String>? target = compaction.target;
      final List<Map<String, String>>? compactedRows = compaction.messages;
      if (compaction.compacted &&
          tailStart != null &&
          target != null &&
          compactedRows != null) {
        // This turn's own snapshot (the background save) carries it too.
        compaction.writeInto(capturedMessagesSnapshot);
        onCompactionStored?.call(chatId, tailStart, target);
        onUpdateUI?.call();
        apiHistory = await buildBefore(compactedRows);
        toolSession = toolCallHandler.createSession(
          initialUserMessage: aiPromptContent,
          userSentAt: turnSentAt,
          history: apiHistory,
          accessToken: accessToken,
          discoveryContextKey: chatId,
          baseSystemPrompt: effectiveSystemPrompt,
          modelId: selectedModelId,
          toolCallingEnabled: toolCallingEnabled,
          discoveryMode: toolDiscoveryMode,
          nativeToolCalling: !kIsWeb,
        );
        toolSession.applyWorkspace(
          WorkspaceStorageService.getWorkspaceForChat(chatId),
        );
        initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
          toolSession,
        );
      }
    }
    const int kMaxStreamingPasses = 20;
    // Weak / flapping mobile links drop the multiplex WS mid-turn (see the
    // backend `websocket_disconnected` analytics). A single reconnect attempt
    // often races the link's recovery and loses, escalating to the far more
    // expensive message-level restart (which rebuilds the whole tool session
    // and resends from scratch). Give the link a few cheap pass-level
    // reconnects with exponential backoff before giving up.
    const int kMaxPassReconnectRetries = 3;

    // How long a turn waits for a lost link to come back before it gives up
    // (see the reconnect branch in `onError`). Long enough for a train
    // tunnel or a dead zone; the server keeps the run going that long.
    const Duration kLinkLossBudget = Duration(minutes: 15);

    // Message-level auto-retry: if the final answer is empty after all
    // tool-loop retries, re-send the last user message once to give the
    // model another chance (separate from the tool-loop internal retries).
    const int kMaxMessageLevelRetries = 1;
    int messageLevelRetries = 0;

    // A server `cache_miss` means a tool-result reference expired/evicted. We
    // clear the local cache registry (so the retry sends full content) and
    // replay the pass once. After clearing, no refs are emitted, so a second
    // miss is impossible — one retry is the ceiling.
    const int kMaxCacheMissRetries = 1;

    // Accumulates display text across all streaming passes so that AI text
    // from earlier passes is never lost when a new pass begins.
    final accumulatedText = StringBuffer();

    // Ordered content blocks built across streaming passes.
    // Each completed pass adds its text + tool_calls blocks here.
    final contentBlocks = <ContentBlock>[];
    int previousToolCallCount = 0;

    // "Continue generation" mode: seed the accumulator with the prior
    // partial body so newly streamed tokens append to what was already
    // captured before the interruption. Without this seed the new stream
    // would overwrite the previously persisted text on the very first
    // token.
    if (continuePriorText != null && continuePriorText.trim().isNotEmpty) {
      accumulatedText.write(continuePriorText.trimRight());
      accumulatedText.write('\n\n');
    }
    if (continuePriorContentBlocksJson != null &&
        continuePriorContentBlocksJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(continuePriorContentBlocksJson);
        if (decoded is List) {
          for (final raw in decoded) {
            if (raw is Map<String, dynamic>) {
              try {
                contentBlocks.add(ContentBlock.fromJson(raw));
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
    }

    /// Encode current content blocks to JSON.
    String encodeBlocks() =>
        jsonEncode(contentBlocks.map((b) => b.toJson()).toList());

    /// Merge accumulated multi-pass text with the final pass text while
    /// avoiding duplicated prefixes/suffixes when the model restarts or
    /// repeats its final answer across passes.
    String mergeAccumulatedWithFinal({
      required String accumulated,
      required String finalText,
    }) {
      final normalizedAccumulated = accumulated.trim();
      final normalizedFinal = finalText.trim();

      if (normalizedAccumulated.isEmpty) return normalizedFinal;
      if (normalizedFinal.isEmpty) return normalizedAccumulated;

      if (normalizedFinal == normalizedAccumulated) {
        return normalizedFinal;
      }
      if (normalizedFinal.startsWith(normalizedAccumulated)) {
        return normalizedFinal;
      }
      if (normalizedAccumulated.startsWith(normalizedFinal)) {
        return normalizedAccumulated;
      }
      // The last interim fragment of the preceding pass often equals the
      // next pass's final answer — drop that trailing duplicate so the flat
      // text field does not contain the final answer twice back-to-back.
      if (normalizedAccumulated.endsWith(normalizedFinal)) {
        return normalizedAccumulated;
      }

      return '$normalizedAccumulated\n\n$normalizedFinal';
    }

    /// Remove text already represented by finalized content blocks so we do
    /// not show duplicated "partial final answer + full final answer".
    String dedupeFinalTextAgainstBlocks(String finalText) {
      final normalizedFinalText = finalText.trim();
      if (normalizedFinalText.isEmpty || contentBlocks.isEmpty) {
        return normalizedFinalText;
      }

      // If the most recent text block already contains this exact final
      // answer, drop it — re-appending would duplicate the same text block.
      ContentBlock? lastTextBlock;
      for (var i = contentBlocks.length - 1; i >= 0; i--) {
        final b = contentBlocks[i];
        if (b.type == ContentBlockType.text &&
            b.text != null &&
            b.text!.trim().isNotEmpty) {
          lastTextBlock = b;
          break;
        }
      }
      if (lastTextBlock != null &&
          lastTextBlock.text!.trim() == normalizedFinalText) {
        return '';
      }
      // Fuzzy duplicate check (whitespace-normalized + contains) catches
      // near-duplicates that exact comparison misses, e.g. when a retry pass
      // re-emits the same answer with minor punctuation/whitespace drift.
      if (RoundContentBlockService.isDuplicateOfEarlierTextBlock(
        normalizedFinalText,
        contentBlocks,
      )) {
        return '';
      }

      final finalizedPrefix = contentBlocks
          .where(
            (block) =>
                block.type == ContentBlockType.text &&
                block.text != null &&
                block.text!.trim().isNotEmpty,
          )
          .map((block) => block.text!.trim())
          .join('\n\n')
          .trim();

      if (finalizedPrefix.isEmpty) {
        return normalizedFinalText;
      }
      if (normalizedFinalText == finalizedPrefix) {
        return '';
      }
      if (normalizedFinalText.startsWith('$finalizedPrefix\n\n')) {
        return normalizedFinalText.substring(finalizedPrefix.length).trim();
      }
      if (finalizedPrefix.startsWith(normalizedFinalText)) {
        return '';
      }

      return normalizedFinalText;
    }

    /// Finalize stale tool calls and notify/persist updated UI state.
    ///
    /// This is used in terminal/error paths where tool execution can be
    /// interrupted, leaving running/pending calls orphaned.
    void finalizeStaleToolState() {
      final sessionToolCalls = toolSession.toolCalls;
      if (sessionToolCalls.isNotEmpty) {
        finalizeStaleToolCalls(sessionToolCalls);
        onToolCallsUpdate?.call(placeholderIndex, sessionToolCalls, chatId);
      }

      var blocksChanged = false;
      for (final block in contentBlocks) {
        if (block.type == ContentBlockType.toolCalls &&
            block.toolCalls != null &&
            finalizeStaleToolCalls(block.toolCalls!)) {
          blocksChanged = true;
        }
      }

      if (blocksChanged) {
        onContentBlocksUpdate?.call(placeholderIndex, encodeBlocks(), chatId);
      }
    }

    Future<void> startStreamingPass({
      required String message,
      required List<Map<String, dynamic>> history,
      required String? systemPrompt,
      List<String>? passImages,
      int? turnHistoryIndex,
      int currentPass = 0,
      int reconnectRetries = 0,
      int cacheMissRetries = 0,
      String? passRequestId,
      DateTime? linkLostAt,
    }) async {
      // One `client_request_id` per pass; a retry of this pass (reconnect,
      // cache miss) passes it back in, so the server answers it once.
      final String requestId =
          passRequestId ??
          ClientRequestIds.forPass(requestBase, currentPass + 1);
      // A cancel landed (button) — the current stream was already torn down
      // and the message finalized by cancelStream(); do not open another pass.
      if (_cancelRequested) {
        await _releaseForegroundKeepAlive();
        return;
      }

      if (currentPass >= kMaxStreamingPasses) {
        // The tool loop shuts the tools a few passes before this point and
        // forces a final answer (see `finalAnswerRequested` below), so this
        // is only reached when even that produced nothing new. Keep what the
        // turn already wrote; the stop text is only for a turn with no text.
        final written = accumulatedText.toString().trim();
        final stopMessage = written.isNotEmpty
            ? written
            : 'Tool loop stopped after reaching the safety limit.';
        finalizeStaleToolState();
        if (onMessageFinalize != null) {
          onMessageFinalize!(placeholderIndex, stopMessage, '', chatId, null);
        }
        if (onBackgroundUpdate != null) {
          onBackgroundUpdate!(chatId, placeholderIndex, stopMessage, '');
        }
        _markStreamFinalized();
        _isStreaming = false;
        _isSending = false;
        onUpdateUI?.call();
        await _releaseForegroundKeepAlive();
        return;
      }

      if (_hasForegroundKeepAliveLock && _streamingManager.isAppInBackground) {
        try {
          await StreamingForegroundService.startService();
        } catch (error) {
          if (kDebugMode) {
            debugPrint(
              'Failed to start foreground service in background: $error',
            );
          }
        }
      }

      if (onRequestPayloadUpdate != null) {
        final requestPayload = <String, dynamic>{
          'pass': currentPass + 1,
          'message': message,
          'history_count': history.length,
          'history': history,
          if (systemPrompt != null && systemPrompt.trim().isNotEmpty)
            'system_prompt': systemPrompt,
          if (passImages != null && passImages.isNotEmpty) 'images': passImages,
        };
        onRequestPayloadUpdate!(
          placeholderIndex,
          jsonEncode(requestPayload),
          chatId,
        );
      }

      final stream = WebSocketChatService.sendStreamingChat(
        modelSelectionCaptured: modelSelectionCaptured,
        accessToken: accessToken,
        message: message,
        modelId: selectedModelId,
        providerSlug: providerSlug,
        history: history.isEmpty ? null : history,
        systemPrompt: systemPrompt,
        maxTokens: maxResponseTokens,
        images: passImages,
        reasoningEffort: reasoningEffort,
        // Pin the chat id so MultiplexSession enforces single-stream-
        // per-chat and cancels any racing concurrent send (e.g. an
        // overlapping title generation call) before this pass starts.
        chatId: chatId,
        // Native tool calling: the enabled tools as OpenAI function defs. Sent
        // on every pass; empty (prompt-based) when native mode is off.
        tools: toolCallHandler.nativeToolDefinitions(toolSession),
        toolChoice: ToolCallHandler.nativeToolChoice(toolSession),
        requestPass: currentPass + 1,
        turnHistoryIndex: turnHistoryIndex,
        clientRequestId: requestId,
        // "Continue generating" with no written request: the server reads
        // the mark and goes on with the cut answer (turn_continuation.dart).
        retryKind: continuePriorText != null && userInput.trim().isEmpty
            ? TurnContinuation.retryKind
            : null,
        // A retry REPLACES the last answer, so the host drops the turn being
        // retried instead of storing the same question again. Only the first
        // pass says so: later passes of the same turn are continuations, and
        // telling the host to drop again would eat the turn this retry started.
        regenerate: regenerate && currentPass == 0,
      );

      await _streamingManager.startStream(
        chatId: chatId,
        messageIndex: placeholderIndex,
        stream: stream,
        onUpdate: (content, reasoning) {
          if (_isDisposed) return;
          // Structural, no text matching: the streamed content is the model
          // working (not the answer) whenever we're mid tool-loop (a prior
          // round already produced blocks) OR a tool-call token has appeared
          // in this round's stream. It then folds into the round's reasoning
          // on completion. A plain round with no tool calls streams live.
          final isWorkingRound =
              contentBlocks.isNotEmpty || hasToolCallStartMarker(content);
          final displayContent = isWorkingRound
              ? ''
              : stripToolCallBlocksForDisplay(content);
          final prefix = accumulatedText.toString();
          final fullDisplay = prefix.isEmpty
              ? displayContent
              : '$prefix$displayContent';

          if (onMessageUpdate != null) {
            onMessageUpdate!(placeholderIndex, fullDisplay, reasoning, chatId);
          }
          if (onBackgroundUpdate != null) {
            onBackgroundUpdate!(
              chatId,
              placeholderIndex,
              fullDisplay,
              reasoning,
            );
          }
          // Mirror the latest streamed snapshot so the periodic flusher
          // can persist it even if no further tokens arrive (e.g. the OS
          // suspends us between rounds).
          _recordSnapshot(
            chatId: chatId,
            index: placeholderIndex,
            content: fullDisplay,
            reasoning: reasoning,
          );
        },
        onComplete: (finalContent, finalReasoning, tps) {
          if (_isDisposed) return;

          // onComplete is sync in StreamingManager, so tool-loop continuation
          // runs asynchronously and is tracked for lifecycle safety.
          final completionFuture = () async {
            try {
              await _updateForegroundNotification(
                title: 'Running tools...',
                content: 'AI is processing tool calls',
              );
              final turnSignals = ToolTurnSignals.fromMeta(
                _streamingManager.getLatestMeta(chatId),
              );

              // Keep the last passes of the budget for the forced final
              // answer: from here on a tool request is not run, the next
              // pass goes out without tools and asks for the answer.
              if (currentPass + 1 >= kMaxStreamingPasses - 3) {
                toolSession.finalAnswerRequested = true;
              }

              final loopResult = await toolCallHandler.processAssistantResponse(
                session: toolSession,
                content: finalContent,
                reasoning: finalReasoning,
                turnSignals: turnSignals,
                // Native tool calls assembled server-side this pass. When
                // non-empty the loop drives a native assistant(tool_calls) +
                // tool round-trip; empty means a plain text turn (or the
                // prompt-based fallback), handled by text parsing.
                nativeToolCalls: _streamingManager.getNativeToolCalls(chatId),
                onToolCallsUpdated: (toolCalls) {
                  onToolCallsUpdate?.call(placeholderIndex, toolCalls, chatId);
                },
              );

              if (_isDisposed) return;

              if (loopResult.shouldContinue && loopResult.nextStep != null) {
                final interimText = loopResult.interimContent?.trim() ?? '';

                // --- Build content blocks for this completed pass ---
                // Determine which tool calls are new in this round.
                final allToolCalls = loopResult.toolCalls;
                final newToolCalls = allToolCalls.length > previousToolCallCount
                    ? allToolCalls.sublist(previousToolCallCount)
                    : <ToolCall>[];
                previousToolCallCount = allToolCalls.length;

                // When the model emitted text BETWEEN tool calls in the
                // same round, prefer the segmented builder so the UI can
                // show "intro text → tool → result text → next tool" in
                // the original order instead of bundling all tools at top.
                // We still pass the same set of new tool calls to the
                // legacy path as a fallback when no interleaving occurred.
                final newSegments = loopResult.interleavedSegments
                    .where(
                      (s) =>
                          s.isText ||
                          (s.toolCall != null &&
                              !contentBlocks.any(
                                (block) =>
                                    block.toolCalls?.any(
                                      (tc) => tc.id == s.toolCall!.id,
                                    ) ??
                                    false,
                              )),
                    )
                    .toList();
                final useSegmented =
                    newSegments.isNotEmpty &&
                    newSegments.any((s) => s.isToolCall);
                final roundResult = useSegmented
                    ? RoundContentBlockService.buildSegmentedRoundBlocks(
                        segments: newSegments,
                        providerReasoning: finalReasoning,
                        existingBlocks: contentBlocks,
                      )
                    : RoundContentBlockService.buildRoundBlocks(
                        interimText: interimText,
                        providerReasoning: finalReasoning,
                        newToolCalls: newToolCalls,
                        interimBeforeToolCalls:
                            loopResult.interimBeforeToolCalls,
                        // Never fold content into reasoning: reasoning is a
                        // toggleable channel, so folded prose vanishes when the
                        // user hides reasoning. The content channel is the
                        // answer and is always shown verbatim.
                        existingBlocks: contentBlocks,
                      );
                final appendedBlocks = roundResult.blocks;
                contentBlocks.addAll(appendedBlocks);

                // Append side-effect blocks produced by tools this round
                // (e.g. a places lookup -> `<map>` block). These ride
                // after the tool-calls block they came from so the user
                // sees the artifact right next to the call that produced it.
                final producedThisRound = loopResult.producedBlocks;
                if (producedThisRound.isNotEmpty) {
                  contentBlocks.addAll(producedThisRound);
                }

                // Fire content blocks update so the UI can render them.
                if (appendedBlocks.isNotEmpty || producedThisRound.isNotEmpty) {
                  onContentBlocksUpdate?.call(
                    placeholderIndex,
                    encodeBlocks(),
                    chatId,
                  );
                  // Refresh the snapshot's contentBlocks payload so the
                  // periodic flusher persists the new blocks alongside the
                  // text mid-stream.
                  _recordSnapshot(
                    chatId: chatId,
                    index: placeholderIndex,
                    content:
                        _currentSnapshot?.content ?? accumulatedText.toString(),
                    reasoning: _currentSnapshot?.reasoning ?? '',
                    contentBlocksJson: encodeBlocks(),
                  );
                }

                // Interim content-channel prose is folded into this round's
                // reasoning block (collapsed in the tool-call bar), so it must
                // NOT accumulate into the flat answer text — otherwise the
                // model's chain-of-thought + draft code leaks into the body.

                // Keep accumulated visible text between passes so the user
                // never sees earlier assistant text disappear.
                final persistedInterim = accumulatedText.toString();
                if (onMessageUpdate != null) {
                  onMessageUpdate!(
                    placeholderIndex,
                    persistedInterim,
                    finalReasoning,
                    chatId,
                  );
                }
                if (onBackgroundUpdate != null) {
                  onBackgroundUpdate!(
                    chatId,
                    placeholderIndex,
                    persistedInterim,
                    finalReasoning,
                  );
                }

                if (_isDisposed) return;
                if (_cancelRequested) {
                  await _releaseForegroundKeepAlive();
                  return;
                }

                // Persist this pass's images before the loop moves on. The
                // next pass builds its own tool-call list, so an image
                // generated here is otherwise never written to storage and
                // the chat keeps only the provider's temporary URL.
                await _processToolImages(
                  loopResult.toolCalls,
                  placeholderIndex,
                  chatId,
                );

                // Later passes carry the turn's images in its own history
                // entry, not on the pass message (prompt cache, order).
                final next = loopResult.nextStep!.withTurnImages(images);
                await _updateForegroundNotification(
                  title: 'Generating response...',
                  content: 'AI is continuing the response',
                );
                // Yield to event loop so interim UI updates can paint first.
                await Future<void>.delayed(Duration.zero);
                await startStreamingPass(
                  message: next.message,
                  history: next.history,
                  systemPrompt: next.systemPrompt,
                  passImages: next.passImages,
                  turnHistoryIndex: next.turnUserIndex,
                  currentPass: currentPass + 1,
                );
                return;
              }

              if (_isDisposed) return;

              // Persist tool-generated images to encrypted storage
              await _processToolImages(
                loopResult.toolCalls,
                placeholderIndex,
                chatId,
              );

              // Defensive: finalize any tool calls that are still
              // running/pending (e.g. due to background race conditions).
              final finalToolCalls = loopResult.toolCalls.toList();
              finalizeStaleToolCalls(finalToolCalls);

              // Also finalize stale tool calls inside content blocks.
              for (final block in contentBlocks) {
                if (block.type == ContentBlockType.toolCalls &&
                    block.toolCalls != null) {
                  finalizeStaleToolCalls(block.toolCalls!);
                }
              }

              // Notify UI with finalized tool calls.
              if (finalToolCalls.isNotEmpty) {
                onToolCallsUpdate?.call(
                  placeholderIndex,
                  finalToolCalls,
                  chatId,
                );
              }

              final resolvedFinalContent =
                  loopResult.finalContent ?? finalContent;

              // Message-level auto-retry: if the model returned an empty
              // response after all tool-loop retries, re-send the original
              // user message once more so the model gets a fresh chance.
              if (resolvedFinalContent.trim().isEmpty &&
                  loopResult.inlineArtifacts.isEmpty &&
                  messageLevelRetries < kMaxMessageLevelRetries &&
                  !_isDisposed) {
                messageLevelRetries++;

                if (kDebugMode) {
                  debugPrint(
                    '[StreamingHandler] Empty response after tool loop — '
                    'auto-retrying (attempt $messageLevelRetries/$kMaxMessageLevelRetries)',
                  );
                }

                // Reset the tool session for a clean retry
                final retrySession = toolCallHandler.createSession(
                  initialUserMessage: aiPromptContent,
                  userSentAt: turnSentAt,
                  history: apiHistory,
                  accessToken: accessToken,
                  discoveryContextKey: chatId,
                  baseSystemPrompt: effectiveSystemPrompt,
                  modelId: selectedModelId,
                  toolCallingEnabled: toolCallingEnabled,
                  discoveryMode: toolDiscoveryMode,
                  nativeToolCalling: !kIsWeb,
                );
                retrySession.applyWorkspace(
                  WorkspaceStorageService.getWorkspaceForChat(chatId),
                );
                final retryPrompt = await toolCallHandler
                    .buildInitialSystemPrompt(retrySession);

                // Replace the tool session for subsequent passes
                toolSession = retrySession;
                contentBlocks.clear();
                accumulatedText.clear();
                previousToolCallCount = 0;

                await Future<void>.delayed(const Duration(milliseconds: 500));
                if (_isDisposed) return;
                if (_cancelRequested) {
                  await _releaseForegroundKeepAlive();
                  return;
                }

                await startStreamingPass(
                  message: retrySession.firstPassMessage,
                  history: apiHistory,
                  systemPrompt: retryPrompt,
                  passImages: images,
                  currentPass: currentPass + 1,
                );
                return;
              }

              final rawContent =
                  resolvedFinalContent.isEmpty &&
                      loopResult.inlineArtifacts.isEmpty
                  ? 'The model returned an empty response. Tap resend on your last message to continue.'
                  : resolvedFinalContent;
              final effectiveReasoning =
                  loopResult.finalReasoning ?? finalReasoning;

              // Prepend accumulated text from previous passes so nothing
              // is lost in the flat message field (backward compat).
              final effectiveContent = mergeAccumulatedWithFinal(
                accumulated: accumulatedText.toString(),
                finalText: rawContent,
              );

              // Process inline <artifact> tags in the finalized text.
              // Each tag becomes a synthetic artifact_manager ToolCall so the
              // existing inline-card render path picks it up, and the tag is
              // persisted via ArtifactStorageService (create or rewrite) for
              // version history.
              final syntheticArtifactCalls =
                  await ArtifactTagProcessor.processTags(
                    inlineArtifacts: loopResult.inlineArtifacts,
                    priorCalls: finalToolCalls,
                    chatId: chatId,
                  );
              if (syntheticArtifactCalls.isNotEmpty) {
                finalToolCalls.addAll(syntheticArtifactCalls);
                onToolCallsUpdate?.call(
                  placeholderIndex,
                  finalToolCalls,
                  chatId,
                );
              }

              // Append any side-effect blocks (e.g. a `<map>` block) carried
              // on the final-answer loop result. They may arrive here if a
              // producing tool ran in the same pass that emitted the final
              // text instead of continuing the loop.
              final finalProducedBlocks = loopResult.producedBlocks;
              if (finalProducedBlocks.isNotEmpty) {
                contentBlocks.addAll(finalProducedBlocks);
              }

              // --- Build final content blocks ---
              if (contentBlocks.isNotEmpty) {
                // The final pass's reasoning — the model "thinking" after the
                // tools ran, just before it writes the final answer — only
                // lived in the flat message reasoning field, which the bubble
                // suppresses in content-block mode. So it never rendered: a
                // web-search turn showed the pass-1 "I should search"
                // reasoning but silently dropped the pass-2 "based on the
                // results…" reasoning. Emit it as its own reasoning block,
                // right before the final text, mirroring how each tool round's
                // reasoning is captured. Skip if an identical reasoning block
                // is already present (model repeated itself / single-pass).
                final finalReasoningText = effectiveReasoning.trim();
                final reasoningAlreadyShown = contentBlocks.any(
                  (b) =>
                      b.type == ContentBlockType.reasoning &&
                      (b.text?.trim() ?? '') == finalReasoningText,
                );
                if (finalReasoningText.isNotEmpty && !reasoningAlreadyShown) {
                  contentBlocks.add(ContentBlock.reasoning(finalReasoningText));
                }

                // Only use the final pass's text for the text block —
                // interim text from earlier passes is already in content
                // blocks.
                final finalText = dedupeFinalTextAgainstBlocks(
                  stripToolCallBlocksForDisplay(rawContent),
                ).trim();
                if (finalText.isNotEmpty) {
                  contentBlocks.add(ContentBlock.text(finalText));
                }
                onContentBlocksUpdate?.call(
                  placeholderIndex,
                  encodeBlocks(),
                  chatId,
                );
              }

              if (onMessageFinalize != null) {
                onMessageFinalize!(
                  placeholderIndex,
                  effectiveContent,
                  effectiveReasoning,
                  chatId,
                  tps,
                );
              }
              if (onBackgroundUpdate != null) {
                onBackgroundUpdate!(
                  chatId,
                  placeholderIndex,
                  effectiveContent,
                  effectiveReasoning,
                );
              }

              await _updateForegroundNotification(
                title: 'Response ready',
                content: effectiveContent,
              );
              // The one place the answer is complete: announce it here, not
              // at the `done` of each tool-loop pass.
              _endTurn(notify: true, preview: effectiveContent);

              _markStreamFinalized();
              _isStreaming = false;
              _isSending = false;
              onUpdateUI?.call();
              await _releaseForegroundKeepAlive();
            } catch (error) {
              if (_isDisposed) return;
              if (kDebugMode) {
                debugPrint('Tool loop processing failed: $error');
              }
              finalizeStaleToolState();
              logUserError(error, null, 'tool loop');
              final String userMessage = _failedTurnText(
                chatId,
                'The tools of this answer did not finish. Tap Retry to ask '
                'again.',
              );
              if (onMessageFinalize != null) {
                onMessageFinalize!(
                  placeholderIndex,
                  userMessage,
                  '',
                  chatId,
                  null,
                );
              }
              onShowSnackBar?.call('The answer could not be finished.');
              _markStreamFinalized();
              _isStreaming = false;
              _isSending = false;
              onUpdateUI?.call();
              await _releaseForegroundKeepAlive();
            }
          }();

          _activeToolLoopFuture = completionFuture;
          unawaited(completionFuture);
        },
        onError: (errorMessage, {String? code}) async {
          // Read (and clear) the text this pass had streamed when it was cut
          // off, before any early return, so a stale copy never leaks into a
          // later error of the same chat.
          final interruptedPartial =
              _streamingManager.takeInterruptedPartial(chatId) ?? '';
          if (_isDisposed) return;

          // A referenced tool result is no longer cached server-side. Drop the
          // registry so the replay uploads full content, then retry this pass
          // once. Refs can't miss again after the clear.
          if ((code == kCacheMissErrorCode ||
                  errorMessage.contains(kCacheMissErrorCode)) &&
              cacheMissRetries < kMaxCacheMissRetries &&
              !_isDisposed) {
            ToolResultCacheRegistry.instance.handleMiss();
            unawaited(() async {
              if (_isDisposed) return;
              await startStreamingPass(
                message: message,
                history: history,
                systemPrompt: systemPrompt,
                passImages: passImages,
                turnHistoryIndex: turnHistoryIndex,
                currentPass: currentPass,
                reconnectRetries: reconnectRetries,
                cacheMissRetries: cacheMissRetries + 1,
                passRequestId: requestId,
                linkLostAt: linkLostAt,
              );
            }());
            return;
          }

          // Retryability is a property of the failure, not of the sentence
          // describing it. The server sends the SAME user-facing text
          // ("AI service temporarily unavailable. Please try again.") for a
          // transient upstream stall and for a flat rejection, and tags them
          // apart with `code`. Sniffing the text got that wrong in both
          // directions: it treated every one of those as terminal, so a turn
          // that had already run five tool calls died outright.
          //
          // The keyword pass survives only as a fallback for errors raised
          // somewhere that does not (yet) attach a code.
          final normalizedError = errorMessage.toLowerCase();
          final bool isReconnectable;
          if (errorMessage == '__PAYMENT_REQUIRED__') {
            isReconnectable = false;
          } else if (code != null) {
            isReconnectable = StreamErrorCodes.retryable.contains(code);
          } else {
            isReconnectable =
                normalizedError.contains('connection') ||
                normalizedError.contains('websocket') ||
                normalizedError.contains('socket') ||
                normalizedError.contains('timed out') ||
                normalizedError.contains('server may be overloaded') ||
                normalizedError.contains('no response received');
          }
          // A retry of this pass re-sends the whole task. That is right when
          // the host never got it, and ruinous when it did: on 2026-09-13 one
          // question ran three times at once on the host (05:12:00, 05:13:01,
          // 05:14:04) because a stream error kept re-sending a task the host
          // had never stopped working on, and every copy was a full run with a
          // 44-62k-token prompt. The ledger knows whether a run for this thread
          // is still in flight — a `heartbeat` or a `run_state` from the host
          // is what keeps that true — so ask it before paying twice. The host
          // refuses the duplicate as well, but the answer belongs on the run
          // that is already going, and not re-sending is how it stays there.
          final bool hostStillWorking = AgentsRunLedger.instance.isRunning(
            chatId,
          );
          // A lost link (no DNS in a train tunnel, a socket that died) is
          // not a failed turn. The server keeps the request running after
          // its socket went away and answers a re-send of the same
          // `client_request_id` from that run, so the turn waits for the
          // network as long as [kLinkLossBudget] and then picks up where it
          // was. Three quick tries over ~5 s gave up long before a train
          // left the tunnel, and wrote the socket error in as the answer.
          //
          // Except a first send the server never took: after the quick tries
          // the outbox below keeps it, which also survives an app restart.
          final bool linkLost =
              code == StreamErrorCodes.connectionLost ||
              (code == null &&
                  NetworkStatusService.isNetworkError(errorMessage));
          final bool outboxCanTakeIt =
              currentPass == 0 &&
              !regenerate &&
              continuePriorText == null &&
              !ChatOrigin.isAgentsThread(chatId) &&
              !_streamingManager.serverAccepted(chatId) &&
              onSendNotAccepted != null;
          final DateTime lostAt = linkLostAt ?? DateTime.now();
          final bool keepTrying = linkLost && !outboxCanTakeIt
              ? DateTime.now().difference(lostAt) < kLinkLossBudget
              : reconnectRetries < kMaxPassReconnectRetries;
          if (isReconnectable &&
              !hostStillWorking &&
              keepTrying &&
              !_isDisposed) {
            if (linkLost) {
              // The header says "Reconnecting" until the next stream sends
              // its first frame; the stop button stays (the turn is open).
              _streamingManager.setReconnecting(chatId, true);
              onUpdateUI?.call();
            }
            unawaited(() async {
              await _updateForegroundNotification(
                title: 'Reconnecting...',
                content: 'Waiting for the connection',
              );
              // Exponential backoff: ~700ms, 1.4s, 2.8s, ... up to 8 s, with
              // ±10 % jitter so many clients that lost the same server do
              // not come back in step. The network coming back ends the wait
              // at once.
              await waitBeforeReconnect(
                reconnectBackoff(reconnectRetries),
                online: NetworkStatusService.isOnlineListenable,
              );
              if (_isDisposed || _cancelRequested) {
                _streamingManager.setReconnecting(chatId, false);
                return;
              }
              await startStreamingPass(
                message: message,
                history: history,
                systemPrompt: systemPrompt,
                passImages: passImages,
                turnHistoryIndex: turnHistoryIndex,
                currentPass: currentPass,
                reconnectRetries: reconnectRetries + 1,
                passRequestId: requestId,
                linkLostAt: linkLost ? lostAt : null,
              );
            }());
            return;
          }
          _streamingManager.setReconnecting(chatId, false);

          finalizeStaleToolState();

          // The server may still answer this turn's ids: a Retry of the
          // same message asks with them (bead chuk_chat-3e67).
          if (code != null && StreamErrorCodes.resendSameId.contains(code)) {
            ClientRequestIds.keepForRetry(chatId, turnMessageKey, requestBase);
          }

          // Never reached the server: queue it instead of failing. Only the
          // first pass of a fresh send; a regenerate or continue, or a later
          // tool pass, is not a message the outbox can replay.
          if (currentPass == 0 &&
              !regenerate &&
              continuePriorText == null &&
              !ChatOrigin.isAgentsThread(chatId) &&
              !_streamingManager.serverAccepted(chatId) &&
              (isReconnectable ||
                  NetworkStatusService.isNetworkError(errorMessage)) &&
              onSendNotAccepted != null &&
              await onSendNotAccepted!(chatId, placeholderIndex)) {
            _markStreamFinalized();
            _isStreaming = false;
            _isSending = false;
            onUpdateUI?.call();
            unawaited(_releaseForegroundKeepAlive());
            return;
          }

          if (errorMessage == '__PAYMENT_REQUIRED__') {
            final paymentMessage =
                'You have used all free messages. Please subscribe to continue chatting.';
            if (onMessageFinalize != null) {
              onMessageFinalize!(
                placeholderIndex,
                paymentMessage,
                '',
                chatId,
                null,
              );
            }
            if (onBackgroundUpdate != null) {
              onBackgroundUpdate!(chatId, placeholderIndex, paymentMessage, '');
            }
            _markStreamFinalized();
            _isStreaming = false;
            _isSending = false;
            onUpdateUI?.call();
            onPaymentRequired?.call();
            unawaited(_releaseForegroundKeepAlive());
            return;
          }

          // Keep whatever this turn already produced. Finalizing with the bare
          // error string overwrote the message body, so a turn that had run
          // five tool calls and streamed half an answer was reduced to one
          // sentence — the work was gone and there was nothing to continue
          // from. The error is appended as a trailing note instead.
          //
          // The text of the pass that was cut off (idle timeout, stream closed
          // without `done`, upstream broke) is kept too: it used to be saved
          // as a complete answer, and now it stands above the error instead.
          final salvaged = mergeAccumulatedWithFinal(
            accumulated: accumulatedText.toString(),
            finalText: stripToolCallBlocksForDisplay(interruptedPartial),
          );
          // The reader gets one plain sentence, drawn as an error card under
          // what the turn did write. The raw text ("WebSocket connection
          // failed: SocketException ...") read like the answer itself. An
          // Agents thread draws a failed turn as its own one-line row, so it
          // keeps the plain sentence without the card markup.
          final String friendly = userFacingStreamError(
            errorMessage,
            code: code,
            messageIsUserFacing: ChatOrigin.isAgentsThread(chatId),
          );
          final String errorNote = ChatOrigin.isAgentsThread(chatId)
              ? friendly
              : turnErrorNote(friendly);
          // A retry starts from the stored body, which already ends on
          // this note: keep it once.
          final String keptText = withoutTurnNote(salvaged, errorNote);
          final finalizedText = keptText.isEmpty
              ? errorNote
              : '$keptText\n\n$errorNote';

          // In content-block mode the bubble hides the flat text, so the cut
          // pass and the error need their own block (earlier passes are
          // already in [contentBlocks]). Same order as the success path:
          // blocks first, then finalize.
          final withNote = RoundContentBlockService.withInterruptionNote(
            contentBlocks,
            interruptedText: stripToolCallBlocksForDisplay(interruptedPartial),
            errorNote: errorNote,
          );
          if (withNote != null) {
            contentBlocks
              ..clear()
              ..addAll(withNote);
            onContentBlocksUpdate?.call(
              placeholderIndex,
              encodeBlocks(),
              chatId,
            );
          }

          if (onMessageFinalize != null) {
            onMessageFinalize!(
              placeholderIndex,
              finalizedText,
              '',
              chatId,
              null,
            );
          }
          // An Agents thread never pops a toast for a dropped link: the
          // app redials and re-sends on its own, and the thread says so.
          // No toast on top: the card in the answer already says it, and a
          // toast with the raw socket error said it a second time, worse.

          // Mark the turn continuable. Previously `interrupted` was set only
          // on user cancel / teardown, so after an error the Continue button
          // never appeared — the one affordance that could have rescued the
          // turn was hidden exactly when it was needed. This runs AFTER
          // onMessageFinalize, which clears the status.
          //
          // Except for a transport drop. The run lives in the host process,
          // not in this socket: a reconnect re-attaches to it and the replay
          // brings the content back by itself. Marking it `interrupted` puts
          // a "Continue generation" button on a turn that is still being
          // written, and one host restart left three of them stacked in a
          // single thread. A run the host itself reported as dead keeps the
          // button — that one really is over and really can be continued.
          final bool transportDrop = code == StreamErrorCodes.connectionLost;
          // An answer the server billed but cannot restore has nothing to
          // continue from; the notice asks for a new send instead.
          final bool unrestorable =
              code == StreamErrorCodes.duplicateUnavailable;
          if (!transportDrop && !unrestorable) {
            onStreamInterrupted?.call(chatId, placeholderIndex);
          }
          onTurnError?.call(chatId, placeholderIndex, errorMessage, code);
          // In the background the reader learns the turn is over, and that it
          // ended without an answer ("… stopped"), not "done".
          _endTurn(notify: true, stopped: true);

          _markStreamFinalized();
          _isStreaming = false;
          _isSending = false;
          onUpdateUI?.call();
          unawaited(_releaseForegroundKeepAlive());
        },
      );

      // Snapshot the full message list (with placeholder already appended
      // by the caller) into the StreamingManager on the FIRST pass only.
      // This is the authoritative recovery source if the user switches
      // chats before the periodic cache flush lands the placeholder.
      // The buffer overlay in getBackgroundMessages applies live tokens
      // on top of this snapshot.
      //
      // Critical: use `capturedMessagesSnapshot`, NOT the live `messages`
      // reference. By the time pass N>0 runs, the widget may have cleared
      // its _messages list because the user switched chats — using the
      // live ref would snapshot the WRONG chat's content into our chat's
      // recovery slot. Guarding on `currentPass == 0` keeps the snapshot
      // pinned to the placeholder layout that was set up at send start.
      if (currentPass == 0) {
        _streamingManager.setBackgroundMessages(
          chatId,
          capturedMessagesSnapshot,
        );
      }
    }

    try {
      await startStreamingPass(
        message: toolSession.firstPassMessage,
        history: apiHistory,
        systemPrompt: initialSystemPrompt,
        passImages: images,
      );
    } catch (error, stack) {
      if (_isDisposed) return;
      logUserError(error, stack, 'start stream');
      if (!regenerate &&
          continuePriorText == null &&
          !ChatOrigin.isAgentsThread(activeChatId) &&
          NetworkStatusService.isNetworkError(error) &&
          onSendNotAccepted != null &&
          await onSendNotAccepted!(activeChatId, placeholderIndex)) {
        finalizeStaleToolState();
        _markStreamFinalized();
        _isStreaming = false;
        _isSending = false;
        onUpdateUI?.call();
        await _releaseForegroundKeepAlive();
        return;
      }
      final String why = describeUserError(null, classifyError(error));
      final String failureMessage = _failedTurnText(
        chatId,
        'The question was not sent. $why Tap Retry to ask again.',
      );
      if (onMessageFinalize != null) {
        onMessageFinalize!(placeholderIndex, failureMessage, '', chatId, null);
      }
      onTurnError?.call(chatId, placeholderIndex, '$error', null);
      onShowSnackBar?.call('The question was not sent. $why');

      finalizeStaleToolState();
      _markStreamFinalized();
      _isStreaming = false;
      _isSending = false;
      onUpdateUI?.call();
      await _releaseForegroundKeepAlive();
    }
  }

  /// A failed turn's text: [sentence] as an error card, or the plain row an
  /// Agents thread draws for a failed turn.
  static String _failedTurnText(String chatId, String sentence) =>
      ChatOrigin.isAgentsThread(chatId) ? sentence : turnErrorNote(sentence);

  /// Ends the placeholder of a send that never started. Only the fresh
  /// "Thinking..." row of a new question is touched: a continuation's row
  /// holds the answer it continues and stays as it is.
  void _failPlaceholderBeforeStart(
    List<Map<String, String>> messages, {
    required String chatId,
    required int placeholderIndex,
    required String sentence,
    required bool continuation,
  }) {
    if (continuation ||
        placeholderIndex < 0 ||
        placeholderIndex >= messages.length ||
        messages[placeholderIndex]['sender'] != 'ai' ||
        messages[placeholderIndex]['text'] != 'Thinking...') {
      return;
    }
    onMessageFinalize?.call(
      placeholderIndex,
      _failedTurnText(chatId, sentence),
      '',
      chatId,
      null,
    );
    onTurnError?.call(chatId, placeholderIndex, sentence, null);
  }

  /// Cancel active stream
  Future<void> cancelStream(String? chatId) async {
    if (chatId != null && (_isStreaming || _isSending)) {
      if (kDebugMode) {
        debugPrint('Cancelling stream for chat $chatId...');
      }
      // The user asked for this one — the composer's stop target is the only
      // caller that is not a teardown. It is declared provisionally, because
      // the chat screen's `dispose()` calls this too and then disposes this
      // handler in the same synchronous block; [dispose] withdraws it there.
      // The transport sends the `stop` frame on this intent and on nothing
      // else: a cancelled subscription is not a stop (bead cowork-gnr8).
      WebSocketChatService.declareStopIntent(chatId);
      _stopIntentChatId = chatId;
      _cancelRequested = true;
      await _streamingManager.cancelStream(chatId);

      // Mark the placeholder message as interrupted so the UI surfaces the
      // "Continue generation" affordance. Flush the pending snapshot first
      // so the partial body is on disk before we hand off.
      _flushSnapshot(forceImmediate: true);
      _markInterruptedIfStreaming();
      _markStreamFinalized();

      _isStreaming = false;
      _isSending = false;
      onShowSnackBar?.call('Response cancelled');
      onUpdateUI?.call();
      await _releaseForegroundKeepAlive();
    }
  }

  /// Lets go of the stream of [chatId] WITHOUT stopping its run (CHAT-80).
  /// The user sends an Agents thread a new message while its agent still
  /// works: the work goes on on the host (no stop intent is declared, so the
  /// transport sends no `stop`), and the thread's line at the bottom keeps
  /// showing it. What the bubble already shows stays; the replay after the
  /// work draws its answer.
  Future<void> detachStream(String chatId) async {
    if (!(_isStreaming || _isSending)) return;
    _cancelRequested = true;
    await _streamingManager.cancelStream(chatId);
    _flushSnapshot(forceImmediate: true);
    _markStreamFinalized();
    _isStreaming = false;
    _isSending = false;
    onUpdateUI?.call();
    await _releaseForegroundKeepAlive();
  }

  /// Images already persisted for the message being streamed, so a second
  /// pass reports the whole set rather than replacing it with its own.
  ///
  /// Keyed by chat as well as by position: a new chat reuses the same message
  /// index, and the accumulator would otherwise carry the previous chat's
  /// pictures into it.
  String? _imageTurnChatId;
  int? _imageTurnIndex;
  final List<String> _turnImagePaths = <String>[];
  final List<Map<String, dynamic>> _turnImageMetas = <Map<String, dynamic>>[];

  /// Download tool-generated images, encrypt, and persist to Supabase storage.
  Future<void> _processToolImages(
    List<ToolCall> toolCalls,
    int index,
    String chatId,
  ) async {
    if (toolCalls.isEmpty || _isDisposed) return;

    final hasImages = toolCalls.any(
      (c) =>
          c.result != null &&
          (c.result!.startsWith('IMAGE:') ||
              c.result!.startsWith('IMAGE_DATA:')),
    );
    if (!hasImages) return;

    try {
      final imageResult = await ToolImageResultService.processToolCalls(
        toolCalls,
      );

      if (imageResult.imagePaths.isEmpty || _isDisposed) return;

      if (_imageTurnIndex != index || _imageTurnChatId != chatId) {
        _imageTurnIndex = index;
        _imageTurnChatId = chatId;
        _turnImagePaths.clear();
        _turnImageMetas.clear();
      }
      for (int i = 0; i < imageResult.imagePaths.length; i++) {
        final String path = imageResult.imagePaths[i];
        if (_turnImagePaths.contains(path)) continue;
        _turnImagePaths.add(path);
        _turnImageMetas.add(
          i < imageResult.imageMetas.length
              ? imageResult.imageMetas[i]
              : <String, dynamic>{'source': 'generated'},
        );
      }

      final updatedToolCallsJson = jsonEncode(
        imageResult.toolCalls.map((c) => c.toJson()).toList(),
      );
      final imageMetasJson = jsonEncode(_turnImageMetas);

      onToolImagesProcessed?.call(
        index,
        List<String>.from(_turnImagePaths),
        imageMetasJson,
        imageResult.imageCostEur,
        imageResult.imageGeneratedAt,
        updatedToolCallsJson,
        chatId,
      );
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to process tool images: $error');
      }
    }
  }

  Future<void> _acquireForegroundKeepAlive() async {
    if (_hasForegroundKeepAliveLock || _isDisposed) {
      return;
    }

    try {
      await StreamingForegroundService.acquireKeepAliveLock(
        title: 'Generating response...',
        content: 'AI is working',
        startIfNeeded: _streamingManager.isAppInBackground,
      );
      _hasForegroundKeepAliveLock = true;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to acquire foreground keep-alive lock: $error');
      }
    }
  }

  Future<void> _releaseForegroundKeepAlive() async {
    if (!_hasForegroundKeepAliveLock) {
      return;
    }

    _hasForegroundKeepAliveLock = false;
    try {
      await StreamingForegroundService.releaseKeepAliveLock();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to release foreground keep-alive lock: $error');
      }
    }
  }

  Future<void> _updateForegroundNotification({
    required String title,
    required String content,
  }) async {
    if (!_hasForegroundKeepAliveLock || _isDisposed) {
      return;
    }

    try {
      await StreamingForegroundService.updateNotification(
        title: title,
        content: content,
      );
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to update foreground notification: $error');
      }
    }
  }

  /// Reset state (use when stuck in invalid state)
  void resetState() {
    // If we're forcibly resetting while a stream is active, treat it as an
    // interruption — the assistant body on disk is partial.
    if (_isStreaming && !_streamFinalized) {
      _flushSnapshot(forceImmediate: true);
      _markInterruptedIfStreaming();
      _markStreamFinalized();
    }
    _isStreaming = false;
    _isSending = false;
    onUpdateUI?.call();
    unawaited(_releaseForegroundKeepAlive());
  }

  /// Check if a specific chat is streaming
  bool isChatStreaming(String chatId) {
    // The turn, not the current pass: between two passes (a tool running, a
    // dropped link being redialled) no stream is open, and reading only the
    // stream flipped the stop button to send and back on every pass.
    return _streamingManager.isStreaming(chatId) ||
        (_isStreaming && _turnChatId == chatId);
  }

  /// Get buffered content for a streaming chat
  String? getBufferedContent(String chatId) {
    return _streamingManager.getBufferedContent(chatId);
  }

  /// Get buffered reasoning for a streaming chat
  String? getBufferedReasoning(String chatId) {
    return _streamingManager.getBufferedReasoning(chatId);
  }

  /// Get the streaming message index for a chat
  int? getStreamingMessageIndex(String chatId) {
    return _streamingManager.getStreamingMessageIndex(chatId);
  }

  /// Check if a chat has a completed stream with buffered content
  bool hasCompletedStream(String chatId) {
    return _streamingManager.hasCompletedStream(chatId);
  }

  /// Remove a completed stream entry after its content has been consumed
  void consumeCompletedStream(String chatId) {
    _streamingManager.consumeCompletedStream(chatId);
  }

  /// Store background messages for a streaming chat when user switches away
  void setBackgroundMessages(
    String chatId,
    List<Map<String, dynamic>> messages,
  ) {
    _streamingManager.setBackgroundMessages(chatId, messages);
  }

  /// Get the most recent background snapshot for a chat, with the live buffer
  /// applied. Returns null if no snapshot was ever taken for this chat.
  /// Survives the active→completed transition so the switch-back path can
  /// recover final content after a stream finishes while the user was away.
  List<Map<String, dynamic>>? getBackgroundMessages(String chatId) {
    return _streamingManager.getBackgroundMessages(chatId);
  }

  /// Whether a background snapshot exists for this chat.
  bool hasBackgroundMessages(String chatId) {
    return _streamingManager.hasBackgroundMessages(chatId);
  }

  /// Delegates to [ChatHistoryBuilder] — see that file for why this must not
  /// be reimplemented per platform.
  Future<List<Map<String, dynamic>>> _buildApiHistory(
    List<Map<String, String>> messages,
    String pendingUserText, {
    bool includeRecentImages = true,
    bool includeAllImages = false,
    bool includeReasoning = false,
    bool includeToolResults = true,
  }) => ChatHistoryBuilder.build(
    messages: messages,
    pendingUserText: pendingUserText,
    includeRecentImages: includeRecentImages,
    includeAllImages: includeAllImages,
    includeReasoning: includeReasoning,
    includeToolResults: includeToolResults,
  );

  /// Get session safely with network error handling
  Future<dynamic> getSessionSafely() async {
    try {
      final session =
          await SupabaseService.refreshSession() ??
          SupabaseService.auth.currentSession;

      if (session == null) {
        // Check if we're offline before logging out
        final bool isOnline =
            await NetworkStatusService.hasInternetConnection();
        if (!isOnline) {
          onShowSnackBar?.call('Cannot connect. Please check your network.');
          return null;
        }

        // Online but no session = genuinely expired
        onShowSnackBar?.call('Session expired. Please sign in again.');
        return null;
      }

      return session;
    } catch (error) {
      // Check if this is a network error
      if (NetworkStatusService.isNetworkError(error)) {
        if (kDebugMode) {
          debugPrint('Network error during session refresh: $error');
        }
        onShowSnackBar?.call('There is no internet connection.');
        return null;
      }

      // Not a network error, likely auth issue
      if (kDebugMode) {
        debugPrint('Auth error during session refresh: $error');
      }
      onShowSnackBar?.call('Authentication error. Please sign in again.');
      return null;
    }
  }

  /// Mark the active stream as cleanly finished (a final-answer event ran).
  /// Tears down the periodic snapshot timer and stops any later cancel/
  /// dispose paths from raising a spurious "interrupted" flag.
  void _markStreamFinalized() {
    _streamFinalized = true;
    _clearSnapshot();
    _endTurn();
  }

  // --- Periodic snapshot persistence ----------------------------------------
  //
  // Streaming tokens are accumulated in [_currentSnapshot]. Every
  // [_snapshotInterval] (or immediately on lifecycle-pause / dispose) we
  // re-emit the snapshot through [onBackgroundUpdate] so the chat row on
  // disk always carries the most recent partial text. Without this the
  // assistant body persisted to SQLite trails the in-memory state by up to
  // a full streaming pass — long enough to lose minutes of streamed text if
  // the OS suspends the app between rounds.
  void _recordSnapshot({
    required String chatId,
    required int index,
    required String content,
    required String reasoning,
    String? contentBlocksJson,
  }) {
    if (_isDisposed || _streamFinalized) return;
    _currentSnapshot = _StreamingSnapshot(
      chatId: chatId,
      index: index,
      content: content,
      reasoning: reasoning,
      contentBlocksJson:
          contentBlocksJson ?? _currentSnapshot?.contentBlocksJson,
    );
    _snapshotTimer ??= Timer.periodic(_snapshotInterval, (_) {
      _flushSnapshot();
    });
  }

  void _flushSnapshot({bool forceImmediate = false}) {
    final snap = _currentSnapshot;
    if (snap == null) return;
    if (_streamFinalized) {
      _clearSnapshot();
      return;
    }
    try {
      // Primary path: a dedicated tick callback the host wires directly to
      // the persistence layer so it fires regardless of whether the chat is
      // foregrounded. Without this the foreground chat would only persist
      // on round boundaries and lose the trailing tokens on suspend.
      onStreamTick?.call(
        snap.chatId,
        snap.index,
        snap.content,
        snap.reasoning,
        snap.contentBlocksJson,
        forceImmediate,
      );
      // Background path still fires so the existing background-debounce
      // logic can coalesce snapshot writes for chats the user isn't on.
      onBackgroundUpdate?.call(
        snap.chatId,
        snap.index,
        snap.content,
        snap.reasoning,
      );
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[StreamingHandler] snapshot flush failed: $error');
      }
    }
  }

  void _clearSnapshot() {
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    _currentSnapshot = null;
  }

  /// Called by the lifecycle service when the app moves to background.
  /// Forces the most recent streamed snapshot to disk before the OS gets
  /// a chance to suspend us — otherwise the trailing tokens would be lost.
  void _handleAppPaused() {
    if (_isDisposed) return;
    if (!_isStreaming) return;
    _flushSnapshot(forceImmediate: true);
  }

  void _markInterruptedIfStreaming() {
    if (_streamFinalized) return;
    final snap = _currentSnapshot;
    if (snap == null) return;
    try {
      onStreamInterrupted?.call(snap.chatId, snap.index);
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          '[StreamingHandler] onStreamInterrupted callback failed: $error',
        );
      }
    }
  }

  /// Dispose resources
  void dispose() {
    _isDisposed = true;
    // The chat screen cancels its stream and disposes this handler in one
    // synchronous block when the page goes away (a thread switch, a rebuild of
    // the subtree, a route pop). That cancel is NOT the user pressing stop, so
    // the intent declared a moment ago in [cancelStream] is taken back before
    // the transport can act on it. The run stays alive on the host.
    WebSocketChatService.withdrawStopIntent(_stopIntentChatId);
    // Best-effort: flush in-flight snapshot before tearing down so we don't
    // lose the tail of an actively streaming response.
    if (_isStreaming && !_streamFinalized) {
      _flushSnapshot(forceImmediate: true);
      _markInterruptedIfStreaming();
    }
    _clearSnapshot();
    _endTurn();
    AppLifecycleService.instance.removeOnPauseCallback(_handleAppPaused);
    _activeToolLoopFuture = null;
    unawaited(_releaseForegroundKeepAlive());
    // StreamingManager is global, don't dispose it
  }
}

class _StreamingSnapshot {
  _StreamingSnapshot({
    required this.chatId,
    required this.index,
    required this.content,
    required this.reasoning,
    this.contentBlocksJson,
  });

  final String chatId;
  final int index;
  final String content;
  final String reasoning;
  final String? contentBlocksJson;
}
