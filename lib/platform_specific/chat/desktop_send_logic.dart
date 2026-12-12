// lib/platform_specific/chat/desktop_send_logic.dart
//
// Part of chat_ui_desktop.dart — contains message sending and streaming logic.
//
// This file is a `part of` chat_ui_desktop.dart. All methods are defined as an
// extension on ChukChatUIDesktopState. Because this is the same library (via
// the `part` directive), private members (_messages, _activeChatId, etc.) are
// fully accessible.
//
// Methods in this file:
//   - _submitEditedMessage (edit/resend flow with streaming + tool loop)
//   - reconstructAttachedFilesForResend, _extractResendUserQueryFromDisplayText,
//     _buildResendUserPrompt (resend helpers)
//   - _beginSendOperation, _isSendOperationCancelled, _clearSendOperation
//   - _markLastAssistantMessageCancelled, _cancelPendingSendOperation,
//     _cancelStream, _cancelCurrentOperation
//   - _showPaymentRequiredDialog
//   - _sendMessage (main send flow with streaming, tool loop, auto-save)
//   - _detectImageMimeType
//   - _buildApiHistoryWithPendingMessage
//   - _resolveHistoryImages
//   - _updateToolCallsForMessage, _appendDebugRequestForMessage
//   - _processToolImages
//   - _finalizeAiMessage

// ignore_for_file: invalid_use_of_protected_member

part of 'chat_ui_desktop.dart';

