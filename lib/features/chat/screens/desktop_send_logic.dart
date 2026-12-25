// ignore_for_file: invalid_use_of_protected_member

part of 'chat_ui_desktop.dart';

extension DesktopSendLogic on ChukChatUIDesktopState {
  Future<void> _submitEditedMessage(
    int index,
    String newText, {
    bool removeFollowingAssistant = true,
    bool clearMessagesBelow = false,
    List<AttachedFile>? attachedFilesOverride,
    bool isRegenerate = false,
    bool applyDictation = false,
  }) async {
    if (!isValidMessageIndex(index)) return;
    final String trimmedText = newText.trim();
    final bool hasOverrideAttachments =
        attachedFilesOverride != null && attachedFilesOverride.isNotEmpty;
    if (trimmedText.isEmpty && !hasOverrideAttachments) {
      showSnackBar('Message cannot be empty.');
      return;
    }
    if (_isStreaming) {
      showSnackBar('Please wait for the current response to finish.');
      return;
    }
    if (commonIsSending) {
      showSnackBar('Please wait for the current send to finish.');
      return;
    }

    if (activeChatId == null && widget.selectedChatId != null) {
      activeChatId = widget.selectedChatId;
    }
    if (activeChatId == null) {
      showSnackBar('Cannot resend message without an active chat.');
      return;
    }

    // Keep builtin tools (artifact_manager, typst_compile) pointing at this
    // chat even if widget.selectedChatId is transiently null during the
    // async resend flow. Without this, the tool handler sees no active
    // chat and aborts with "No active chat. Start or select a chat first."
    ChatStorageService.activeMessageChatId = activeChatId;
    ChatStorageService.selectedChatId ??= activeChatId;

    final int sendOperationId = _beginSendOperation();

    try {
      // Store the edited message
      setState(() {
        // Past every guard: the edit goes through. Voice keys first, they
        // compare against the old text.
        if (applyDictation) {
          DictationTracker.instance.applyToEdit(messages[index], trimmedText);
        }
        messages[index]['text'] = trimmedText;
        messageActionsHandler.cancelEdit();
      });

      // Answer-version pager: on a regenerate, archive the answer we are about
      // to discard so the fresh answer can be appended as a new variant. Must
      // run BEFORE the tail is removed below. Not a regenerate (a real prompt
      // edit is a new question) → clear any stale seed so nothing folds.
      final List<Map<String, dynamic>>? regenVariantSeed = isRegenerate
          ? captureRegenSeed(index)
          : null;

      final discarded = DiscardedTurns.cut(
        messages,
        index,
        clearMessagesBelow: clearMessagesBelow,
        removeFollowingAssistant: removeFollowingAssistant,
      );
      // Reflect the (possibly reduced) attachment set chosen during editing so
      // the saved bubble, the resend payload (images/attachedFilesJson are read
      // back below), and any future edit all match what the user kept. Must run
      // before the image/attached-file reconstruction further down.
      if (attachedFilesOverride != null) {
        ChatUiHelpers.writeAttachmentsToMessage(
          messages[index],
          attachedFilesOverride,
        );
      }

      final target = EditTarget(activeChatId, index, messages);
      if (discarded.needsRollback) {
        await rollbackEdit(target, discarded);
        if (!mounted || !target.stillCurrent(activeChatId, messages)) return;
      }

      unawaited(persistChat(commit: false));

      // Prepare to send the edited message
      final String originalUserInput = trimmedText;
      String messageForSend = originalUserInput;
      late int placeholderIndex;

      // Always use the currently selected model and provider for resend
      // This allows users to switch models and resend with the new selection
      final String modelIdToUse = selectedModelId;
      final String? providerToUse = selectedProviderSlug;

      // Update the user message with the new model/provider
      messages[index]['modelId'] = modelIdToUse;
      messages[index]['provider'] = providerToUse ?? '';

      final imagesJson = messages[index]['images'];
      final imagesForResend = imagesJson == null || imagesJson.isEmpty
          ? null
          : await _resendImages(imagesJson);
      // Decrypting an image also yields to chat navigation.
      if (!mounted || !target.stillCurrent(activeChatId, messages)) return;

      // Reconstruct attached files from stored JSON for resend.
      final attachedFilesForResend = reconstructAttachedFilesForResend(index);
      if (attachedFilesForResend.isNotEmpty) {
        final resendUserQuery = ChatUiHelpers.extractResendUserQuery(
          originalUserInput,
          attachedFilesForResend,
        );
        messageForSend = ChatUiHelpers.buildResendUserPrompt(
          resendUserQuery,
          attachedFilesForResend,
        );
      }

      // Stamp the new assistant turn with a stable messageId so any
      // artifact versions it produces (create / rewrite / inline tag) are
      // tied to this turn for future regenerate rollbacks.
      final String assistantMessageId = _uuid.v4();
      ArtifactStorageService.currentMessageId = assistantMessageId;
      // Arm the variant fold for this turn (keyed by the new messageId), or
      // clear it when this is not a regenerate.
      armVariantSeed(regenVariantSeed, assistantMessageId);
      setState(() {
        commonIsSending = true;
        messages.add({
          'sender': 'ai',
          'text': 'Thinking...',
          'reasoning': '',
          'modelId': modelIdToUse,
          'provider': providerToUse ?? '',
          'messageId': assistantMessageId,
          'sentAt': DateTime.now().toIso8601String(),
          // The turn's clock starts here — at the request, not at the first
          // token. The wait before the first token is the one the reader
          // feels most, and it used to be counted as nothing.
          'startedAt': DateTime.now().toIso8601String(),
        });
        placeholderIndex = messages.length - 1;
      });

      // Keep the original question and chat even if the screen switches
      // while refreshing auth, building history or compacting it.
      final turn = DesktopTurn(
        kind: isRegenerate ? DesktopTurnKind.regenerate : DesktopTurnKind.edit,
        chatId: activeChatId!,
        user: messages[index],
        history: messages.take(index),
        input: '', // The edited question is sent separately.
      );
      final workspace = _resolveWorkspaceForCurrentChat();
      final workspaceId = selectedWorkspaceId;
      scrollChatToBottom(force: true);

      final session =
          await SupabaseService.refreshSession() ??
          SupabaseService.auth.currentSession;
      if (session == null) {
        const message = 'Session expired. Please sign in again.';
        if (mounted && activeChatId == turn.chatId) {
          AppNotifications.show(
            context,
            message,
            duration: Duration(seconds: 2),
          );
        }
        _endTurnWithError(turn.chatId, placeholderIndex, message);
        return;
      }

      final accessToken = session.accessToken;
      if (accessToken.isEmpty) {
        _endTurnWithError(
          turn.chatId,
          placeholderIndex,
          'Authentication failed. Please sign in again.',
        );
        return;
      }

      if (_isSendOperationCancelled(sendOperationId)) return;
      final systemPrompt = await resolveTurnPrompt(
        chatId: turn.chatId,
        workspaceId: workspaceId,
        overridePrompt: workspace != null && workspace.hasCustomPrompt
            ? workspace.customSystemPrompt
            : null,
        cachedPrompt: this.systemPrompt,
        onLoaded: (value) => this.systemPrompt = value,
      );
      if (_isSendOperationCancelled(sendOperationId)) return;
      final conversationHistory = await _buildDesktopHistory(
        turn.rows,
        turn.input,
      );
      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      // Same budget the normal send path uses. Hardcoding 4096 here overshot
      // any model with a lower completion cap (provider 400) and ignored how
      // much of the window the history had already eaten.
      final resendBudget = MessageCompositionService.resolveResponseTokenBudget(
        selectedModelId: modelIdToUse,
        apiHistory: conversationHistory,
        aiPromptContent: messageForSend,
        systemPrompt: systemPrompt,
      );
      if (resendBudget.error != null) {
        showSnackBar(resendBudget.error!);
        return;
      }

      await _runDesktopTurn(
        turn: turn,
        sendOperationId: sendOperationId,
        placeholderIndex: placeholderIndex,
        modelIdForSend: modelIdToUse,
        workspace: workspace,
        apiHistory: conversationHistory,
        prepared: MessageCompositionResult(
          isValid: true,
          displayMessageText: trimmedText,
          providerSlug: providerToUse,
          accessToken: accessToken,
          aiPromptContent: messageForSend,
          effectiveSystemPrompt: systemPrompt,
          images: imagesForResend,
          maxResponseTokens: resendBudget.maxResponseTokens ?? 512,
        ),
      );
    } finally {
      _clearSendOperation(sendOperationId);
    }
  }