/// Extension on [ChukChatUIDesktopState] containing the large send/streaming
/// methods extracted from the main file to reduce its size.
///
/// Static members [ChukChatUIDesktopState._imageBase64Cache] and
/// [ChukChatUIDesktopState._maxImageCacheSize] remain in the class body.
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
    if (_isSending) {
      showSnackBar('Please wait for the current send to finish.');
      return;
    }

    if (_activeChatId == null && widget.selectedChatId != null) {
      _activeChatId = widget.selectedChatId;
    }
    if (_activeChatId == null) {
      showSnackBar('Cannot resend message without an active chat.');
      return;
    }

    // Keep builtin tools (artifact_manager, typst_compile) pointing at this
    // chat even if widget.selectedChatId is transiently null during the
    // async resend flow. Without this, the tool handler sees no active
    // chat and aborts with "No active chat. Start or select a chat first."
    ChatStorageService.activeMessageChatId = _activeChatId;
    ChatStorageService.selectedChatId ??= _activeChatId;

    final int sendOperationId = _beginSendOperation();

    try {
      // Store the edited message
      setState(() {
        // Past every guard: the edit goes through. Voice keys first, they
        // compare against the old text.
        if (applyDictation) {
          DictationTracker.instance.applyToEdit(_messages[index], trimmedText);
        }
        _messages[index]['text'] = trimmedText;
        messageActionsHandler.cancelEdit();
      });

      // Answer-version pager: on a regenerate, archive the answer we are about
      // to discard so the fresh answer can be appended as a new variant. Must
      // run BEFORE the tail is removed below. Not a regenerate (a real prompt
      // edit is a new question) → clear any stale seed so nothing folds.
      final List<Map<String, dynamic>>? regenVariantSeed = isRegenerate
          ? captureRegenSeed(index)
          : null;

      // For resend flows on older messages, reset the chat branch from this
      // point by clearing everything below the resent message. Before removing
      // AI messages, collect:
      //   * artifact ids they created (legacy fallback — pre-instrumentation
      //     chats where the version snapshots aren't stamped with message_id),
      //   * message ids so we can roll back the artifact versions those
      //     messages produced (new chats: only the versions belonging to
      //     the discarded turn are removed, prior history survives).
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

      // Roll back per-message version history first so prior snapshots
      // survive and `artifacts.content/version` is reset to the latest
      // remaining snapshot. Artifacts that have no remaining snapshot
      // (created by a discarded message) are deleted in the same call.
      if (discardedMessageIds.isNotEmpty) {
        await ArtifactStorageService.rollbackArtifactsForMessages(
          discardedMessageIds,
        );
      }

      // Legacy fallback for chats whose versions pre-date message_id
      // stamping. `deleteArtifactsByIds` is idempotent for already-deleted
      // rows, so it's safe to call after the rollback above.
      if (artifactIdsToDelete.isNotEmpty) {
        // MUST await. deleteArtifactsByIds prunes the in-memory cache
        // only after the Supabase round-trip, and the new AI turn
        // starts immediately below — firing this unawaited lets the
        // next loadArtifactsForChat return the ghost artifact, which
        // ends up in the system prompt as a "still active" item the
        // model then tries to update instead of creating fresh.
        await ArtifactStorageService.deleteArtifactsByIds(artifactIdsToDelete);
      }

      // Reflect the (possibly reduced) attachment set chosen during editing so
      // the saved bubble, the resend payload (images/attachedFilesJson are read
      // back below), and any future edit all match what the user kept. Must run
      // before the image/attached-file reconstruction further down.
      if (attachedFilesOverride != null) {
        ChatUiHelpers.writeAttachmentsToMessage(
          _messages[index],
          attachedFilesOverride,
        );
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
      _messages[index]['modelId'] = modelIdToUse;
      _messages[index]['provider'] = providerToUse ?? '';

      // Reconstruct images from stored JSON for resend
      List<String>? imagesForResend;
      final String? imagesJson = _messages[index]['images'];
      if (imagesJson != null && imagesJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(imagesJson);
          if (decoded is List) {
            final storedImages = decoded.whereType<String>().toList();
            if (kDebugMode) {
              debugPrint(
                '🔄 [ResendDebug] Found ${storedImages.length} images for resend',
              );
            }

            // Convert encrypted storage paths to base64 data URLs
            imagesForResend = [];
            for (final img in storedImages) {
              if (img.endsWith('.enc') && img.contains('/')) {
                // This is a storage path - download, decrypt, and convert to base64
                try {
                  if (kDebugMode) {
                    debugPrint(
                      '🔄 [ResendDebug] Converting storage path to base64: $img',
                    );
                  }
                  final imageBytes =
                      await ImageStorageService.downloadAndDecryptImage(img);
                  final base64Image = base64Encode(imageBytes);
                  final mimeType = _detectImageMimeType(imageBytes);
                  final dataUrl = 'data:$mimeType;base64,$base64Image';
                  imagesForResend.add(dataUrl);
                  if (kDebugMode) {
                    debugPrint(
                      '🔄 [ResendDebug] Successfully converted image to base64',
                    );
                  }
                } catch (e) {
                  if (kDebugMode) {
                    debugPrint('🔄 [ResendDebug] Failed to convert image: $e');
                  }
                }
              } else if (img.startsWith('data:image')) {
                // Already a base64 data URL
                imagesForResend.add(img);
              }
            }
            if (kDebugMode) {
              debugPrint(
                '🔄 [ResendDebug] Converted ${imagesForResend.length} images for AI',
              );
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('🔄 [ResendDebug] Failed to parse images JSON: $e');
          }
        }
      }

      // Reconstruct attached files from stored JSON for resend.
      final attachedFilesForResend = reconstructAttachedFilesForResend(index);
      if (attachedFilesForResend.isNotEmpty) {
        final resendUserQuery = _extractResendUserQueryFromDisplayText(
          originalUserInput,
          attachedFilesForResend,
        );
        messageForSend = _buildResendUserPrompt(
          resendUserQuery,
          attachedFilesForResend,
        );
        if (kDebugMode) {
          final documentCount = attachedFilesForResend
              .where(
                (file) =>
                    !file.isImage &&
                    file.markdownContent != null &&
                    file.markdownContent!.isNotEmpty,
              )
              .length;
          debugPrint(
            '🔄 [ResendDebug] Reconstructed ${attachedFilesForResend.length} attached files ($documentCount documents) for resend',
          );
        }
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
        _isSending = true;
        _messages.add({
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
        placeholderIndex = _messages.length - 1;
      });

      // Don't persist "Thinking..." placeholder - wait for actual response
      // persistChat(); // Removed - will persist after streaming completes
      scrollChatToBottom(force: true);

      final session =
          await SupabaseService.refreshSession() ??
          SupabaseService.auth.currentSession;
      if (session == null) {
        if (mounted) {
          AppNotifications.show(
            context,
            'Session expired. Please sign in again.',
            duration: Duration(seconds: 2),
          );
        }
        if (mounted) {
          setState(() {
            _isSending = false;
          });
        }
        _finalizeAiMessage(
          placeholderIndex,
          'Session expired. Please sign in again.',
          commit: true,
        );
        return;
      }

      final String accessToken = session.accessToken;
      if (accessToken.isEmpty) {
        if (mounted) {
          setState(() {
            _isSending = false;
          });
        }
        _finalizeAiMessage(
          placeholderIndex,
          'Authentication failed. Please sign in again.',
          commit: true,
        );
        return;
      }

      // Build conversation history up to the edited message.
      //
      // This was a third hand-rolled copy of the history builder, and it had
      // drifted: its assistant branch inlined only `text` + reasoning, so
      // every prior tool result was stripped from history on an edit/resend
      // and the model re-ran searches it had already done. It also dropped
      // `sender == 'assistant'` rows entirely.
      // The rows before the edited message, copied now: the history must
      // come from this chat even if the screen switches to another one
      // while the turn sets up (a compaction takes seconds).
      final List<Map<String, String>> resendRows = <Map<String, String>>[
        for (final m in _messages.take(index)) Map<String, String>.from(m),
      ];
      Future<List<Map<String, dynamic>>> buildResendHistory(
        List<Map<String, String>> rows, [
        List<int>? starts,
      ]) => ChatHistoryBuilder.build(
        messages: rows,
        // The edited turn is passed separately as `message`; the slice
        // above already excludes it, so nothing needs dropping here.
        pendingUserText: '',
        includeRecentImages: widget.includeRecentImagesInHistory,
        includeAllImages: widget.includeAllImagesInHistory,
        includeReasoning: widget.includeReasoningInHistory,
        includeToolResults: widget.includeToolResultsInHistory,
        messageStarts: starts,
      );
      List<Map<String, dynamic>> conversationHistory = await buildResendHistory(
        resendRows,
      );

      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      final String? systemPrompt = await _resolveSystemPromptForSend();
      final assistant = _resolveWorkspaceForCurrentChat();
      final skipIdentity = assistant != null && !assistant.memoryEnabled;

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
      int resendMaxTokens = resendBudget.maxResponseTokens ?? 512;

      // The chat picks the tool loop: the host's fold for an Agents thread,
      // upstream's client-side loop for a chuk_chat chat.
      final ToolCallHandler toolCallHandler = ToolCallHandler.forChat(
        _activeChatId,
      );
      // The edited message's stored send time: its `[Sent: …]` line.
      final String? turnSentAt = _messages[index]['sentAt'];
      // Which message this turn answers: a Retry of a turn the server may
      // still hold reuses its ids (bead chuk_chat-3e67).
      final String? turnMessageKey = ClientRequestIds.messageKeyOf(
        _messages[index],
      );
      var toolSession = toolCallHandler.createSession(
        initialUserMessage: messageForSend,
        userSentAt: turnSentAt,
        history: conversationHistory,
        accessToken: accessToken,
        discoveryContextKey: _activeChatId,
        baseSystemPrompt: systemPrompt,
        modelId: selectedModelId,
        toolCallingEnabled: widget.toolCallingEnabled,
        discoveryMode: widget.toolDiscoveryMode,
        skipIdentity: skipIdentity,
        nativeToolCalling: !kIsWeb,
      );
      toolSession.applyWorkspace(_resolveWorkspaceForCurrentChat());
      var initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
        toolSession,
      );

      // Capture chatId for this streaming operation
      final String chatIdForStream = _activeChatId!;

      // A long chat is compacted on a resend / regenerate too, the same way
      // a normal send does it (docs/GOTCHAS.md, "Chat compaction").
      if (index >= 1) {
        final compaction = await ChatCompactionRunner.beforeSend(
          messages: resendRows,
          end: index,
          chatId: chatIdForStream,
          modelId: modelIdToUse,
          providerSlug: providerToUse ?? 'openai',
          accessToken: accessToken,
          systemPrompt: initialSystemPrompt,
          tools: toolCallHandler.nativeToolDefinitions(toolSession),
          history: conversationHistory,
          pendingMessage: toolSession.firstPassMessage,
          buildHistory: buildResendHistory,
        );
        if (_isSendOperationCancelled(sendOperationId)) {
          return;
        }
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
          conversationHistory = await buildResendHistory(compactedRows);
          // The room the summary freed goes to the answer.
          resendMaxTokens =
              MessageCompositionService.resolveResponseTokenBudget(
                selectedModelId: modelIdToUse,
                apiHistory: conversationHistory,
                aiPromptContent: messageForSend,
                systemPrompt: systemPrompt,
              ).maxResponseTokens ??
              resendMaxTokens;
          toolSession = toolCallHandler.createSession(
            initialUserMessage: messageForSend,
            userSentAt: turnSentAt,
            history: conversationHistory,
            accessToken: accessToken,
            discoveryContextKey: chatIdForStream,
            baseSystemPrompt: systemPrompt,
            modelId: selectedModelId,
            toolCallingEnabled: widget.toolCallingEnabled,
            discoveryMode: widget.toolDiscoveryMode,
            skipIdentity: skipIdentity,
            nativeToolCalling: !kIsWeb,
          );
          toolSession.applyWorkspace(_resolveWorkspaceForCurrentChat());
          initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
            toolSession,
          );
        }
      }

      // Message-level auto-retry: if the final answer is empty after all
      // tool-loop retries, re-send the last user message once more.
      const int kMaxMessageLevelRetries = 1;
      int messageLevelRetries = 0;

      // Request idempotency: an outbox row armed its base for this turn (the
      // outbox sends a row through this Retry path); a Retry of a message
      // whose turn ended while the server still held it (`connection_lost`,
      // `request_pending`) asks with that turn's ids, so the server answers
      // from its record; other turns get a fresh `client_request_id` per
      // pass.
      final String requestBase =
          ClientRequestIds.take(chatIdForStream) ??
          ClientRequestIds.takeForRetry(chatIdForStream, turnMessageKey) ??
          ClientRequestIds.freshBase();
      // The usage stamped on this turn's answer is only what this turn
      // records, never the reply before it.
      ChatTurnStats.instance.beginTurn(chatIdForStream);

      // Accumulates display text across all streaming passes so that AI text
      // from earlier passes is never lost when a new pass begins.
      final accumulatedText = StringBuffer();
      // Ordered content blocks built across streaming passes.
      final contentBlocks = <ContentBlock>[];
      int previousToolCallCount = 0;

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

        final requestPayload = <String, dynamic>{
          'pass': currentPass + 1,
          'message': message,
          'history_count': history.length,
          'history': history,
          if (passSystemPrompt != null && passSystemPrompt.trim().isNotEmpty)
            'system_prompt': passSystemPrompt,
          if (passImages != null && passImages.isNotEmpty) 'images': passImages,
        };
        _appendDebugRequestForMessage(
          placeholderIndex,
          jsonEncode(requestPayload),
          chatIdForStream,
        );

        final eventStream = WebSocketChatService.sendStreamingChat(
          accessToken: accessToken,
          message: message,
          modelId: modelIdToUse,
          providerSlug: providerToUse ?? 'openai',
          history: history,
          systemPrompt: passSystemPrompt,
          maxTokens: resendMaxTokens,
          images: passImages,
          reasoningEffort: clampedReasoningEffort(modelIdToUse, providerToUse),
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
          // A retry REPLACES the last answer, so the host drops the turn being
          // retried instead of storing the same question again. Only the first
          // pass says so: the later passes of the same turn are continuations,
          // and telling the host to drop again would eat the turn this retry
          // just started.
          regenerate: isRegenerate && currentPass == 0,
        );

        await _streamingManager.startStream(
          chatId: chatIdForStream,
          messageIndex: placeholderIndex,
          stream: eventStream,
          onUpdate: (content, reasoning) {
            if (mounted &&
                isValidMessageIndex(placeholderIndex) &&
                _activeChatId == chatIdForStream) {
              // Structural, no text matching: the streamed content is the
              // model working (not the answer) whenever we're mid tool-loop
              // (a prior round already produced blocks) OR a tool-call token
              // has appeared in this round's stream. In those cases it stays
              // out of the answer body and folds into the round's reasoning on
              // completion. A plain round with no tool calls streams live.
              final isWorkingRound =
                  contentBlocks.isNotEmpty || hasToolCallStartMarker(content);
              final displayContent = isWorkingRound
                  ? ''
                  : stripToolCallBlocksForDisplay(content);
              final prefix = accumulatedText.toString();
              final fullDisplay = prefix.isEmpty
                  ? displayContent
                  : '$prefix$displayContent';

              // updateAiMessage already pins to the bottom, so pinning again
              // here jumped the list twice per chunk.
              updateAiMessage(
                placeholderIndex,
                fullDisplay,
                reasoning,
                activeChatId,
              );
            }
          },
          onComplete: (finalContent, finalReasoning, tps) {
            unawaited(
              (() async {
                final turnSignals = ToolTurnSignals.fromMeta(
                  _streamingManager.getLatestMeta(chatIdForStream),
                );
                final loopResult = await toolCallHandler
                    .processAssistantResponse(
                      session: toolSession,
                      content: finalContent,
                      reasoning: finalReasoning,
                      turnSignals: turnSignals,
                      // Native tool calls assembled server-side this pass;
                      // empty for a plain text turn / prompt-based fallback.
                      nativeToolCalls: _streamingManager.getNativeToolCalls(
                        chatIdForStream,
                      ),
                      onToolCallsUpdated: (toolCalls) {
                        _updateToolCallsForMessage(
                          placeholderIndex,
                          toolCalls,
                          chatIdForStream,
                        );
                      },
                    );

                if (loopResult.shouldContinue && loopResult.nextStep != null) {
                  final interimText = loopResult.interimContent?.trim() ?? '';

                  // Build content blocks for this completed pass.
                  final allToolCalls = loopResult.toolCalls;
                  final newToolCalls =
                      allToolCalls.length > previousToolCallCount
                      ? allToolCalls.sublist(previousToolCallCount)
                      : <ToolCall>[];
                  previousToolCallCount = allToolCalls.length;

                  final roundResult = RoundContentBlockService.buildRoundBlocks(
                    interimText: interimText,
                    providerReasoning: finalReasoning,
                    newToolCalls: newToolCalls,
                    interimBeforeToolCalls: loopResult.interimBeforeToolCalls,
                    // Never fold content into reasoning: reasoning is a
                    // toggleable channel, so folded prose vanishes when the user
                    // hides reasoning. The content channel is the answer and is
                    // always shown verbatim.
                  );
                  contentBlocks.addAll(roundResult.blocks);

                  // Append side-effect blocks produced by tools this round
                  // (e.g. a places lookup -> `<map>` block).
                  if (loopResult.producedBlocks.isNotEmpty) {
                    contentBlocks.addAll(loopResult.producedBlocks);
                  }

                  // Interim text is folded into reasoning above, so it must
                  // not accumulate into the answer field.

                  final contentBlocksJson = jsonEncode(
                    contentBlocks.map((b) => b.toJson()).toList(),
                  );

                  if (_activeChatId == chatIdForStream) {
                    final persistedInterim = accumulatedText.toString();
                    if (placeholderIndex >= 0 &&
                        placeholderIndex < _messages.length) {
                      _messages[placeholderIndex]['text'] = persistedInterim;
                      _messages[placeholderIndex]['reasoning'] = finalReasoning;
                      _messages[placeholderIndex]['contentBlocks'] =
                          contentBlocksJson;
                    }
                    if (mounted) {
                      setState(() {});
                    }
                    _persistChatWithId(chatIdForStream, commit: false);
                  } else {
                    _persistBackgroundAssistant(
                      chatIdForStream,
                      placeholderIndex,
                      {
                        'text': accumulatedText.toString(),
                        'reasoning': finalReasoning,
                        'contentBlocks': contentBlocksJson,
                      },
                      commit: false,
                    );
                  }

                  // Persist this pass's images before the loop moves on:
                  // the next pass builds its own tool-call list, so an image
                  // generated here would otherwise never reach storage.
                  await _processToolImages(
                    loopResult.toolCalls,
                    placeholderIndex,
                    chatIdForStream,
                  );

                  // Later passes carry the turn's images in its own history
                  // entry, not on the pass message (prompt cache, order).
                  final next = loopResult.nextStep!.withTurnImages(
                    imagesForResend,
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

                final resolvedContent = loopResult.finalContent ?? finalContent;
                final resolvedReasoning =
                    loopResult.finalReasoning ?? finalReasoning;

                // Message-level auto-retry: if the model returned an empty
                // response after all tool-loop retries, re-send the original
                // user message once more so the model gets a fresh chance.
                if (resolvedContent.trim().isEmpty &&
                    loopResult.inlineArtifacts.isEmpty &&
                    messageLevelRetries < kMaxMessageLevelRetries &&
                    mounted) {
                  messageLevelRetries++;

                  if (kDebugMode) {
                    debugPrint(
                      '[Desktop] Empty response after tool loop — '
                      'auto-retrying (attempt $messageLevelRetries/$kMaxMessageLevelRetries)',
                    );
                  }

                  toolSession = toolCallHandler.createSession(
                    initialUserMessage: messageForSend,
                    userSentAt: turnSentAt,
                    history: conversationHistory,
                    accessToken: accessToken,
                    discoveryContextKey: chatIdForStream,
                    baseSystemPrompt: systemPrompt,
                    modelId: selectedModelId,
                    toolCallingEnabled: widget.toolCallingEnabled,
                    discoveryMode: widget.toolDiscoveryMode,
                    skipIdentity: skipIdentity,
                    nativeToolCalling: !kIsWeb,
                  );

                  toolSession.applyWorkspace(_resolveWorkspaceForCurrentChat());
                  final retryPrompt = await toolCallHandler
                      .buildInitialSystemPrompt(toolSession);

                  contentBlocks.clear();
                  accumulatedText.clear();
                  previousToolCallCount = 0;

                  await Future<void>.delayed(const Duration(milliseconds: 500));
                  if (!mounted) return;

                  await startStreamPass(
                    message: toolSession.firstPassMessage,
                    history: conversationHistory,
                    passSystemPrompt: retryPrompt,
                    passImages: imagesForResend,
                    currentPass: currentPass + 1,
                  );
                  return;
                }

                final rawContent =
                    resolvedContent.isEmpty &&
                        loopResult.inlineArtifacts.isEmpty
                    ? 'The model returned an empty response. Tap resend on your last message to continue.'
                    : resolvedContent;

                // Prepend accumulated text from previous passes so nothing is lost.
                final effectiveContent = accumulatedText.isEmpty
                    ? rawContent
                    : '$accumulatedText$rawContent';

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

                // Process inline <artifact> tags emitted in assistant text.
                // Each tag becomes a synthetic artifact_manager ToolCall so
                // the existing inline-card render path picks it up, and the
                // tag is persisted via ArtifactStorageService (create or
                // rewrite) for version history.
                final syntheticArtifactCalls =
                    await ArtifactTagProcessor.processTags(
                      inlineArtifacts: loopResult.inlineArtifacts,
                      priorCalls: finalToolCalls,
                      chatId: chatIdForStream,
                    );
                if (syntheticArtifactCalls.isNotEmpty) {
                  finalToolCalls.addAll(syntheticArtifactCalls);
                }

                // Notify UI with finalized tool calls.
                if (finalToolCalls.isNotEmpty) {
                  _updateToolCallsForMessage(
                    placeholderIndex,
                    finalToolCalls,
                    chatIdForStream,
                  );
                }

                // Append side-effect blocks (e.g. a `<map>` block) produced
                // in the final-answer pass.
                if (loopResult.producedBlocks.isNotEmpty) {
                  contentBlocks.addAll(loopResult.producedBlocks);
                }

                // Build final content blocks.
                if (contentBlocks.isNotEmpty) {
                  // Only use the final pass's text for the text block —
                  // interim text from earlier passes is already in content
                  // blocks.
                  final finalText = stripToolCallBlocksForDisplay(rawContent)
                      .trim();
                  if (finalText.isNotEmpty) {
                    contentBlocks.add(ContentBlock.text(finalText));
                  }
                }
                final contentBlocksJson = contentBlocks.isNotEmpty
                    ? jsonEncode(contentBlocks.map((b) => b.toJson()).toList())
                    : null;

                // Persist tool-generated images to encrypted storage
                await _processToolImages(
                  loopResult.toolCalls,
                  placeholderIndex,
                  chatIdForStream,
                );

                if (_activeChatId == chatIdForStream) {
                  if (mounted) {
                    setState(() {
                      _isSending = false;
                    });
                  }
                  _finalizeAiMessage(
                    placeholderIndex,
                    effectiveContent,
                    reasoning: resolvedReasoning,
                    tps: tps,
                  );
                  if (contentBlocksJson != null &&
                      placeholderIndex >= 0 &&
                      placeholderIndex < _messages.length) {
                    _messages[placeholderIndex]['contentBlocks'] =
                        contentBlocksJson;
                  }
                  // Re-fold the answer variant now that content blocks are in
                  // place (they are written after _finalizeAiMessage on the
                  // desktop success path) so the archived active variant is
                  // complete. Guard the index: the tail can be truncated by an
                  // edit / resend / newChat() while _processToolImages and
                  // ArtifactTagProcessor.processTags are awaited above.
                  if (placeholderIndex >= 0 &&
                      placeholderIndex < _messages.length) {
                    foldRegenVariantOnto(_messages[placeholderIndex]);
                  }
                  _persistChatWithId(chatIdForStream);
                } else {
                  // Archive the discarded answer too (user switched to another
                  // chat mid-regenerate) via foldVariant, so a regenerate that
                  // finishes in the background keeps its pager.
                  _persistBackgroundAssistant(
                    chatIdForStream,
                    placeholderIndex,
                    {
                      'text': effectiveContent,
                      'reasoning': resolvedReasoning,
                      'contentBlocks': ?contentBlocksJson,
                      if (tps != null) 'tps': tps.toString(),
                      'usage': ?ChatTurnStats.instance
                          .usageOf(chatIdForStream)
                          ?.encode(),
                      // Empty clears the blocks of an earlier answer.
                      'signedReasoning':
                          ChatTurnStats.instance.signedReasoningOf(
                            chatIdForStream,
                          ) ??
                          '',
                    },
                    foldVariant: true,
                  );
                }
              })().catchError((Object error, StackTrace stackTrace) {
                if (kDebugMode) {
                  debugPrint(
                    '⚠️ [Desktop-Edit] onComplete async error: $error\n$stackTrace',
                  );
                }

                if (_activeChatId == chatIdForStream) {
                  if (mounted) {
                    setState(() {
                      _isSending = false;
                    });
                  }
                  _finalizeAiMessage(
                    placeholderIndex,
                    'Error: $error',
                    failed: true,
                  );
                  _persistChatWithId(chatIdForStream);
                } else {
                  _persistBackgroundAssistant(
                    chatIdForStream,
                    placeholderIndex,
                    {'text': 'Error: $error', 'reasoning': ''},
                  );
                }
              }),
            );
          },
          onError: (errorMessage, {String? code}) {
            // A server ref (tool result, turn or history image) is no longer
            // cached: clear the registry and send this pass again once, in
            // full. The same id: the error released it.
            if (_isCacheMiss(errorMessage, code) &&
                cacheMissRetries < _kMaxCacheMissRetries) {
              _streamingManager.takeInterruptedPartial(chatIdForStream);
              ToolResultCacheRegistry.instance.handleMiss();
              unawaited(
                startStreamPass(
                  message: message,
                  history: history,
                  passSystemPrompt: passSystemPrompt,
                  passImages: passImages,
                  turnHistoryIndex: turnHistoryIndex,
                  currentPass: currentPass,
                  cacheMissRetries: cacheMissRetries + 1,
                  passRequestId: requestId,
                ),
              );
              return;
            }
            // The socket died, or the answer is still being written: ask
            // again for the same id; the server answers from its record and
            // bills the pass once (bead chuk_chat-074s).
            if (_retryPassOnSameId(chatIdForStream, code, reconnectRetries)) {
              _streamingManager.takeInterruptedPartial(chatIdForStream);
              unawaited(() async {
                await Future<void>.delayed(reconnectBackoff(reconnectRetries));
                if (_isSendOperationCancelled(sendOperationId)) return;
                await startStreamPass(
                  message: message,
                  history: history,
                  passSystemPrompt: passSystemPrompt,
                  passImages: passImages,
                  turnHistoryIndex: turnHistoryIndex,
                  currentPass: currentPass,
                  cacheMissRetries: cacheMissRetries,
                  reconnectRetries: reconnectRetries + 1,
                  passRequestId: requestId,
                );
              }());
              return;
            }
            _keepTurnForRetry(
              chatIdForStream,
              code,
              turnMessageKey,
              requestBase,
            );
            // Text this turn had already written, plus the cut pass (idle
            // timeout, close without `done`). It stays above the error.
            final interruptedPartial = _streamingManager.takeInterruptedPartial(
              chatIdForStream,
            );
            final keptText = _keptTextOnError(
              accumulatedText.toString(),
              interruptedPartial,
            );
            if (errorMessage == '__PAYMENT_REQUIRED__') {
              final paymentMessage =
                  'You have used all free messages. Please subscribe to continue chatting.';
              if (_activeChatId == chatIdForStream) {
                _finalizeAiMessage(placeholderIndex, paymentMessage);
                if (mounted) {
                  setState(() {
                    _isSending = false;
                  });
                }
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

            final errorText = keptText.isEmpty
                ? 'Error: $errorMessage'
                : '$keptText\n\nError: $errorMessage';
            final errorBlocksJson = _errorContentBlocksJson(
              contentBlocks,
              interruptedPartial,
              errorMessage,
            );
            if (_activeChatId == chatIdForStream) {
              if (mounted) {
                setState(() {
                  _isSending = false;
                });
              }
              // The error blocks go in before the fold, so a regenerate's
              // archived variant keeps the interrupted text and error block.
              _finalizeAiMessage(
                placeholderIndex,
                errorText,
                contentBlocks: errorBlocksJson,
                failed: true,
                failureCode: code,
              );
              _persistChatWithId(chatIdForStream);
            } else {
              _persistBackgroundAssistant(chatIdForStream, placeholderIndex, {
                'text': errorText,
                'reasoning': '',
                'contentBlocks': ?errorBlocksJson,
              });
            }
          },
        );

        // Snapshot the current message list (with placeholder appended) so
        // getBackgroundMessages has an authoritative recovery source from
        // t=0. Only do this on the first pass — `_messages` may have been
        // mutated by the user switching chats by the time later tool-loop
        // passes start. The buffer overlay applies live tokens on top, so
        // one snapshot at start is enough for the duration of the turn.
        if (currentPass == 0 && _activeChatId == chatIdForStream) {
          _streamingManager.setBackgroundMessages(
            chatIdForStream,
            _messages.map((m) => Map<String, dynamic>.from(m)).toList(),
          );
        }
      }

      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      try {
        await startStreamPass(
          message: toolSession.firstPassMessage,
          history: conversationHistory,
          passSystemPrompt: initialSystemPrompt,
          passImages: imagesForResend,
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Streaming error: $e');
        }
        _finalizeAiMessage(placeholderIndex, 'Error: $e', failed: true);
        if (mounted) {
          setState(() {
            _isSending = false;
          });
        }
        _persistChatWithId(chatIdForStream);
      }
    } finally {
      _clearSendOperation(sendOperationId);
    }
  }

  String _extractResendUserQueryFromDisplayText(
    String displayText,
    List<AttachedFile> attachedFiles,
  ) => ChatUiHelpers.extractResendUserQuery(displayText, attachedFiles);

  String _buildResendUserPrompt(
    String userQuery,
    List<AttachedFile> attachedFiles,
  ) => ChatUiHelpers.buildResendUserPrompt(userQuery, attachedFiles);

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
    if (_messages.isEmpty) {
      return;
    }
    final lastMessage = _messages.last;
    if (lastMessage['sender'] != 'ai' && lastMessage['sender'] != 'assistant') {
      return;
    }
    // A voice task whose answer the reader stopped: report it as failed.
    _voice?.failTurn(_activeChatId, _messages.length - 1);

    final updatedLastMessage = Map<String, String>.from(lastMessage);
    final currentText = updatedLastMessage['text'] ?? '';
    if (currentText.isEmpty || currentText == 'Thinking...') {
      updatedLastMessage['text'] = '[Cancelled]';
    } else if (!currentText.contains('[Response cancelled]')) {
      updatedLastMessage['text'] = '$currentText\n\n[Response cancelled]';
    }
    _messages[_messages.length - 1] = updatedLastMessage;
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
        _isSending = false;
        _markLastAssistantMessageCancelled();
      });
    } else {
      _isSending = false;
      _markLastAssistantMessageCancelled();
    }

    if (_activeChatId != null) {
      _persistChatWithId(_activeChatId!);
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
    final String? id = _activeChatId;
    if (id == null) return;
    await _streamingManager.cancelStream(id);
    _activeSendOperationId = null;
    AgentsChatTransport.markSideSend(id);
    if (!mounted) return;
    setState(() {
      _isSending = false;
      if (_messages.isNotEmpty) {
        final Map<String, String> last = _messages.last;
        if ((last['sender'] ?? 'ai') != 'user' &&
            (last['text'] ?? '').trim().isEmpty) {
          _messages.removeLast();
        }
      }
    });
  }

  Future<void> _cancelStream() async {
    if (_activeChatId != null && _isStreaming) {
      if (kDebugMode) {
        debugPrint('Cancelling stream for chat $_activeChatId...');
      }
      // The user pressed Stop. The transport sends the `stop` frame on this
      // declared intent only — a subscription that is merely cancelled (a page
      // teardown, a reconnect, the next stream replacing this one) must leave
      // the host's run alone (bead cowork-gnr8).
      WebSocketChatService.declareStopIntent(_activeChatId!);
      await _streamingManager.cancelStream(_activeChatId!);

      if (!mounted) return;

      setState(() {
        _isSending = false;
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
    _cancelPendingMessage();

    if (_isStreaming) {
      // Stream is active - cancel via existing method
      await _cancelStream();
    } else if (_isSending) {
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
      _voice?.completeTurn(chatId, placeholderIndex, voiceText);
    }
    List<Map<String, dynamic>>? messages = _streamingManager
        .getBackgroundMessages(chatId);
    final bool fromSnapshot = messages != null;

    // Fallback: no live snapshot for this turn. Rebuild the list from the
    // persisted chat so the finished answer still lands instead of vanishing.
    if (messages == null) {
      final stored = ChatStorageService.getChatById(chatId);
      if (stored != null && stored.messages.isNotEmpty) {
        messages = stored.messages
            .map((m) => Map<String, dynamic>.from(_messageToRawMap(m)))
            .toList();
      }
    }
    if (messages == null || messages.isEmpty) {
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
    final List<Map<String, dynamic>> target = messages;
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

  /// The text to keep above a stream error: what earlier passes of the turn
  /// wrote ([accumulated]) plus the cut pass ([interruptedPartial], raw, with
  /// tool-call markup), or empty when there is none.
  /// One replay of a pass after a server `cache_miss`; after the registry
  /// is cleared no ref goes up, so a second miss cannot happen.
  static const int _kMaxCacheMissRetries = 1;

  bool _isCacheMiss(String errorMessage, String? code) =>
      code == kCacheMissErrorCode || errorMessage.contains(kCacheMissErrorCode);

  String _keptTextOnError(String accumulated, String? interruptedPartial) {
    final partial = stripToolCallBlocksForDisplay(interruptedPartial ?? '');
    return '$accumulated$partial'.trim();
  }

  /// The content blocks to store for a turn a stream error cut off, or null
  /// when the turn has none. [blocks] gets one text block with the cut pass
  /// ([interruptedPartial], raw) and the error, so the bubble shows them in
  /// content-block mode too. Earlier passes are already in [blocks].
  String? _errorContentBlocksJson(
    List<ContentBlock> blocks,
    String? interruptedPartial,
    String errorMessage,
  ) {
    final withNote = RoundContentBlockService.withInterruptionNote(
      blocks,
      interruptedText: stripToolCallBlocksForDisplay(interruptedPartial ?? ''),
      errorNote: 'Error: $errorMessage',
    );
    if (withNote == null) return null;
    return jsonEncode(withNote.map((b) => b.toJson()).toList());
  }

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
  }) async {
    // CHAT-80: the agent still works on the last message. This one is
    // answered next to it, at once: no queue in an Agents thread.
    if (voiceText == null &&
        continuationIndex == null &&
        _sendsNextToWork &&
        (_isStreaming || _isSending || _activeSendOperationId != null) &&
        composerController.text.trim().isNotEmpty) {
      await _detachForSideSend();
    }
    if (_activeSendOperationId != null) {
      showSnackBar('Please wait');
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
            setState(() => _followUps.enqueue(text));
          } else {
            _followUps.enqueue(text);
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
          ? TurnContinuation.inputFor(_activeChatId)
          : (voiceText ?? composerController.text.trim());

      // Use MessageCompositionService to prepare the message
      List<Map<String, dynamic>> apiHistory = isContinuation
          ? await ChatHistoryBuilder.build(
              messages: continuationHistoryMessages!,
              pendingUserText: originalUserInput,
              includeRecentImages: widget.includeRecentImagesInHistory,
              includeAllImages: widget.includeAllImagesInHistory,
              includeReasoning: widget.includeReasoningInHistory,
              includeToolResults: widget.includeToolResultsInHistory,
            )
          : await _buildApiHistoryWithPendingMessage(originalUserInput);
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
      final String aiPromptContent = result.aiPromptContent!;
      final String accessToken = result.accessToken!;
      final String providerSlug = result.providerSlug!;
      final int maxResponseTokens = result.maxResponseTokens!;
      final String? systemPrompt = result.effectiveSystemPrompt;
      final workspaceForChat = _resolveWorkspaceForCurrentChat();
      final skipIdentity =
          workspaceForChat != null && !workspaceForChat.memoryEnabled;
      final List<String>? imageDataUrls = result.images;

      final bool hasAttachments =
          !isContinuation &&
          voiceText == null &&
          _fileHandler.attachedFiles.any(
            (f) => f.markdownContent != null || f.encryptedImagePath != null,
          );

      final bool firstMessageInChat = _messages.isEmpty;

      // CRITICAL FIX: Sync _activeChatId with widget.selectedChatId if out of sync
      // This handles cases where _activeChatId was cleared but user is still on existing chat
      if (_activeChatId == null && widget.selectedChatId != null) {
        _activeChatId = widget.selectedChatId;
        if (kDebugMode) {
          debugPrint('');
        }
        if (kDebugMode) {
          debugPrint(
            '┌─────────────────────────────────────────────────────────────',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '│ ⚠️ [SEND-DESKTOP] SYNCED _activeChatId with widget.selectedChatId',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '│ ⚠️ [SEND-DESKTOP] _activeChatId was null, now: $_activeChatId',
          );
        }
        if (kDebugMode) {
          debugPrint(
            '└─────────────────────────────────────────────────────────────',
          );
        }
      }

      // Generate chat ID ONCE at the start for truly NEW chats only
      // This prevents race conditions where multiple persistChat calls
      // each generate their own UUID before the first one completes
      if (_activeChatId == null) {
        _activeChatId = _uuid.v4();
        if (kDebugMode) {
          debugPrint(
            '🔗 [SEND-DESKTOP] Generated chat id for new chat: $_activeChatId',
          );
        }
        if (kDebugMode) {
          debugPrint('');
          debugPrint(
            '┌─────────────────────────────────────────────────────────────',
          );
          debugPrint(
            '│ 🆔 [SEND-DESKTOP] PRE-GENERATED Chat ID: $_activeChatId',
          );
          debugPrint(
            '│ 🆔 [SEND-DESKTOP] This ID will be used for all persist calls',
          );
          debugPrint(
            '└─────────────────────────────────────────────────────────────',
          );
        }

        // Link new chat to workspace if one is pending
        if (_pendingWorkspaceId != null) {
          final workspaceId = _pendingWorkspaceId!;
          _pendingWorkspaceId = null;
          // Fire-and-forget — the link is created in the background
          unawaited(
            WorkspaceStorageService.linkChatToWorkspace(
              workspaceId,
              _activeChatId!,
            ).catchError((error) {
              if (kDebugMode) {
                debugPrint(
                  '⚠️ [SEND-DESKTOP] Failed to link chat to workspace: $error',
                );
              }
            }),
          );
          if (kDebugMode) {
            debugPrint(
              '🤖 [SEND-DESKTOP] Linked chat to workspace $workspaceId',
            );
          }
        }
      }

      // Keep builtin tools (artifact_manager, typst_compile) pointing at
      // this chat for the entire send. Without this, the very first
      // turn of a freshly-created chat races the parent widget's
      // `selectedChatId` propagation and `artifact_manager` aborts with
      // "No active chat". Applies to normal send AND resend paths.
      if (_activeChatId != null) {
        ChatStorageService.activeMessageChatId = _activeChatId;
        ChatStorageService.selectedChatId ??= _activeChatId;
        if (kDebugMode) {
          debugPrint(
            '🔗 [SEND-DESKTOP] ChatStorageService.activeMessageChatId = $_activeChatId (selectedChatId=${ChatStorageService.selectedChatId})',
          );
        }
      }

      if (isContinuation && !NetworkStatusService.isOnline) {
        ChatStorageService.isMessageOperationInProgress = false;
        showSnackBar('You are offline. Please check your connection.');
        return;
      }
      if (isContinuation &&
          (continuationIndex < 0 || continuationIndex >= _messages.length)) {
        ChatStorageService.isMessageOperationInProgress = false;
        return;
      }

      int placeholderIndex = -1;
      setState(() {
        if (isContinuation) {
          final message = Map<String, String>.from(_messages[continuationIndex])
            ..remove('status')
            ..remove('generationMs')
            ..['startedAt'] = DateTime.now().toIso8601String();
          _messages[continuationIndex] = message;
          _isSending = true;
          placeholderIndex = continuationIndex;
          return;
        }

        // Store message with images and attachments (if any)
        final userMessage = {
          'sender': 'user',
          'text': displayMessageText,
          'reasoning': '',
          'modelId': modelIdForSend,
          'provider': providerSlug,
          // The wall time the reader sent it, so the bubble can carry a clock.
          'sentAt': DateTime.now().toIso8601String(),
          'startedAt': DateTime.now().toIso8601String(),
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
        final documentAttachments =
            (voiceText == null
                    ? _fileHandler.attachedFiles
                    : const <AttachedFile>[])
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
        if (voiceText == null && _fileHandler.attachedFiles.isNotEmpty) {
          userMessage['attachedFilesJson'] = jsonEncode(
            _fileHandler.attachedFiles.map((f) => f.toJson()).toList(),
          );
          if (kDebugMode) {
            debugPrint(
              '💾 [AttachmentDebug] Storing ${_fileHandler.attachedFiles.length} attached files for resend',
            );
          }
        }

        _messages.add(userMessage);
        // Mark this message so its list item flies up on entrance.
        _flyInKey = ChatUiHelpers.stableUiKey(userMessage, _uuid);
        if (kDebugMode) {
          debugPrint(
            '💾 [MessageDebug] Message added to _messages list. Total messages: ${_messages.length}',
          );
        }

        if (voiceText == null) {
          composerController.clear();
          // The text is a message now; a send the outbox refuses puts it
          // back and the listener keeps it as the draft again.
          if (_draftsOn) unawaited(_draftAutosave.sent(_activeChatId));
        }
        _isSending = true;
        if (hasAttachments) {
          _fileHandler.attachedFiles.clear();
        }
        _messages.add({
          'sender': 'ai',
          'text': 'Thinking...',
          'reasoning': '',
          'modelId': modelIdForSend,
          'provider': providerSlug,
          'startedAt': DateTime.now().toIso8601String(),
          'sentAt': DateTime.now().toIso8601String(),
        });
        placeholderIndex = _messages.length - 1;
      });

      // ── Offline short-circuit ──────────────────────────────────────
      // If we're offline at send time, enqueue the payload, flip the user
      // bubble to "pending", remove the "Thinking..." placeholder, persist
      // and bail out before contacting the WebSocket.  The retry manager
      // will replay the send once connectivity returns.
      if (OfflineSendBridge.mustQueue(
        _activeChatId!,
        imagePaths: imageDataUrls,
      )) {
        final userMsgIndex = placeholderIndex - 1;
        final enqueued = await _enqueueOfflineSend(
          chatId: _activeChatId!,
          userMsgIndex: userMsgIndex,
          placeholderIndex: placeholderIndex,
          messageText: aiPromptContent,
          displayText: displayMessageText,
          providerSlug: providerSlug,
          systemPrompt: systemPrompt,
          imagesJson: imageDataUrls != null && imageDataUrls.isNotEmpty
              ? jsonEncode(imageDataUrls)
              : null,
          maxTokens: maxResponseTokens,
          reasoningEffort: clampedReasoningEffort(modelIdForSend, providerSlug),
          kick: NetworkStatusService.isOnline,
        );
        ChatStorageService.isMessageOperationInProgress = false;
        if (enqueued) return;
        // Enqueue failed — flip the user message to failed, drop placeholder,
        // notify the user. They can retry manually.
        if (mounted) {
          setState(() {
            if (userMsgIndex >= 0 && userMsgIndex < _messages.length) {
              _messages[userMsgIndex]['status'] = 'failed';
              _messages[userMsgIndex]['lastError'] = 'Failed to queue message';
            }
            if (placeholderIndex >= 0 &&
                placeholderIndex < _messages.length &&
                _messages[placeholderIndex]['text'] == 'Thinking...') {
              _messages.removeAt(placeholderIndex);
            }
            _isSending = false;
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
        _persistChatWithId(_activeChatId!);
        return;
      }

      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      if (firstMessageInChat) _animCtrl.forward();
      scrollChatToBottom(force: true);
      if (voiceText == null) {
        Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
      }

      // Capture chatId for this streaming operation - ensures correct persistence even if user switches chats
      final String chatIdForStream = _activeChatId!;

      // An artifact can arrive before the first two-second autosave. As on
      // mobile, keep the real user message locally before starting the turn.
      // The persistence handler filters out the assistant placeholder.
      if (firstMessageInChat && !ChatOrigin.isAgentsThread(chatIdForStream)) {
        await persistenceHandler.persistChat(
          messages: _messages,
          chatId: chatIdForStream,
          waitForCompletion: true,
          commit: false,
        );
        if (_isSendOperationCancelled(sendOperationId)) return;
        if (!mounted || _activeChatId != chatIdForStream) {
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
        // If user switched, _messages belongs to a different chat!
        if (_activeChatId == chatIdForStream) {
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

      // The chat picks the tool loop: the host's fold for an Agents thread,
      // upstream's client-side loop for a chuk_chat chat.
      final ToolCallHandler toolCallHandler = ToolCallHandler.forChat(
        chatIdForStream,
      );
      // The user message's stored send time: its `[Sent: …]` line.
      final String? turnSentAt = isContinuation
          ? null
          : _messages[placeholderIndex - 1]['sentAt'];
      var toolSession = toolCallHandler.createSession(
        initialUserMessage: aiPromptContent,
        userSentAt: turnSentAt,
        history: apiHistory,
        accessToken: accessToken,
        discoveryContextKey: chatIdForStream,
        baseSystemPrompt: systemPrompt,
        modelId: modelIdForSend,
        toolCallingEnabled: widget.toolCallingEnabled,
        discoveryMode: widget.toolDiscoveryMode,
        skipIdentity: skipIdentity,
        nativeToolCalling: !kIsWeb,
      );
      toolSession.applyWorkspace(_resolveWorkspaceForCurrentChat());
      var initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
        toolSession,
      );

      // Long chat: summarize the older turns first (docs/GOTCHAS.md, "Chat
      // compaction"). Replaces the old hard "Too much context" stop. A
      // continue compacts a copy of its history rows (they end with the
      // answer it continues) and then puts the summary on the chat's own
      // row at the same index.
      if (placeholderIndex >= 1) {
        // Copied now (the summary request takes seconds and the screen may
        // switch to another chat meanwhile): the summary goes onto this
        // copy, and the history is rebuilt from it.
        final List<Map<String, String>> compactRows = isContinuation
            ? <Map<String, String>>[
                for (final m
                    in continuationHistoryMessages ??
                        const <Map<String, String>>[])
                  Map<String, String>.from(m),
              ]
            : <Map<String, String>>[
                for (final m in _messages.take(placeholderIndex - 1))
                  Map<String, String>.from(m),
              ];
        final int end = compactRows.length;
        Future<List<Map<String, dynamic>>> buildSendHistory(
          List<Map<String, String>> rows, [
          List<int>? starts,
        ]) => ChatHistoryBuilder.build(
          messages: rows,
          pendingUserText: originalUserInput,
          includeRecentImages: widget.includeRecentImagesInHistory,
          includeAllImages: widget.includeAllImagesInHistory,
          includeReasoning: widget.includeReasoningInHistory,
          includeToolResults: widget.includeToolResultsInHistory,
          messageStarts: starts,
        );
        final compaction = await ChatCompactionRunner.beforeSend(
          messages: compactRows,
          end: end,
          chatId: chatIdForStream,
          modelId: modelIdForSend,
          providerSlug: providerSlug,
          accessToken: accessToken,
          systemPrompt: initialSystemPrompt,
          tools: toolCallHandler.nativeToolDefinitions(toolSession),
          history: apiHistory,
          pendingMessage: toolSession.firstPassMessage,
          buildHistory: buildSendHistory,
          // A continue: the answer it continues (the last row) is measured
          // again after the summary.
          madeAt: isContinuation ? end - 1 : end,
        );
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
          apiHistory = await buildSendHistory(compactedRows);
          toolSession = toolCallHandler.createSession(
            initialUserMessage: aiPromptContent,
            userSentAt: turnSentAt,
            history: apiHistory,
            accessToken: accessToken,
            discoveryContextKey: chatIdForStream,
            baseSystemPrompt: systemPrompt,
            modelId: modelIdForSend,
            toolCallingEnabled: widget.toolCallingEnabled,
            discoveryMode: widget.toolDiscoveryMode,
            skipIdentity: skipIdentity,
            nativeToolCalling: !kIsWeb,
          );
          toolSession.applyWorkspace(_resolveWorkspaceForCurrentChat());
          initialSystemPrompt = await toolCallHandler.buildInitialSystemPrompt(
            toolSession,
          );
        }
      }

      if (_isSendOperationCancelled(sendOperationId)) {
        return;
      }

      // Message-level auto-retry for the second streaming path.
      const int kMaxMessageLevelRetries2 = 1;
      int messageLevelRetries2 = 0;

      // Request idempotency: a fresh `client_request_id` per pass, or ids
      // derived from an outbox row that armed its base for this chat.
      final String requestBase =
          ClientRequestIds.take(chatIdForStream) ??
          ClientRequestIds.freshBase();
      // The message this turn answers (none for a continue): a Retry of it
      // after the server kept the turn reuses [requestBase].
      final String? turnMessageKey = isContinuation
          ? null
          : ClientRequestIds.messageKeyOf(
              placeholderIndex >= 1 && placeholderIndex - 1 < _messages.length
                  ? _messages[placeholderIndex - 1]
                  : null,
            );
      // The usage stamped on this turn's answer is only what this turn
      // records, never the reply before it.
      ChatTurnStats.instance.beginTurn(chatIdForStream);

      // Accumulates display text across all streaming passes so that AI text
      // from earlier passes is never lost when a new pass begins.
      final String continuationText = (continuePriorText ?? '').trimRight();
      final accumulatedText2 = StringBuffer(continuationText);
      // Ordered content blocks built across streaming passes.
      final priorContentBlockSeed = List<ContentBlock>.from(
        continuePriorContentBlocks ?? const <ContentBlock>[],
      );
      if (priorContentBlockSeed.isEmpty && continuationText.isNotEmpty) {
        priorContentBlockSeed.add(ContentBlock.text(continuationText));
      }
      final contentBlocks2 = List<ContentBlock>.from(priorContentBlockSeed);
      final int priorContentBlockCount = contentBlocks2.length;
      int previousToolCallCount2 = 0;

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

        final requestPayload = <String, dynamic>{
          'pass': currentPass + 1,
          'message': message,
          'history_count': history.length,
          'history': history,
          if (passSystemPrompt != null && passSystemPrompt.trim().isNotEmpty)
            'system_prompt': passSystemPrompt,
          if (passImages != null && passImages.isNotEmpty) 'images': passImages,
        };
        _appendDebugRequestForMessage(
          placeholderIndex,
          jsonEncode(requestPayload),
          chatIdForStream,
        );

        final stream = WebSocketChatService.sendStreamingChat(
          accessToken: accessToken,
          message: message,
          modelId: modelIdForSend,
          providerSlug: providerSlug,
          history: history.isEmpty ? null : history,
          systemPrompt: passSystemPrompt,
          maxTokens: maxResponseTokens,
          images: passImages,
          reasoningEffort: clampedReasoningEffort(modelIdForSend, providerSlug),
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
          // "Continue generating" with no written request: the server goes
          // on with the cut answer (turn_continuation.dart).
          retryKind: isContinuation && originalUserInput.isEmpty
              ? TurnContinuation.retryKind
              : null,
        );

        await _streamingManager.startStream(
          chatId: chatIdForStream,
          messageIndex: placeholderIndex,
          stream: stream,
          onUpdate: (content, reasoning) {
            if (mounted && _activeChatId == chatIdForStream) {
              // Structural working-round suppression (see site above): keep
              // mid-loop / tool-call content out of the answer body.
              final isWorkingRound =
                  contentBlocks2.length > priorContentBlockCount ||
                  hasToolCallStartMarker(content);
              final streamedContent = isWorkingRound
                  ? ''
                  : stripToolCallBlocksForDisplay(content);
              final displayContent = '$continuationText$streamedContent';
              if (placeholderIndex >= 0 &&
                  placeholderIndex < _messages.length) {
                _messages[placeholderIndex]['text'] = displayContent;
                _messages[placeholderIndex]['reasoning'] = reasoning;
              }
              updateAiMessage(
                placeholderIndex,
                displayContent,
                reasoning,
                activeChatId,
              );
            }
          },
          onComplete: (finalContent, finalReasoning, tps) {
            unawaited(
              (() async {
                if (kDebugMode) {
                  debugPrint('Stream completed for chat $chatIdForStream');
                }

                try {
                  final turnSignals = ToolTurnSignals.fromMeta(
                    _streamingManager.getLatestMeta(chatIdForStream),
                  );
                  final loopResult = await toolCallHandler
                      .processAssistantResponse(
                        session: toolSession,
                        content: finalContent,
                        reasoning: finalReasoning,
                        turnSignals: turnSignals,
                        // Native tool calls assembled server-side this pass;
                        // empty for a plain text turn / prompt-based fallback.
                        nativeToolCalls: _streamingManager.getNativeToolCalls(
                          chatIdForStream,
                        ),
                        onToolCallsUpdated: (toolCalls) {
                          _updateToolCallsForMessage(
                            placeholderIndex,
                            toolCalls,
                            chatIdForStream,
                          );
                        },
                      );

                  if (loopResult.shouldContinue &&
                      loopResult.nextStep != null) {
                    final interimText = loopResult.interimContent?.trim() ?? '';

                    // Build content blocks for this completed pass.
                    final allToolCalls = loopResult.toolCalls;
                    final newToolCalls =
                        allToolCalls.length > previousToolCallCount2
                        ? allToolCalls.sublist(previousToolCallCount2)
                        : <ToolCall>[];
                    previousToolCallCount2 = allToolCalls.length;

                    final roundResult =
                        RoundContentBlockService.buildRoundBlocks(
                          interimText: interimText,
                          providerReasoning: finalReasoning,
                          newToolCalls: newToolCalls,
                          interimBeforeToolCalls:
                              loopResult.interimBeforeToolCalls,
                          // Never fold content into reasoning; see site above.
                        );
                    contentBlocks2.addAll(roundResult.blocks);

                    // Append side-effect blocks (e.g. a `<map>` block)
                    // produced by tools this round.
                    if (loopResult.producedBlocks.isNotEmpty) {
                      contentBlocks2.addAll(loopResult.producedBlocks);
                    }

                    // Interim text folded into reasoning — do not accumulate
                    // it into the answer field.

                    final contentBlocksJson = jsonEncode(
                      contentBlocks2.map((b) => b.toJson()).toList(),
                    );

                    if (_activeChatId == chatIdForStream) {
                      if (placeholderIndex >= 0 &&
                          placeholderIndex < _messages.length) {
                        _messages[placeholderIndex]['text'] = '';
                        _messages[placeholderIndex]['reasoning'] =
                            finalReasoning;
                        _messages[placeholderIndex]['contentBlocks'] =
                            contentBlocksJson;
                      }
                      if (mounted) {
                        setState(() {});
                      }
                      _persistChatWithId(chatIdForStream, commit: false);
                    } else {
                      _persistBackgroundAssistant(
                        chatIdForStream,
                        placeholderIndex,
                        {
                          'text': '',
                          'reasoning': finalReasoning,
                          'contentBlocks': contentBlocksJson,
                        },
                        commit: false,
                      );
                    }

                    // Same as the pass above: images are written to
                    // storage per pass, not only at the end of the turn.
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

                  _autoSaveTimer?.cancel();
                  ChatStorageService.isMessageOperationInProgress = false;
                  if (kDebugMode) {
                    debugPrint(
                      '🔓 [SendMessage] GLOBAL LOCK RELEASED (stream done)',
                    );
                  }

                  final resolvedContent =
                      loopResult.finalContent ?? finalContent;
                  final resolvedReasoning =
                      loopResult.finalReasoning ?? finalReasoning;

                  // Message-level auto-retry: if the model returned empty.
                  if (resolvedContent.trim().isEmpty &&
                      loopResult.inlineArtifacts.isEmpty &&
                      messageLevelRetries2 < kMaxMessageLevelRetries2 &&
                      mounted) {
                    messageLevelRetries2++;

                    if (kDebugMode) {
                      debugPrint(
                        '[Desktop-Send] Empty response — auto-retrying '
                        '(attempt $messageLevelRetries2/$kMaxMessageLevelRetries2)',
                      );
                    }

                    toolSession = toolCallHandler.createSession(
                      initialUserMessage: aiPromptContent,
                      userSentAt: turnSentAt,
                      history: apiHistory,
                      accessToken: accessToken,
                      discoveryContextKey: chatIdForStream,
                      baseSystemPrompt: systemPrompt,
                      modelId: modelIdForSend,
                      toolCallingEnabled: widget.toolCallingEnabled,
                      discoveryMode: widget.toolDiscoveryMode,
                      skipIdentity: skipIdentity,
                      nativeToolCalling: !kIsWeb,
                    );

                    toolSession.applyWorkspace(
                      _resolveWorkspaceForCurrentChat(),
                    );
                    final retryPrompt = await toolCallHandler
                        .buildInitialSystemPrompt(toolSession);

                    contentBlocks2
                      ..clear()
                      ..addAll(priorContentBlockSeed);
                    accumulatedText2.clear();
                    accumulatedText2.write(continuationText);
                    previousToolCallCount2 = 0;

                    await Future<void>.delayed(
                      const Duration(milliseconds: 500),
                    );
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

                  final rawContent =
                      resolvedContent.isEmpty &&
                          loopResult.inlineArtifacts.isEmpty
                      ? 'The model returned an empty response. Tap resend on your last message to continue.'
                      : resolvedContent;

                  // Prepend accumulated text from previous passes so nothing is lost.
                  final effectiveContent = accumulatedText2.isEmpty
                      ? rawContent
                      : '$accumulatedText2$rawContent';

                  // Defensive: finalize stale tool calls.
                  final finalToolCalls = loopResult.toolCalls.toList();
                  finalizeStaleToolCalls(finalToolCalls);
                  for (final block in contentBlocks2) {
                    if (block.type == ContentBlockType.toolCalls &&
                        block.toolCalls != null) {
                      finalizeStaleToolCalls(block.toolCalls!);
                    }
                  }

                  // Process inline <artifact> tags emitted in assistant text.
                  // Each tag becomes a synthetic artifact_manager ToolCall so
                  // the existing inline-card render path picks it up, and
                  // the tag is persisted via ArtifactStorageService (create
                  // or rewrite) for version history.
                  final syntheticArtifactCalls =
                      await ArtifactTagProcessor.processTags(
                        inlineArtifacts: loopResult.inlineArtifacts,
                        priorCalls: finalToolCalls,
                        chatId: chatIdForStream,
                      );
                  if (syntheticArtifactCalls.isNotEmpty) {
                    finalToolCalls.addAll(syntheticArtifactCalls);
                  }

                  if (finalToolCalls.isNotEmpty) {
                    _updateToolCallsForMessage(
                      placeholderIndex,
                      finalToolCalls,
                      chatIdForStream,
                    );
                  }

                  // Append side-effect blocks (e.g. a `<map>` block) produced
                  // in the final-answer pass.
                  if (loopResult.producedBlocks.isNotEmpty) {
                    contentBlocks2.addAll(loopResult.producedBlocks);
                  }

                  // Build final content blocks.
                  if (contentBlocks2.isNotEmpty) {
                    // Only use the final pass's text for the text block —
                    // interim text from earlier passes is already in content
                    // blocks.
                    final finalText = stripToolCallBlocksForDisplay(rawContent)
                        .trim();
                    if (finalText.isNotEmpty) {
                      contentBlocks2.add(ContentBlock.text(finalText));
                    }
                  }
                  final contentBlocksJson = contentBlocks2.isNotEmpty
                      ? jsonEncode(
                          contentBlocks2.map((b) => b.toJson()).toList(),
                        )
                      : null;

                  // Persist tool-generated images to encrypted storage
                  await _processToolImages(
                    loopResult.toolCalls,
                    placeholderIndex,
                    chatIdForStream,
                  );

                  if (_activeChatId == chatIdForStream) {
                    if (placeholderIndex >= 0 &&
                        placeholderIndex < _messages.length) {
                      _messages[placeholderIndex]['text'] = effectiveContent;
                      _messages[placeholderIndex]['reasoning'] =
                          resolvedReasoning;
                      if (contentBlocksJson != null) {
                        _messages[placeholderIndex]['contentBlocks'] =
                            contentBlocksJson;
                      }
                      if (tps != null) {
                        _messages[placeholderIndex]['tps'] = tps.toString();
                      }
                      final String? usageStored = ChatTurnStats.instance
                          .usageOf(chatIdForStream)
                          ?.encode();
                      if (usageStored != null) {
                        _messages[placeholderIndex]['usage'] = usageStored;
                      }
                      // The answer's signed reasoning (reasoning_replay.dart).
                      ChatTurnStats.instance.stampSignedReasoning(
                        _messages[placeholderIndex],
                        chatIdForStream,
                      );
                    }
                    if (mounted) {
                      setState(() {
                        _isSending = false;
                      });
                    }
                    _finalizeAiMessage(
                      placeholderIndex,
                      effectiveContent,
                      reasoning: resolvedReasoning,
                      tps: tps,
                    );
                    _persistChatWithId(chatIdForStream);
                  } else {
                    _persistBackgroundAssistant(
                      chatIdForStream,
                      placeholderIndex,
                      {
                        'text': effectiveContent,
                        'reasoning': resolvedReasoning,
                        'contentBlocks': ?contentBlocksJson,
                        if (tps != null) 'tps': tps.toString(),
                        'usage': ?ChatTurnStats.instance
                            .usageOf(chatIdForStream)
                            ?.encode(),
                        // Empty clears the blocks of an earlier answer.
                        'signedReasoning':
                            ChatTurnStats.instance.signedReasoningOf(
                              chatIdForStream,
                            ) ??
                            '',
                      },
                    );
                  }
                } catch (error) {
                  _autoSaveTimer?.cancel();
                  ChatStorageService.isMessageOperationInProgress = false;

                  final errorText = 'Error: $error';
                  if (_activeChatId == chatIdForStream) {
                    if (mounted) {
                      setState(() {
                        _isSending = false;
                      });
                    }
                    _finalizeAiMessage(
                      placeholderIndex,
                      errorText,
                      failed: true,
                    );
                    _persistChatWithId(chatIdForStream);
                  } else {
                    _persistBackgroundAssistant(
                      chatIdForStream,
                      placeholderIndex,
                      {'text': errorText},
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
            // A server ref is no longer cached: clear the registry and send
            // this pass again once, in full, under the same id.
            if (_isCacheMiss(errorMessage, code) &&
                cacheMissRetries < _kMaxCacheMissRetries) {
              _streamingManager.takeInterruptedPartial(chatIdForStream);
              ToolResultCacheRegistry.instance.handleMiss();
              await startStreamPass(
                message: message,
                history: history,
                passSystemPrompt: passSystemPrompt,
                passImages: passImages,
                turnHistoryIndex: turnHistoryIndex,
                currentPass: currentPass,
                cacheMissRetries: cacheMissRetries + 1,
                passRequestId: requestId,
              );
              return;
            }
            // The socket died, or the answer is still being written: ask
            // again for the same id; the server answers from its record and
            // bills the pass once (bead chuk_chat-074s).
            if (_retryPassOnSameId(chatIdForStream, code, reconnectRetries)) {
              _streamingManager.takeInterruptedPartial(chatIdForStream);
              await Future<void>.delayed(reconnectBackoff(reconnectRetries));
              if (_isSendOperationCancelled(sendOperationId)) return;
              await startStreamPass(
                message: message,
                history: history,
                passSystemPrompt: passSystemPrompt,
                passImages: passImages,
                turnHistoryIndex: turnHistoryIndex,
                currentPass: currentPass,
                cacheMissRetries: cacheMissRetries,
                reconnectRetries: reconnectRetries + 1,
                passRequestId: requestId,
              );
              return;
            }
            _keepTurnForRetry(
              chatIdForStream,
              code,
              turnMessageKey,
              requestBase,
            );
            // Read before any await: the text this turn had already written,
            // plus the cut pass (idle timeout, close without `done`).
            final interruptedPartial = _streamingManager.takeInterruptedPartial(
              chatIdForStream,
            );
            final keptText = _keptTextOnError(
              accumulatedText2.toString(),
              interruptedPartial,
            );
            if (kDebugMode) {
              debugPrint(
                'Stream error for chat $chatIdForStream: $errorMessage',
              );
            }
            _autoSaveTimer?.cancel();
            ChatStorageService.isMessageOperationInProgress = false;
            if (kDebugMode) {
              debugPrint(
                '🔓 [SendMessage] GLOBAL LOCK RELEASED (stream error)',
              );
            }

            if (errorMessage == '__PAYMENT_REQUIRED__') {
              final paymentMessage =
                  'You have used all free messages. Please subscribe to continue chatting.';
              if (_activeChatId == chatIdForStream) {
                _finalizeAiMessage(placeholderIndex, paymentMessage);
                if (mounted) {
                  setState(() {
                    _isSending = false;
                  });
                }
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
            if (NetworkStatusService.isNetworkError(errorMessage) &&
                currentPass == 0 &&
                !_streamingManager.serverAccepted(chatIdForStream) &&
                _activeChatId == chatIdForStream) {
              final userMsgIndex = placeholderIndex - 1;
              bool enqueued = false;
              try {
                enqueued = await _enqueueOfflineSend(
                  chatId: chatIdForStream,
                  userMsgIndex: userMsgIndex,
                  placeholderIndex: placeholderIndex,
                  messageText: aiPromptContent,
                  displayText: displayMessageText,
                  providerSlug: providerSlug,
                  systemPrompt: systemPrompt,
                  imagesJson: imageDataUrls != null && imageDataUrls.isNotEmpty
                      ? jsonEncode(imageDataUrls)
                      : null,
                  maxTokens: maxResponseTokens,
                  reasoningEffort: clampedReasoningEffort(
                    modelIdForSend,
                    providerSlug,
                  ),
                  // The re-send keeps this turn's ids: the server may have
                  // taken the first pass even though no frame came back.
                  clientRequestBase: requestBase,
                  kick: true,
                );
              } catch (error) {
                if (kDebugMode) {
                  debugPrint('[Desktop-Send] enqueue failed: $error');
                }
              }
              if (enqueued) {
                if (mounted) {
                  setState(() {
                    _isSending = false;
                  });
                }
                return;
              }
              // Fall through to normal error display below.
            }

            final errorText = keptText.isEmpty
                ? 'Error: $errorMessage'
                : '$keptText\n\nError: $errorMessage';
            final errorBlocksJson = _errorContentBlocksJson(
              contentBlocks2,
              interruptedPartial,
              errorMessage,
            );
            if (_activeChatId == chatIdForStream) {
              if (placeholderIndex >= 0 &&
                  placeholderIndex < _messages.length) {
                _messages[placeholderIndex]['text'] = errorText;
              }
              if (mounted) {
                setState(() {
                  _isSending = false;
                });
              }
              // The error blocks go in before the fold, so a regenerate's
              // archived variant keeps the interrupted text and error block.
              _finalizeAiMessage(
                placeholderIndex,
                errorText,
                contentBlocks: errorBlocksJson,
                failed: true,
                failureCode: code,
              );
              if (mounted) {
                AppNotifications.show(
                  context,
                  errorMessage,
                  duration: Duration(seconds: 2),
                );
              }
              _persistChatWithId(chatIdForStream);
            } else {
              _persistBackgroundAssistant(chatIdForStream, placeholderIndex, {
                'text': errorText,
                'contentBlocks': ?errorBlocksJson,
              });
            }
          },
        );

        // Snapshot the current message list (with placeholder appended) so
        // getBackgroundMessages has an authoritative recovery source from
        // t=0. Only do this on the first pass — `_messages` may have been
        // mutated by the user switching chats by the time later tool-loop
        // passes start. The buffer overlay applies live tokens on top, so
        // one snapshot at start is enough for the duration of the turn.
        if (currentPass == 0 && _activeChatId == chatIdForStream) {
          _streamingManager.setBackgroundMessages(
            chatIdForStream,
            _messages.map((m) => Map<String, dynamic>.from(m)).toList(),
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
      } catch (error) {
        if (kDebugMode) {
          debugPrint('Failed to start stream: $error');
        }
        _autoSaveTimer?.cancel();
        ChatStorageService.isMessageOperationInProgress = false;
        _finalizeAiMessage(
          placeholderIndex,
          'Failed to start streaming: $error',
          failed: true,
        );
        if (mounted) {
          setState(() {
            _isSending = false;
          });
          AppNotifications.show(
            context,
            'Failed to start streaming: $error',
            duration: Duration(seconds: 2),
          );
        }
        _persistChatWithId(chatIdForStream);
      }
    } finally {
      _clearSendOperation(sendOperationId);
    }
  }

  String _detectImageMimeType(Uint8List bytes) =>
      ChatUiHelpers.detectImageMimeType(bytes);

  /// Delegates to [ChatHistoryBuilder] — see that file for why this must not
  /// be reimplemented per platform.
  Future<List<Map<String, dynamic>>> _buildApiHistoryWithPendingMessage(
    String pendingUserText,
  ) => ChatHistoryBuilder.build(
    messages: _messages,
    pendingUserText: pendingUserText,
    includeRecentImages: widget.includeRecentImagesInHistory,
    includeAllImages: widget.includeAllImagesInHistory,
    includeReasoning: widget.includeReasoningInHistory,
    includeToolResults: widget.includeToolResultsInHistory,
  );

  /// Resolve image storage paths from a JSON-encoded list to Base64 data URLs

  void _updateToolCallsForMessage(
    int index,
    List<ToolCall> toolCalls,
    String chatId,
  ) {
    final String toolCallsJson = ChatUiHelpers.encodeToolCalls(toolCalls);

    final bool isActiveChat = _activeChatId == chatId;
    // Never into a row that is not the answer (stream_window_guard.dart).
    if (mounted &&
        isActiveChat &&
        (StreamWindowGuard.canApply(_messages, index) ||
            (rebuildStreamWindow(chatId, index) &&
                StreamWindowGuard.canApply(_messages, index)))) {
      setState(() {
        ChatUiHelpers.replaceMessageField(
          _messages,
          index,
          'toolCalls',
          toolCallsJson,
        );
      });
      _persistChatWithId(chatId, commit: false);
      _voice?.noteTurnTools(chatId, toolCallsJson);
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
      _voice?.noteTurnTools(chatId, toolCallsJson);
    }
  }

  void _appendDebugRequestForMessage(
    int index,
    String requestPayloadJson,
    String chatId,
  ) {
    final bool isActiveChat = _activeChatId == chatId;

    if (mounted && isActiveChat && index >= 0 && index < _messages.length) {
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

      final isActiveChat = _activeChatId == chatId;
      if (mounted && isActiveChat && index >= 0 && index < _messages.length) {
        setState(() {
          final message = Map<String, String>.from(_messages[index]);
          message['images'] = jsonEncode(imageResult.imagePaths);
          message['imageMetas'] = imageMetasJson;
          if (imageResult.imageCostEur != null) {
            message['imageCostEur'] = imageResult.imageCostEur!;
          }
          if (imageResult.imageGeneratedAt != null) {
            message['imageGeneratedAt'] = imageResult.imageGeneratedAt!;
          }
          message['toolCalls'] = updatedToolCallsJson;
          _messages[index] = message;
        });
        _voice?.noteTurnImages(chatId, _messages[index]);
      } else {
        final backgroundMsgs = _streamingManager.getBackgroundMessages(chatId);
        if (backgroundMsgs != null &&
            index >= 0 &&
            index < backgroundMsgs.length) {
          backgroundMsgs[index]['images'] = jsonEncode(imageResult.imagePaths);
          backgroundMsgs[index]['imageMetas'] = imageMetasJson;
          if (imageResult.imageCostEur != null) {
            backgroundMsgs[index]['imageCostEur'] = imageResult.imageCostEur!;
          }
          if (imageResult.imageGeneratedAt != null) {
            backgroundMsgs[index]['imageGeneratedAt'] =
                imageResult.imageGeneratedAt!;
          }
          backgroundMsgs[index]['toolCalls'] = updatedToolCallsJson;
          _persistChatWithIdAndMessages(chatId, backgroundMsgs, commit: false);
          _voice?.noteTurnImages(chatId, <String, String>{
            'images': jsonEncode(imageResult.imagePaths),
            'imageMetas': imageMetasJson,
            'toolCalls': updatedToolCallsJson,
          });
        }
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Failed to process tool images: $error');
      }
    }
  }

  /// Saves the chat on this device only: every caller that ends a turn
  /// writes the cloud right after, with the fields it adds after this call
  /// (content blocks, tool images). A caller with nothing to add passes
  /// [commit] true.
  ///
  /// [contentBlocks], when given, is written onto the message before the
  /// regenerate fold, so the archived variant carries it too.
  /// Whether a pass that failed with [code] is asked again under the same
  /// id: only for the failures where the server still runs the request or
  /// answers a re-send from its record (`StreamErrorCodes.resendSameId`),
  /// so the retry is never billed twice. Not in an Agents thread (the host
  /// owns its runs).
  bool _retryPassOnSameId(String chatId, String? code, int retries) =>
      ClientRequestIds.resendPassOnSameId(
        code,
        retries,
        StreamErrorCodes.resendSameId,
      ) &&
      !ChatOrigin.isAgentsThread(chatId);

  /// The turn ended with an error after which the server may still answer
  /// its ids: a Retry of the same message reuses [base] (bead
  /// chuk_chat-3e67).
  void _keepTurnForRetry(
    String chatId,
    String? code,
    String? messageKey,
    String base,
  ) {
    if (code == null || !StreamErrorCodes.resendSameId.contains(code)) return;
    if (ChatOrigin.isAgentsThread(chatId)) return;
    ClientRequestIds.keepForRetry(chatId, messageKey, base);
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
    if (_activeChatId == chatId && outcome.writeInto(_messages)) {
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
    if (_activeChatId == chatId) {
      if (mounted) {
        setState(() => _isSending = false);
      } else {
        _isSending = false;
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
    _voice?.completeTurn(_activeChatId, index, content);
    _autoSaveTimer?.cancel();
    // Streaming ended: drop the per-token live snapshot so the finalized
    // bubble renders from the persisted message text, not a stale live value.
    final String? finalizingChatId = _activeChatId;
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
    if (index < 0 || index >= _messages.length) {
      if (mounted) {
        setState(() {
          _isSending = false;
        });
      } else {
        _isSending = false;
      }
      return;
    }

    if (mounted) {
      setState(() {
        final Map<String, String> message = Map<String, String>.from(
          _messages[index],
        );
        message['text'] = content;
        message['reasoning'] = reasoning ?? '';
        if (tps != null) message['tps'] = tps.toString();
        if (usageStored != null) message['usage'] = usageStored;
        // The answer's signed reasoning (reasoning_replay.dart).
        ChatTurnStats.instance.stampSignedReasoning(message, finalizingChatId);
        if (contentBlocks != null) message['contentBlocks'] = contentBlocks;
        markTurnError(message, failed: failed);
        _markInterruptedOnError(message, failed: failed, code: failureCode);
        foldRegenVariantOnto(message);
        _messages[index] = message;
        _isSending = false;
      });
    } else {
      final Map<String, String> message = Map<String, String>.from(
        _messages[index],
      );
      message['text'] = content;
      message['reasoning'] = reasoning ?? '';
      if (tps != null) message['tps'] = tps.toString();
      if (usageStored != null) message['usage'] = usageStored;
      ChatTurnStats.instance.stampSignedReasoning(message, finalizingChatId);
      if (contentBlocks != null) message['contentBlocks'] = contentBlocks;
      markTurnError(message, failed: failed);
      _markInterruptedOnError(message, failed: failed, code: failureCode);
      foldRegenVariantOnto(message);
      _messages[index] = message;
      _isSending = false;
    }

    if (mounted) {
      settleScrollToBottomIfSticky();
      Future.delayed(Duration.zero, () => composerFocusNode.requestFocus());
      unawaited(persistChat(commit: commit));

      // Drain the message queue — if the user typed while AI was responding.
      _drainPendingMessage();
    }
  }

  /// Cancel the queued follow-ups and put their text back into the
  /// composer, so the user can edit or discard it instead of losing it.
  /// A draft typed meanwhile stays first; the queue goes after it.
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
    composerFocusNode.requestFocus();
  }

  /// The turn ended: steers it did not take become queued, then the oldest
  /// queued message goes out as its own turn. It is sent as given (the
  /// voice-task path), so a draft in the composer is never touched.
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
    if (_isStreaming || _activeSendOperationId != null) {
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
    unawaited(_sendMessage(voiceText: next.text));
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
    required int userMsgIndex,
    required int placeholderIndex,
    required String messageText,
    required String displayText,
    required String providerSlug,
    String? systemPrompt,
    String? imagesJson,
    required int maxTokens,
    String? reasoningEffort,
    String? clientRequestBase,
    bool kick = false,
  }) async {
    // Documents and the original attachment list ride on the user bubble.
    final Map<String, String>? userMsg =
        userMsgIndex >= 0 && userMsgIndex < _messages.length
        ? _messages[userMsgIndex]
        : null;
    final payload = OfflineSendPayload(
      chatId: chatId,
      messageText: messageText,
      modelId: selectedModelId,
      providerSlug: providerSlug,
      systemPrompt: systemPrompt,
      imagesJson: imagesJson,
      attachmentsJson: userMsg?['attachments'],
      attachedFilesJson: userMsg?['attachedFilesJson'],
      maxTokens: maxTokens,
      reasoningEffort: reasoningEffort,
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

    if (!mounted) return true;
    setState(() {
      OfflineSendBridge.markQueued(
        _messages,
        userIdx: userMsgIndex,
        placeholderIdx: placeholderIndex,
        queueId: queueId,
      );
      _isSending = false;
    });
    _persistChatWithId(chatId);
    return true;
  }

  // --- OFFLINE OUTBOX (docs/OFFLINE_SEND.md) ---

  /// Restores parked follow-ups of the chat just opened and sends them.
  Future<void> _restoreParkedFollowUp(String chatId) async {
    final bool restored = await _followUps.restoreParked(chatId);
    if (!restored || !mounted) return;
    setState(() {});
    if (!_isSending && !_isStreaming) _drainPendingMessage();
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
    if (chatId != _activeChatId || _isSending || _isStreaming) return;
    final chat = await ChatStorageService.loadFullChat(chatId);
    if (!mounted || chat == null || !chat.isFullyLoaded) return;
    if (chatId != _activeChatId || _isSending || _isStreaming) return;
    setState(() {
      _messages
        ..clear()
        ..addAll(chat.messages.map(_messageToRawMap));
      _messageRenderCache.clear();
      _rowMemo.clear();
    });
  }
}