  Future<List<String>?> _resendImages(String json) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      return null;
    }
    if (decoded is! List) return null;
    final images = <String>[];
    for (final image in decoded.whereType<String>()) {
      if (image.endsWith('.enc') && image.contains('/')) {
        // Recheck access to the encrypted file on every resend.
        try {
          final bytes = await ImageStorageService.downloadAndDecryptImage(
            image,
          );
          final mime = ChatUiHelpers.detectImageMimeType(bytes);
          images.add('data:$mime;base64,${base64Encode(bytes)}');
        } catch (_) {
          // A missing file should not discard the other attachments.
          if (kDebugMode) debugPrint('Could not load a resend image');
        }
      } else if (image.startsWith('data:image')) {
        images.add(image);
      }
    }
    return images;
  }

  int _beginSendOperation() {
    final operationId = ++_sendOperationCounter;
    _activeSendOperationId = operationId;
    _cancelledSendOperationId = null;
    return operationId;
  }

  bool _isSendOperationCancelled(int operationId) =>
      _cancelledSendOperationId == operationId;

  void _clearSendOperation(int operationId) {
    if (_activeSendOperationId == operationId) {
      _activeSendOperationId = null;
    }
    if (_cancelledSendOperationId == operationId) {
      _cancelledSendOperationId = null;
    }
  }

  void _markLastAssistantMessageCancelled() {
    if (messages.isEmpty) {
      return;
    }
    final lastMessage = messages.last;
    if (lastMessage['sender'] != 'ai' && lastMessage['sender'] != 'assistant') {
      return;
    }
    // A voice task whose answer the reader stopped: report it as failed.
    voiceBinding?.failTurn(activeChatId, messages.length - 1);

    markAnswerCancelled(messages);
  }

  void _cancelPendingSendOperation() {
    final operationId = _activeSendOperationId;
    if (operationId != null) {
      _cancelledSendOperationId = operationId;
    }

    _autoSaveTimer?.cancel();

    if (ChatStorageService.isMessageOperationInProgress) {
      ChatStorageService.isMessageOperationInProgress = false;
    }

    if (mounted) {
      setState(() {
        commonIsSending = false;
        _markLastAssistantMessageCancelled();
      });
    } else {
      commonIsSending = false;
      _markLastAssistantMessageCancelled();
    }

    if (activeChatId != null) {
      _persistChatWithId(activeChatId!);
    } else {
      unawaited(persistChat());
    }

    showSnackBar('Response cancelled');
  }

  /// Lets go of the running work's stream without stopping it, so a new
  /// message can stream its own reply (CHAT-80). No stop intent is declared:
  /// the work goes on on the host and shows in the thread's bottom line; its
  /// answer comes with the replay when it ends. An empty bubble is dropped.
  Future<void> _detachForSideSend() async {
    final String? id = activeChatId;
    if (id == null) return;
    await _streamingManager.cancelStream(id);
    _activeSendOperationId = null;
    AgentsChatTransport.markSideSend(id);
    if (!mounted) return;
    setState(() {
      commonIsSending = false;
      if (messages.isNotEmpty) {
        final Map<String, String> last = messages.last;
        if ((last['sender'] ?? 'ai') != 'user' &&
            (last['text'] ?? '').trim().isEmpty) {
          messages.removeLast();
        }
      }
    });
  }

  Future<void> _cancelStream() async {
    if (activeChatId != null && _isStreaming) {
      if (kDebugMode) {
        debugPrint('Cancelling stream for chat $activeChatId...');
      }
      // The user pressed Stop. The transport sends the `stop` frame on this
      // declared intent only — a subscription that is merely cancelled (a page
      // teardown, a reconnect, the next stream replacing this one) must leave
      // the host's run alone (bead cowork-gnr8).
      WebSocketChatService.declareStopIntent(activeChatId!);
      await _streamingManager.cancelStream(activeChatId!);

      if (!mounted) return;

      setState(() {
        commonIsSending = false;
        _markLastAssistantMessageCancelled();
      });

      unawaited(persistChat());
      showSnackBar('Response cancelled');
    }
  }

  /// Cancel any ongoing operation (streaming or sending)
  Future<void> _cancelCurrentOperation() async {
    // An explicit stop does not send the queue on its own: the waiting
    // messages go back into the composer, where the reader can send, edit or
    // drop them. Nothing typed is lost.
    _escapeStop.reset();
    cancelPendingMessage(focus: true);

    if (_isStreaming) {
      // Stream is active - cancel via existing method
      await _cancelStream();
    } else if (commonIsSending) {
      // Request cancellation for in-flight send setup.
      _cancelPendingSendOperation();
    }
  }

  /// True when a send / tool-loop turn is still in flight for [chatId], even
  /// if no stream is momentarily active (e.g. between two tool-loop passes).
  /// Backed by the per-chat ChatRuntime so the answer keeps a home after the
  /// user switches away from the chat.
  bool _isSendingForChat(String chatId) =>
      ChatRuntimeRegistry.instance.lookup(chatId)?.isSending.value ?? false;

  /// Persist a background (switched-away) turn's assistant message for
  /// [chatId] straight to storage, decoupled from the visible chat.
  ///
  /// The turn's logic keeps running after the user leaves the chat; this is
  /// where its result lands. It sources the message list from the live
  /// StreamingManager snapshot and, when that snapshot is missing (e.g. the
  /// user switched during a tool-loop pass boundary before a snapshot was
  /// taken), rebuilds from the stored chat so a finished turn is never
  /// silently dropped — the root cause behind "answer missing / half" on
  /// desktop.
  ///
  /// [commit] false for a tool-round checkpoint: saved on this device only.
  /// The turn's final call writes the chat to the cloud.
  void _persistBackgroundAssistant(
    String chatId,
    int placeholderIndex,
    Map<String, String?> updates, {
    bool foldVariant = false,
    bool commit = true,
  }) {
    final String? voiceText = updates['text'];
    if (commit && voiceText != null) {
      voiceBinding?.completeTurn(chatId, placeholderIndex, voiceText);
    }
    List<Map<String, dynamic>>? snapshot = _streamingManager
        .getBackgroundMessages(chatId);
    final bool fromSnapshot = snapshot != null;

    // Fallback: no live snapshot for this turn. Rebuild the list from the
    // persisted chat so the finished answer still lands instead of vanishing.
    if (snapshot == null) {
      final stored = ChatStorageService.getChatById(chatId);
      if (stored != null && stored.messages.isNotEmpty) {
        snapshot = stored.messages
            .map(
              (m) =>
                  Map<String, dynamic>.from(ChatUiHelpers.messageToRawMap(m)),
            )
            .toList();
      }
    }
    if (snapshot == null || snapshot.isEmpty) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ [Desktop-BG] dropped background turn for $chatId: '
          'no snapshot and no stored chat',
        );
      }
      return;
    }

    // Resolve the assistant slot for this turn. In snapshot mode the index is
    // authoritative. In the storage-rebuild path the turn's assistant message
    // is always the tail — never overwrite a middle / earlier message.
    final List<Map<String, dynamic>> target = snapshot;
    int idx;
    if (fromSnapshot &&
        placeholderIndex >= 0 &&
        placeholderIndex < target.length) {
      idx = placeholderIndex;
    } else {
      final int last = target.length - 1;
      final String? lastSender = last >= 0
          ? target[last]['sender']?.toString()
          : null;
      if (lastSender == 'ai' || lastSender == 'assistant') {
        idx = last;
      } else {
        target.add(<String, dynamic>{'sender': 'ai', 'text': ''});
        idx = target.length - 1;
      }
    }

    updates.forEach((key, value) {
      if (value != null) target[idx][key] = value;
    });

    if (foldVariant) {
      // The visible-chat seed was cleared when the user switched away; fold
      // from the seed stashed for this background chat (it stamps a missing
      // messageId and evicts itself only on a real fold). Copy the resulting
      // pager variants back into the dynamic-typed row.
      final bgMessage = <String, String>{
        for (final e in target[idx].entries)
          if (e.value != null) e.key: e.value.toString(),
      };
      if (foldBackgroundVariantOnto(chatId, bgMessage)) {
        target[idx]['messageId'] = bgMessage['messageId'];
        final String? bgVariants = bgMessage['variants'];
        if (bgVariants != null) {
          target[idx]['variants'] = bgVariants;
          target[idx]['activeVariant'] = bgMessage['activeVariant'];
        }
      }
    }

    // Keep the live snapshot in step (no-op when the stream entry is gone) so
    // a later tool-loop pass builds on the merged state, not a stale copy.
    if (_streamingManager.hasBackgroundMessages(chatId)) {
      _streamingManager.setBackgroundMessages(chatId, target);
    }
    _persistChatWithIdAndMessages(chatId, target, commit: commit);
  }

  /// One replay of a pass after a server `cache_miss`; after the registry
  /// is cleared no ref goes up, so a second miss cannot happen.
  static const int _kMaxCacheMissRetries = 1;

  bool _isCacheMiss(String errorMessage, String? code) =>
      code == kCacheMissErrorCode || errorMessage.contains(kCacheMissErrorCode);

  /// Show dialog when API returns 402 (free messages exhausted)
  void _showPaymentRequiredDialog() {
    if (!mounted) return;
    final theme = Theme.of(context);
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
            const Text('Free Messages Used'),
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
            Text(
              'Subscribe to get €16 in monthly AI credits for chat messages and image generation.',
              style: TextStyle(
                fontSize: 14,
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.8,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Maybe Later'),
          ),
          ElevatedButton.icon(
            icon: const AppIcon(Icons.rocket_launch, size: 18),
            // Opens the plans page only; the order button with the
            // § 312j wording ("Subscribe and pay") is on that page.
            label: Text(
              AppLocalizations.of(dialogContext)?.viewSubscription ??
                  'View subscription',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: kBorderRadiusPill),
            ),
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PricingPage()),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _sendMessage({
    int? continuationIndex,
    List<Map<String, String>>? continuationHistoryMessages,
    String? continuePriorText,
    List<ContentBlock>? continuePriorContentBlocks,
    String? modelIdOverride,
    String? providerOverride,
    // A task a voice call hands to this chat: sent as this user message,
    // with no attachments and without touching the composer. Its turn is
    // reported through [onVoiceTurnStarted] (voice/voice_turn_queue.dart).
    String? voiceText,
    VoiceTurnStarted? onVoiceTurnStarted,
    // A continuation nobody asked for (an Agents turn that goes on by
    // itself): no forced scroll, no focus, no snack bar.
    bool automatic = false,
  }) async {
    // CHAT-80: the agent still works on the last message. This one is
    // answered next to it, at once: no queue in an Agents thread.
    if (voiceText == null &&
        continuationIndex == null &&
        sendsNextToWork &&
        (_isStreaming || commonIsSending || _activeSendOperationId != null) &&
        composerController.text.trim().isNotEmpty) {
      await _detachForSideSend();
    }
    if (_activeSendOperationId != null) {
      if (!automatic) showSnackBar('Please wait');
      return;
    }
    final int sendOperationId = _beginSendOperation();
    DebugTrace.sendPressed(); // CHAT-258 debug panel: turn start
    final bool isContinuation = continuationIndex != null;
    final String modelIdForSend = modelIdOverride ?? selectedModelId;

    try {
      // SET GLOBAL LOCK IMMEDIATELY - before any async operations
      // This prevents didUpdateWidget from switching chats during the entire operation
      ChatStorageService.isMessageOperationInProgress = true;
      if (kDebugMode) {
        debugPrint('🔒 [SendMessage] GLOBAL LOCK SET');
      }

      if (_isStreaming) {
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
          if (kDebugMode) {
            debugPrint(
              '📋 [SendMessage] Queued pending message '
              '(${text.length} chars)',
            );
          }
        }
        // Do NOT release the global lock — the original streaming operation
        // is still in progress and will release it upon completion.
        return;
      }

      if (voiceText == null &&
          _fileHandler.attachedFiles.any((f) => f.isUploading)) {
        if (mounted) {
          AppNotifications.show(
            context,
            'Please wait for file uploads to finish.',
            duration: Duration(seconds: 2),
          );
        }
        ChatStorageService.isMessageOperationInProgress = false;
        if (kDebugMode) {
          debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (uploading)');
        }
        return;
      }

      // Check if a model is selected
      if (modelIdForSend.isEmpty) {
        if (mounted) {
          AppNotifications.show(
            context,
            'Please select a model first.',
            duration: Duration(seconds: 3),
          );
        }
        ChatStorageService.isMessageOperationInProgress = false;
        if (kDebugMode) {
          debugPrint(
            '🔓 [SendMessage] GLOBAL LOCK RELEASED (no model selected)',
          );
        }
        return;
      }

      // Credit/free message checks are handled server-side (API returns 402)

      // A continue sends no written request in a chuk_chat chat: the
      // request carries `x_chuk.retry` instead (turn_continuation.dart).
      final String originalUserInput = isContinuation
          ? TurnContinuation.inputFor(activeChatId)
          : (voiceText ?? composerController.text.trim());

      final apiHistory = await _buildDesktopHistory(
        isContinuation ? continuationHistoryMessages! : messages,
        originalUserInput,
      );
      final String? resolvedSystemPrompt = await _resolveSystemPromptForSend();

      final result = await MessageCompositionService.prepareMessage(
        userInput: originalUserInput,
        attachedFiles: isContinuation || voiceText != null
            ? const <AttachedFile>[]
            : _fileHandler.attachedFiles,
        selectedModelId: modelIdForSend,
        apiHistory: apiHistory,
        systemPrompt: resolvedSystemPrompt,
        getProviderSlug: isContinuation
            ? () async => providerOverride
            : ensureProviderSlugForCurrentModel,
        continuation: isContinuation,
      );

      if (!result.isValid) {
        if (mounted) {
          AppNotifications.show(
            context,
            result.errorMessage ?? 'Invalid message',
            duration: Duration(seconds: 2),
          );
        }
        ChatStorageService.isMessageOperationInProgress = false;
        if (kDebugMode) {
          debugPrint('🔓 [SendMessage] GLOBAL LOCK RELEASED (invalid message)');
        }
        return;
      }

      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      // Check if widget was disposed during async operation
      if (!mounted) {
        ChatStorageService.isMessageOperationInProgress = false;
        if (kDebugMode) {
          debugPrint(
            '🔓 [SendMessage] GLOBAL LOCK RELEASED (widget disposed during prepareMessage)',
          );
        }
        return;
      }

      // Extract prepared values
      final String displayMessageText = result.displayMessageText!;
      final String providerSlug = result.providerSlug!;
      final workspaceForChat = _resolveWorkspaceForCurrentChat();
      final List<String>? imageDataUrls = result.images;

      final bool hasAttachments =
          !isContinuation &&
          voiceText == null &&
          _fileHandler.attachedFiles.any(
            (f) => f.markdownContent != null || f.encryptedImagePath != null,
          );

      final bool firstMessageInChat = messages.isEmpty;

      // Reuse a selected chat and assign a new id only once. Builtin tools
      // need the id before the parent has caught up with a new conversation.
      activeChatId ??= widget.selectedChatId ?? _uuid.v4();
      ChatStorageService.activeMessageChatId = activeChatId;
      ChatStorageService.selectedChatId ??= activeChatId;

      if (isContinuation && !NetworkStatusService.isOnline) {
        ChatStorageService.isMessageOperationInProgress = false;
        if (!automatic) {
          showSnackBar('You are offline. Please check your connection.');
        }
        return;
      }
      if (isContinuation &&
          (continuationIndex < 0 || continuationIndex >= messages.length)) {
        ChatStorageService.isMessageOperationInProgress = false;
        return;
      }

      int placeholderIndex = -1;
      setState(() {
        if (isContinuation) {
          final message = Map<String, String>.from(messages[continuationIndex])
            ..remove('status')
            ..remove('generationMs')
            ..['startedAt'] = DateTime.now().toIso8601String();
          messages[continuationIndex] = message;
          commonIsSending = true;
          placeholderIndex = continuationIndex;
          return;
        }

        final userMessage = userTurnRow(
          text: displayMessageText,
          modelId: modelIdForSend,
          provider: providerSlug,
          files: voiceText == null
              ? _fileHandler.attachedFiles
              : const <AttachedFile>[],
          images: imageDataUrls,
          fromComposer: voiceText == null,
          recordStart: true,
        );
        messages.add(userMessage);
        // Mark this message so its list item flies up on entrance.
        _flyInKey = ChatUiHelpers.stableUiKey(userMessage, _uuid);

        if (voiceText == null) {
          composerController.clear();
          // The text is a message now; a send the outbox refuses puts it
          // back and the listener keeps it as the draft again.
          if (draftsOn) unawaited(draftAutosave.sent(activeChatId));
        }
        commonIsSending = true;
        if (hasAttachments) {
          _fileHandler.attachedFiles.clear();
        }
        messages.add({
          'sender': 'ai',
          'text': 'Thinking...',
          'reasoning': '',
          'modelId': modelIdForSend,
          'provider': providerSlug,
          'startedAt': DateTime.now().toIso8601String(),
          'sentAt': DateTime.now().toIso8601String(),
        });
        placeholderIndex = messages.length - 1;
      });

      // ── Offline short-circuit ──────────────────────────────────────
      // If we're offline at send time, enqueue the payload, flip the user
      // bubble to "pending", remove the "Thinking..." placeholder, persist
      // and bail out before contacting the WebSocket.  The retry manager
      // will replay the send once connectivity returns.
      final String chatIdForStream = activeChatId!;
      if (OfflineSendBridge.mustQueue(
        chatIdForStream,
        imagePaths: imageDataUrls,
      )) {
        final userMsgIndex = placeholderIndex - 1;
        final enqueued = await _enqueueOfflineSend(
          chatId: chatIdForStream,
          placeholderIndex: placeholderIndex,
          modelId: modelIdForSend,
          prepared: result,
          kick: NetworkStatusService.isOnline,
        );
        ChatStorageService.isMessageOperationInProgress = false;
        if (enqueued || activeChatId != chatIdForStream) return;
        // Enqueue failed — flip the user message to failed, drop placeholder,
        // notify the user. They can retry manually.
        if (mounted) {
          setState(() {
            if (userMsgIndex >= 0 && userMsgIndex < messages.length) {
              messages[userMsgIndex]['status'] = 'failed';
              messages[userMsgIndex]['lastError'] = 'Failed to queue message';
            }
            if (placeholderIndex >= 0 &&
                placeholderIndex < messages.length &&
                messages[placeholderIndex]['text'] == 'Thinking...') {
              messages.removeAt(placeholderIndex);
            }
            commonIsSending = false;
            // Not accepted anywhere: the draft comes back (idea 67, the
            // draft clears only once the send is accepted).
            if (voiceText == null &&
                !isContinuation &&
                composerController.text.trim().isEmpty) {
              composerController.text = originalUserInput;
              composerController.selection = TextSelection.collapsed(
                offset: originalUserInput.length,
              );
            }
          });
        }
        _persistChatWithId(activeChatId!);
        return;
      }

      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      // An automatic continue leaves the reader where they are: the stream
      // follows only a reader who is at the bottom already.
      if (!automatic) {
        scrollChatToBottom(force: true);
        if (voiceText == null) {
          Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
        }
      }

      // An artifact can arrive before the first two-second autosave. As on
      // mobile, keep the real user message locally before starting the turn.
      // The persistence handler filters out the assistant placeholder.
      if (firstMessageInChat && !ChatOrigin.isAgentsThread(chatIdForStream)) {
        await persistenceHandler.persistChat(
          messages: messages,
          chatId: chatIdForStream,
          waitForCompletion: true,
          commit: false,
        );
        if (_isSendOperationCancelled(sendOperationId)) return;
        if (!mounted || activeChatId != chatIdForStream) {
          if (ChatStorageService.activeMessageChatId == chatIdForStream) {
            ChatStorageService.isMessageOperationInProgress = false;
          }
          return;
        }
        // The preassigned UUID skips onChatIdAssigned. Tell the parent
        // which conversation owns the artifact panel before the first tool.
        widget.onChatIdChanged(chatIdForStream);
      }

      // Auto-generate title for new chats (fire and forget)
      if (firstMessageInChat) {
        unawaited(
          TitleGenerationService.generateAndApplyTitle(
            chatIdForStream,
            displayMessageText,
          ).catchError((error) {
            if (kDebugMode) {
              debugPrint('Title generation failed: $error');
            }
          }),
        );
      }

      // Start auto-save timer during streaming (uses captured chatId)
      _autoSaveTimer?.cancel();
      _autoSaveTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        // Only persist if still viewing the same chat
        // If user switched, messages belongs to a different chat!
        if (activeChatId == chatIdForStream) {
          _persistChatWithId(chatIdForStream, commit: false);
        } else {
          // Get background messages and persist those instead
          final backgroundMsgs = _streamingManager.getBackgroundMessages(
            chatIdForStream,
          );
          if (backgroundMsgs != null) {
            _persistChatWithIdAndMessages(
              chatIdForStream,
              backgroundMsgs,
              commit: false,
            );
          }
        }
      });

      await _runDesktopTurn(
        turn: DesktopTurn(
          kind: isContinuation
              ? DesktopTurnKind.continuation
              : DesktopTurnKind.send,
          chatId: chatIdForStream,
          input: originalUserInput,
          user: isContinuation ? null : messages[placeholderIndex - 1],
          history: isContinuation
              ? continuationHistoryMessages!
              : messages.take(placeholderIndex - 1),
        ),
        sendOperationId: sendOperationId,
        placeholderIndex: placeholderIndex,
        modelIdForSend: modelIdForSend,
        workspace: workspaceForChat,
        apiHistory: apiHistory,
        prepared: result,
        continuePriorText: continuePriorText,
        continuePriorContentBlocks: continuePriorContentBlocks,
        onVoiceTurnStarted: onVoiceTurnStarted,
      );
    } finally {
      _clearSendOperation(sendOperationId);
    }
  }

  Future<List<Map<String, dynamic>>> _buildDesktopHistory(
    List<Map<String, String>> rows,
    String pendingUserText, [
    List<int>? starts,
  ]) => ChatHistoryBuilder.build(
    messages: rows,
    pendingUserText: pendingUserText,
    includeRecentImages: widget.includeRecentImagesInHistory,
    includeAllImages: widget.includeAllImagesInHistory,
    includeReasoning: widget.includeReasoningInHistory,
    includeToolResults: widget.includeToolResultsInHistory,
    messageStarts: starts,
  );

  /// Start one turn for a new question, a continuation or a resend. All
  /// passes, including retries, use the same chat and workspace snapshot.
  Future<void> _runDesktopTurn({
    required DesktopTurn turn,
    required int sendOperationId,
    required int placeholderIndex,
    required String modelIdForSend,
    required Workspace? workspace,
    required List<Map<String, dynamic>> apiHistory,
    required MessageCompositionResult prepared,
    String? continuePriorText,
    List<ContentBlock>? continuePriorContentBlocks,
    VoiceTurnStarted? onVoiceTurnStarted,
  }) async {
    final chatIdForStream = turn.chatId;
    final provider = prepared.providerSlug;
    final providerSlug = provider ?? 'openai';
    final accessToken = prepared.accessToken!;
    final aiPromptContent = prepared.aiPromptContent!;
    final systemPrompt = prepared.effectiveSystemPrompt;
    final imageDataUrls = prepared.images;
    var maxResponseTokens = prepared.maxResponseTokens!;
    final toolCallHandler = ToolCallHandler.forChat(chatIdForStream);
    final toolCallingEnabled = widget.toolCallingEnabled;
    final discoveryMode = widget.toolDiscoveryMode;

    ToolLoopSession createSession() => toolCallHandler.createSession(
      initialUserMessage: aiPromptContent,
      userSentAt: turn.sentAt,
      history: apiHistory,
      accessToken: accessToken,
      discoveryContextKey: chatIdForStream,
      baseSystemPrompt: systemPrompt,
      modelId: modelIdForSend,
      toolCallingEnabled: toolCallingEnabled,
      discoveryMode: discoveryMode,
      skipIdentity: workspace != null && !workspace.memoryEnabled,
      nativeToolCalling: !kIsWeb,
    )..applyWorkspace(workspace);

    var toolSession = createSession();
    var initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
      toolSession,
    );

    if (turn.rows.length > 1) {
      final compaction = await ChatCompactionRunner.beforeSend(
        messages: turn.rows,
        end: turn.rows.length,
        chatId: chatIdForStream,
        modelId: modelIdForSend,
        providerSlug: providerSlug,
        accessToken: accessToken,
        systemPrompt: initialSystemPrompt,
        tools: toolCallHandler.nativeToolDefinitions(toolSession),
        history: apiHistory,
        pendingMessage: toolSession.firstPassMessage,
        buildHistory: (rows, starts) =>
            _buildDesktopHistory(rows, turn.input, starts),
        madeAt: turn.madeAt,
      );
      if (_isSendOperationCancelled(sendOperationId)) return;
      if (compaction.overflow) {
        _endTurnWithError(
          chatIdForStream,
          placeholderIndex,
          compaction.overflowMessage,
        );
        return;
      }
      final List<Map<String, String>>? compactedRows = compaction.messages;
      if (compaction.compacted && compactedRows != null) {
        _storeCompaction(chatIdForStream, compaction);

        apiHistory = await _buildDesktopHistory(compactedRows, turn.input);
        if (turn.isResend) {
          // The room the summary freed goes to the answer.
          maxResponseTokens =
              MessageCompositionService.resolveResponseTokenBudget(
                selectedModelId: modelIdForSend,
                apiHistory: apiHistory,
                aiPromptContent: aiPromptContent,
                systemPrompt: systemPrompt,
              ).maxResponseTokens ??
              maxResponseTokens;
        }
        toolSession = createSession();
        initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
          toolSession,
        );
      }
    }

    if (_isSendOperationCancelled(sendOperationId)) {
      return;
    }

    // Only the fresh-send path acquired the lock and started autosaving.
    void releaseSendLock() {
      if (turn.isResend) return;
      _autoSaveTimer?.cancel();
      ChatStorageService.isMessageOperationInProgress = false;
    }

    final requestBase = turn.takeRequestBase();
    // The usage stamped on this turn's answer is only what this turn
    // records, never the reply before it.
    ChatTurnStats.instance.beginTurn(chatIdForStream);

    final output = DesktopTurnOutput(
      priorText: continuePriorText,
      priorBlocks: continuePriorContentBlocks,
      agentsThread: ChatOrigin.isAgentsThread(chatIdForStream),
    );

    Future<void> startStreamPass({
      required String message,
      required List<Map<String, dynamic>> history,
      required String? passSystemPrompt,
      List<String>? passImages,
      int? turnHistoryIndex,
      int currentPass = 0,
      int cacheMissRetries = 0,
      int reconnectRetries = 0,
      String? passRequestId,
    }) async {
      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }
      // One id per pass; the cache-miss retry of this pass reuses it.
      final String requestId =
          passRequestId ??
          ClientRequestIds.forPass(requestBase, currentPass + 1);

      _recordStreamPass(
        chatIdForStream,
        placeholderIndex,
        pass: currentPass + 1,
        message: message,
        history: history,
        systemPrompt: passSystemPrompt,
        images: passImages,
      );

      final stream = WebSocketChatService.sendStreamingChat(
        accessToken: accessToken,
        message: message,
        modelId: modelIdForSend,
        providerSlug: providerSlug,
        history: history.isEmpty && !turn.isResend ? null : history,
        systemPrompt: passSystemPrompt,
        maxTokens: maxResponseTokens,
        images: passImages,
        reasoningEffort: clampedReasoningEffort(modelIdForSend, provider),
        // Pin the chat id so MultiplexSession enforces single-stream-
        // per-chat and cancels any racing concurrent send (e.g. an
        // overlapping title generation call) before this pass starts.
        chatId: chatIdForStream,
        // Native tool calling: enabled tools as OpenAI function defs, sent on
        // every pass; empty (prompt-based) when native mode is off.
        tools: toolCallHandler.nativeToolDefinitions(toolSession),
        toolChoice: ToolCallHandler.nativeToolChoice(toolSession),
        requestPass: currentPass + 1,
        turnHistoryIndex: turnHistoryIndex,
        clientRequestId: requestId,
        regenerate: turn.regenerateAt(currentPass),
        retryKind: turn.retryKind,
      );

      await _streamingManager.startStream(
        chatId: chatIdForStream,
        messageIndex: placeholderIndex,
        stream: stream,
        onUpdate: (content, reasoning) {
          if (mounted && activeChatId == chatIdForStream) {
            // updateAiMessage validates the row before writing either field.
            updateAiMessage(
              placeholderIndex,
              output.liveText(content),
              reasoning,
              chatIdForStream,
            );
          }
        },
        onComplete: (finalContent, finalReasoning, tps) {
          unawaited(
            (() async {
              try {
                final loopResult = await _processStreamPass(
                  chatIdForStream,
                  placeholderIndex,
                  handler: toolCallHandler,
                  session: toolSession,
                  content: finalContent,
                  reasoning: finalReasoning,
                );

                if (loopResult.shouldContinue && loopResult.nextStep != null) {
                  output.previousToolCallCount = _persistInterimPass(
                    chatIdForStream,
                    placeholderIndex,
                    result: loopResult,
                    blocks: output.blocks,
                    priorCalls: output.previousToolCallCount,
                    reasoning: finalReasoning,
                  );
                  await _processToolImages(
                    loopResult.toolCalls,
                    placeholderIndex,
                    chatIdForStream,
                  );

                  // Later passes carry the turn's images in its own history
                  // entry, not on the pass message (prompt cache, order).
                  final next = loopResult.nextStep!.withTurnImages(
                    imageDataUrls,
                  );
                  await Future<void>.delayed(Duration.zero);
                  await startStreamPass(
                    message: next.message,
                    history: next.history,
                    passSystemPrompt: next.systemPrompt,
                    passImages: next.passImages,
                    turnHistoryIndex: next.turnUserIndex,
                    currentPass: currentPass + 1,
                  );
                  return;
                }

                releaseSendLock();
                final resolvedContent = loopResult.finalContent ?? finalContent;
                final resolvedReasoning =
                    loopResult.finalReasoning ?? finalReasoning;

                if (mounted &&
                    output.retryEmpty(
                      resolvedContent,
                      hasArtifacts: loopResult.inlineArtifacts.isNotEmpty,
                    )) {
                  toolSession = createSession();
                  final retryPrompt = await toolCallHandler
                      .buildInitialSystemPrompt(toolSession);

                  await Future<void>.delayed(const Duration(milliseconds: 500));
                  if (!mounted) return;

                  await startStreamPass(
                    message: toolSession.firstPassMessage,
                    history: apiHistory,
                    passSystemPrompt: retryPrompt,
                    passImages: imageDataUrls,
                    currentPass: currentPass + 1,
                  );
                  return;
                }

                await _finishDesktopAnswer(
                  turn: turn,
                  output: output,
                  placeholderIndex: placeholderIndex,
                  loopResult: loopResult,
                  resolvedContent: resolvedContent,
                  resolvedReasoning: resolvedReasoning,
                  tps: tps,
                );
              } catch (error, stack) {
                logUserError(error, stack, 'Desktop-Send finish');
                releaseSendLock();
                // The raw error stays in the debug log (CHAT-434).
                final errorText = _turnErrorText(
                  chatIdForStream,
                  'The answer could not be finished. Tap Retry to ask again.',
                );
                if (activeChatId == chatIdForStream) {
                  _finalizeAiMessage(placeholderIndex, errorText, failed: true);
                  _persistChatWithId(chatIdForStream);
                } else {
                  _persistBackgroundAssistant(
                    chatIdForStream,
                    placeholderIndex,
                    {'text': errorText, if (turn.isResend) 'reasoning': ''},
                  );
                }
              }
            })().catchError((Object error, StackTrace stackTrace) {
              if (kDebugMode) {
                debugPrint(
                  '⚠️ [Desktop-Send] onComplete async error: $error\n$stackTrace',
                );
              }
            }),
          );
        },
        onError: (errorMessage, {String? code}) async {
          // Cache repair and reconnect both replay the same pass under its
          // original id. A cache miss resends in full without backoff.
          final cacheMiss =
              _isCacheMiss(errorMessage, code) &&
              cacheMissRetries < _kMaxCacheMissRetries;
          if (cacheMiss || turn.retryPassOnSameId(code, reconnectRetries)) {
            _streamingManager.takeInterruptedPartial(chatIdForStream);
            if (cacheMiss) {
              ToolResultCacheRegistry.instance.handleMiss();
            } else {
              await Future<void>.delayed(reconnectBackoff(reconnectRetries));
              if (_isSendOperationCancelled(sendOperationId)) return;
            }
            await startStreamPass(
              message: message,
              history: history,
              passSystemPrompt: passSystemPrompt,
              passImages: passImages,
              turnHistoryIndex: turnHistoryIndex,
              currentPass: currentPass,
              cacheMissRetries: cacheMiss
                  ? cacheMissRetries + 1
                  : cacheMissRetries,
              reconnectRetries: cacheMiss ? 0 : reconnectRetries + 1,
              passRequestId: requestId,
            );
            return;
          }
          turn.keepForRetry(code, requestBase);
          // Read before any await: the text this turn had already written,
          // plus the cut pass (idle timeout, close without `done`).
          final interruptedPartial = _streamingManager.takeInterruptedPartial(
            chatIdForStream,
          );
          releaseSendLock();
          if (errorMessage == '__PAYMENT_REQUIRED__') {
            final paymentMessage =
                'You have used all free messages. Please subscribe to continue chatting.';
            if (activeChatId == chatIdForStream) {
              _finalizeAiMessage(placeholderIndex, paymentMessage);
              _persistChatWithId(chatIdForStream);
            } else {
              _persistBackgroundAssistant(chatIdForStream, placeholderIndex, {
                'text': paymentMessage,
                'reasoning': '',
              });
            }
            _showPaymentRequiredDialog();
            return;
          }

          // Network error → enqueue for retry instead of surfacing an
          // error message in the chat. The user message keeps its content
          // and just flips to a "pending" state; AI placeholder is removed.
          // If enqueue itself fails, fall through to the normal error
          // display path so the user always gets feedback.
          // Only a first pass the server never answered: once it sent a
          // frame it may bill the turn, and a replay would run it twice
          // (docs/OFFLINE_SEND.md). Then the normal error path runs.
          if (!turn.isResend &&
              NetworkStatusService.isNetworkError(errorMessage) &&
              currentPass == 0 &&
              !_streamingManager.serverAccepted(chatIdForStream) &&
              activeChatId == chatIdForStream) {
            try {
              final enqueued = await _enqueueOfflineSend(
                chatId: chatIdForStream,
                placeholderIndex: placeholderIndex,
                modelId: modelIdForSend,
                prepared: prepared,
                // The re-send keeps this turn's ids: the server may have
                // taken the first pass even though no frame came back.
                clientRequestBase: requestBase,
                kick: true,
              );
              if (enqueued) return;
            } catch (error) {
              if (kDebugMode) {
                debugPrint('[Desktop-Send] enqueue failed: $error');
              }
            }
          }

          final (errorText, errorBlocksJson) = output.interruption(
            interruptedPartial,
            errorMessage,
            code: code,
            agentsThread: ChatOrigin.isAgentsThread(chatIdForStream),
          );
          if (activeChatId == chatIdForStream) {
            // The error blocks go in before the fold, so a regenerate's
            // archived variant keeps the interrupted text and error block.
            _finalizeAiMessage(
              placeholderIndex,
              errorText,
              contentBlocks: errorBlocksJson,
              failed: true,
              failureCode: code,
            );

            // A failed Agents turn that goes on by itself raises no toast:
            // the row says it is paused, and nobody has to do anything.
            if (!turn.isResend &&
                mounted &&
                !AgentsTurnAutoResume.instance.owns(chatIdForStream)) {
              // The same plain sentence as the error card, never the raw
              // transport text (CHAT-434). An Agents thread's transport
              // message is already curated, so it stays as it is.
              AppNotifications.error(
                context,
                userFacingStreamError(
                  errorMessage,
                  code: code,
                  messageIsUserFacing: ChatOrigin.isAgentsThread(
                    chatIdForStream,
                  ),
                ),
              );
            }
            _persistChatWithId(chatIdForStream);
          } else {
            _persistBackgroundAssistant(chatIdForStream, placeholderIndex, {
              'text': errorText,
              if (turn.isResend) 'reasoning': '',
              'contentBlocks': ?errorBlocksJson,
            });
          }
        },
      );

      // Snapshot the current message list (with placeholder appended) so
      // getBackgroundMessages has an authoritative recovery source from
      // t=0. Only do this on the first pass — `messages` may have been
      // mutated by the user switching chats by the time later tool-loop
      // passes start. The buffer overlay applies live tokens on top, so
      // one snapshot at start is enough for the duration of the turn.
      if (currentPass == 0 && activeChatId == chatIdForStream) {
        _streamingManager.setBackgroundMessages(
          chatIdForStream,
          messages.map((m) => Map<String, dynamic>.from(m)).toList(),
        );
      }
    }

    if (_isSendOperationCancelled(sendOperationId)) {
      return;
    }

    // The turn is under way: a voice task learns which row answers it.
    onVoiceTurnStarted?.call(chatIdForStream, placeholderIndex);
    try {
      await startStreamPass(
        message: toolSession.firstPassMessage,
        history: apiHistory,
        passSystemPrompt: initialSystemPrompt,
        passImages: imageDataUrls,
      );
    } catch (error, stack) {
      releaseSendLock();
      // What happened in plain words; the raw error only goes to the debug
      // log (CHAT-434). The question stays in the chat with Retry.
      final String why = mounted
          ? describeError(context, error)
          : describeUserError(null, classifyError(error));
      final message = _turnErrorText(
        chatIdForStream,
        'The question was not sent. $why Tap Retry to ask again.',
      );
      if (activeChatId != chatIdForStream) {
        logUserError(error, stack, 'Desktop-Send start');
        _persistBackgroundAssistant(chatIdForStream, placeholderIndex, {
          'text': message,
          'reasoning': '',
        });
        return;
      }
      _finalizeAiMessage(placeholderIndex, message, failed: true);
      if (!turn.isResend && mounted) {
        showErrorNotice(
          context,
          error,
          stack: stack,
          what: 'The question was not sent.',
        );
      } else {
        logUserError(error, stack, 'Desktop-Send start');
      }
      _persistChatWithId(chatIdForStream);
    }
  }

  /// A turn that ended without an answer: [sentence] as the error card, or
  /// as the plain row an Agents thread draws for a failed turn.
  String _turnErrorText(String chatId, String sentence) =>
      ChatOrigin.isAgentsThread(chatId) ? sentence : turnErrorNote(sentence);

  Future<void> _finishDesktopAnswer({
    required DesktopTurn turn,
    required DesktopTurnOutput output,
    required int placeholderIndex,
    required ToolLoopResult loopResult,
    required String resolvedContent,
    required String resolvedReasoning,
    required double? tps,
  }) async {
    final chatIdForStream = turn.chatId;
    final completed = await completeDesktopAnswer(
      chatId: chatIdForStream,
      result: loopResult,
      content: resolvedContent,
      prefix: output.prefix,
      blocks: output.blocks,
    );
    final effectiveContent = completed.text;
    final contentBlocksJson = completed.blocksJson;
    if (completed.calls.isNotEmpty) {
      _updateToolCallsForMessage(
        placeholderIndex,
        completed.calls,
        chatIdForStream,
      );
    }

    // Persist tool-generated images to encrypted storage
    await _processToolImages(
      loopResult.toolCalls,
      placeholderIndex,
      chatIdForStream,
    );

    if (activeChatId == chatIdForStream) {
      // Finalize writes the fields before folding a regenerate
      // variant, then persists and drains queued follow-ups.
      _finalizeAiMessage(
        placeholderIndex,
        effectiveContent,
        reasoning: resolvedReasoning,
        tps: tps,
        contentBlocks: contentBlocksJson,
      );
      _persistChatWithId(chatIdForStream);
    } else {
      _persistBackgroundAssistant(chatIdForStream, placeholderIndex, {
        'text': effectiveContent,
        'reasoning': resolvedReasoning,
        'contentBlocks': ?contentBlocksJson,
        if (tps != null) 'tps': tps.toString(),
        'usage': ?ChatTurnStats.instance.usageOf(chatIdForStream)?.encode(),
        // Empty clears the blocks of an earlier answer.
        'signedReasoning':
            ChatTurnStats.instance.signedReasoningOf(chatIdForStream) ?? '',
      }, foldVariant: turn.isResend);
    }
  }

  void _updateToolCallsForMessage(
    int index,
    List<ToolCall> toolCalls,
    String chatId,
  ) {
    final String toolCallsJson = ChatUiHelpers.encodeToolCalls(toolCalls);

    final bool isActiveChat = activeChatId == chatId;
    // Never into a row that is not the answer (stream_window_guard.dart).
    if (mounted &&
        isActiveChat &&
        (StreamWindowGuard.canApply(messages, index) ||
            (rebuildStreamWindow(chatId, index) &&
                StreamWindowGuard.canApply(messages, index)))) {
      setState(() {
        ChatUiHelpers.replaceMessageField(
          messages,
          index,
          'toolCalls',
          toolCallsJson,
        );
      });
      _persistChatWithId(chatId, commit: false);
      voiceBinding?.noteTurnTools(chatId, toolCallsJson);
      return;
    }

    final backgroundMsgs = _streamingManager.getBackgroundMessages(chatId);
    if (backgroundMsgs != null && index >= 0 && index < backgroundMsgs.length) {
      ChatUiHelpers.replaceMessageField(
        backgroundMsgs,
        index,
        'toolCalls',
        toolCallsJson,
      );
      _streamingManager.setBackgroundMessages(chatId, backgroundMsgs);
      _persistChatWithIdAndMessages(chatId, backgroundMsgs, commit: false);
      voiceBinding?.noteTurnTools(chatId, toolCallsJson);
    }
  }

  void _recordStreamPass(
    String chatId,
    int index, {
    required int pass,
    required String message,
    required List<Map<String, dynamic>> history,
    required String? systemPrompt,
    required List<String>? images,
  }) {
    _appendDebugRequestForMessage(
      index,
      jsonEncode({
        'pass': pass,
        'message': message,
        'history_count': history.length,
        'history': history,
        if (systemPrompt != null && systemPrompt.trim().isNotEmpty)
          'system_prompt': systemPrompt,
        if (images != null && images.isNotEmpty) 'images': images,
      }),
      chatId,
    );
  }

  Future<ToolLoopResult> _processStreamPass(
    String chatId,
    int index, {
    required ToolCallHandler handler,
    required ToolLoopSession session,
    required String content,
    required String reasoning,
  }) => handler.processAssistantResponse(
    session: session,
    content: content,
    reasoning: reasoning,
    turnSignals: ToolTurnSignals.fromMeta(
      _streamingManager.getLatestMeta(chatId),
    ),
    nativeToolCalls: _streamingManager.getNativeToolCalls(chatId),
    onToolCallsUpdated: (calls) =>
        _updateToolCallsForMessage(index, calls, chatId),
  );

  /// Keep earlier tool blocks in order and save this pass to its originating
  /// conversation, even if the user has switched away during the tool call.
  int _persistInterimPass(
    String chatId,
    int index, {
    required ToolLoopResult result,
    required List<ContentBlock> blocks,
    required int priorCalls,
    required String reasoning,
  }) {
    final calls = result.toolCalls;
    final round = RoundContentBlockService.buildRoundBlocks(
      interimText: result.interimContent?.trim() ?? '',
      providerReasoning: reasoning,
      newToolCalls: calls.length > priorCalls
          ? calls.sublist(priorCalls)
          : <ToolCall>[],
      interimBeforeToolCalls: result.interimBeforeToolCalls,
    );
    blocks
      ..addAll(round.blocks)
      ..addAll(result.producedBlocks);
    final fields = {
      'text': '',
      'reasoning': reasoning,
      'contentBlocks': jsonEncode(blocks.map((b) => b.toJson()).toList()),
    };
    if (activeChatId == chatId) {
      if (index >= 0 && index < messages.length) {
        messages[index].addAll(fields);
      }
      if (mounted) setState(() {});
      _persistChatWithId(chatId, commit: false);
    } else {
      _persistBackgroundAssistant(chatId, index, fields, commit: false);
    }
    return calls.length;
  }

  void _appendDebugRequestForMessage(
    int index,
    String requestPayloadJson,
    String chatId,
  ) {
    final bool isActiveChat = activeChatId == chatId;

    if (mounted && isActiveChat && index >= 0 && index < messages.length) {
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
      return;
    }

    final backgroundMsgs = _streamingManager.getBackgroundMessages(chatId);
    if (backgroundMsgs != null && index >= 0 && index < backgroundMsgs.length) {
      ChatUiHelpers.replaceMessageField(
        backgroundMsgs,
        index,
        'debugRequests',
        ChatUiHelpers.appendDebugRequest(
          backgroundMsgs[index]['debugRequests'],
          requestPayloadJson,
        ),
      );
      _streamingManager.setBackgroundMessages(chatId, backgroundMsgs);
      _persistChatWithIdAndMessages(chatId, backgroundMsgs, commit: false);
    }
  }

  /// Download tool-generated images, encrypt, and persist to Supabase storage.
  /// Updates the message's `images`, `imageCostEur`, `imageGeneratedAt`, and
  /// refreshed `toolCalls` (now containing `storage_path`).
  Future<void> _processToolImages(
    List<ToolCall> toolCalls,
    int index,
    String chatId,
  ) async {
    if (toolCalls.isEmpty) return;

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

      if (imageResult.imagePaths.isEmpty) return;

      final updatedToolCallsJson = jsonEncode(
        imageResult.toolCalls.map((c) => c.toJson()).toList(),
      );
      final imageMetasJson = jsonEncode(imageResult.imageMetas);

      final fields = <String, String>{
        'images': jsonEncode(imageResult.imagePaths),
        'imageMetas': imageMetasJson,
        'toolCalls': updatedToolCallsJson,
      };
      final updated = {
        ...fields,
        'imageCostEur': ?imageResult.imageCostEur,
        'imageGeneratedAt': ?imageResult.imageGeneratedAt,
      };
      final isActiveChat = activeChatId == chatId;
      if (mounted && isActiveChat && index >= 0 && index < messages.length) {
        setState(() {
          messages[index] = {...messages[index], ...updated};
        });
        voiceBinding?.noteTurnImages(chatId, messages[index]);
      } else {
        final backgroundMsgs = _streamingManager.getBackgroundMessages(chatId);
        if (backgroundMsgs != null &&
            index >= 0 &&
            index < backgroundMsgs.length) {
          backgroundMsgs[index].addAll(updated);
          _persistChatWithIdAndMessages(chatId, backgroundMsgs, commit: false);
          voiceBinding?.noteTurnImages(chatId, fields);
        }
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to process tool images: $error');
      }
    }
  }

  /// Writes a compaction's summary onto the chat it was made for: the
  /// screen's list when it still shows [chatId] and the summarized row is
  /// still there, else the turn's background snapshot or the stored chat.
  /// Never into whatever list the screen holds now.
  void _storeCompaction(
    String chatId,
    CompactionOutcome outcome, {
    bool commit = false,
  }) {
    if (activeChatId == chatId && outcome.writeInto(messages)) {
      if (mounted) setState(() {});
      _persistChatWithId(chatId, commit: commit);
      return;
    }
    final background = _streamingManager.getBackgroundMessages(chatId);
    if (background != null) {
      if (outcome.writeInto(background)) {
        _streamingManager.setBackgroundMessages(chatId, background);
        _persistChatWithIdAndMessages(chatId, background, commit: commit);
      }
      return;
    }
    final rows = ChatCompactionRunner.applyToStored(chatId, outcome);
    if (rows != null) {
      _persistChatWithIdAndMessages(chatId, rows, commit: commit);
    }
  }

  /// Ends a turn of [chatId] before its first pass with [text] as the
  /// answer, on screen or, after a chat switch, in the stored chat.
  void _endTurnWithError(String chatId, int placeholderIndex, String text) {
    if (activeChatId == chatId) {
      if (mounted) {
        setState(() => commonIsSending = false);
      } else {
        commonIsSending = false;
      }
      _finalizeAiMessage(placeholderIndex, text, commit: true);
      return;
    }
    ChatRuntimeRegistry.instance.lookup(chatId)?.isSending.value = false;
    _persistBackgroundAssistant(chatId, placeholderIndex, <String, String?>{
      'text': text,
      'reasoning': '',
    });
  }

  /// The `interrupted` mark and failure code of a finalized answer row.
  void _markInterruptedOnError(
    Map<String, String> message, {
    required bool failed,
    required String? code,
  }) {
    if (!failed) {
      if (message['status'] == 'interrupted') message.remove('status');
      return;
    }
    if (code == null ||
        code == StreamErrorCodes.connectionLost ||
        code == StreamErrorCodes.duplicateUnavailable) {
      return;
    }
    message['status'] = 'interrupted';
    message[TurnContinuation.failureCodeKey] = code;
  }

  /// Saves the chat on this device only: every caller that ends a turn
  /// writes the cloud right after, with the fields it adds after this call
  /// (content blocks, tool images). A caller with nothing to add passes
  /// [commit] true.
  ///
  /// [contentBlocks], when given, is written onto the message before the
  /// regenerate fold, so the archived variant carries it too.
  void _finalizeAiMessage(
    int index,
    String content, {
    String? reasoning,
    double? tps,
    String? contentBlocks,
    bool commit = false,
    // The turn ended on an error (provider, stream, start). Only such an
    // answer offers Retry (MessageActionsHandler.buildActionsForMessage).
    bool failed = false,
    // The code of a stream error. The answer is then marked `interrupted`
    // like on mobile, and the code decides whether the composer offers
    // Continue (turn_continuation.dart). A dropped socket keeps no mark:
    // Retry asks the server for the same request ids instead.
    String? failureCode,
  }) {
    voiceBinding?.completeTurn(activeChatId, index, content);
    _autoSaveTimer?.cancel();
    // Streaming ended: drop the per-token live snapshot so the finalized
    // bubble renders from the persisted message text, not a stale live value.
    final String? finalizingChatId = activeChatId;
    // The last reply's token usage, kept with the message for its footer.
    final String? usageStored = ChatTurnStats.instance
        .usageOf(finalizingChatId)
        ?.encode();
    if (finalizingChatId != null) {
      ChatRuntimeRegistry.instance
              .lookup(finalizingChatId)
              ?.streamingLive
              .value =
          null;
    }
    if (index < 0 || index >= messages.length) {
      if (mounted) {
        setState(() {
          commonIsSending = false;
        });
      } else {
        commonIsSending = false;
      }
      return;
    }

    void finalize() {
      final message = Map<String, String>.from(messages[index]);
      message['text'] = content;
      message['reasoning'] = reasoning ?? '';
      if (tps != null) message['tps'] = tps.toString();
      if (usageStored != null) message['usage'] = usageStored;
      ChatTurnStats.instance.stampSignedReasoning(message, finalizingChatId);
      if (contentBlocks != null) message['contentBlocks'] = contentBlocks;
      markTurnError(message, failed: failed);
      _markInterruptedOnError(message, failed: failed, code: failureCode);
      foldRegenVariantOnto(message);
      messages[index] = message;
      commonIsSending = false;
    }

    mounted ? setState(finalize) : finalize();

    if (mounted) {
      settleScrollToBottomIfSticky();
      Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
      unawaited(persistChat(commit: commit));

      // Drain the message queue — if the user typed while AI was responding.
      drainPendingMessage();
    }
  }

  /// Enqueue an in-flight send (offline or network-error) and reflect the
  /// "pending" state in the UI + storage. Drops the trailing AI placeholder
  /// (if it's still "Thinking...") since no response will arrive until
  /// connectivity returns.
  /// Returns true if the message was successfully enqueued, false otherwise.
  /// Callers must check the return value and fall back to error display on
  /// failure.
  Future<bool> _enqueueOfflineSend({
    required String chatId,
    required int placeholderIndex,
    required String modelId,
    required MessageCompositionResult prepared,
    String? clientRequestBase,
    bool kick = false,
  }) async {
    final userMsgIndex = placeholderIndex - 1;
    final images = prepared.images;
    final provider = prepared.providerSlug!;
    // Documents and the original attachment list ride on the user bubble.
    final Map<String, String>? userMsg =
        userMsgIndex >= 0 && userMsgIndex < messages.length
        ? messages[userMsgIndex]
        : null;
    final payload = OfflineSendPayload(
      chatId: chatId,
      messageText: prepared.aiPromptContent!,
      // Continuations can use a different model than the current picker.
      modelId: modelId,
      providerSlug: provider,
      systemPrompt: prepared.effectiveSystemPrompt,
      imagesJson: images != null && images.isNotEmpty
          ? jsonEncode(images)
          : null,
      attachmentsJson: userMsg?['attachments'],
      attachedFilesJson: userMsg?['attachedFilesJson'],
      maxTokens: prepared.maxResponseTokens!,
      reasoningEffort: clampedReasoningEffort(modelId, provider),
      clientRequestBase: clientRequestBase,
    );

    String queueId;
    try {
      queueId = await OfflineSendCoordinator.enqueue(payload, kick: kick);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Desktop-Send] enqueue failed: $e');
      }
      return false;
    }

    if (!mounted || activeChatId != chatId) return true;
    setState(() {
      OfflineSendBridge.markQueued(
        messages,
        userIdx: userMsgIndex,
        placeholderIdx: placeholderIndex,
        queueId: queueId,
      );
      commonIsSending = false;
    });
    _persistChatWithId(chatId);
    return true;
  }
}
