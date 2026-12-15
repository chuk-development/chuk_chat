// lib/features/chat/composer/message_composition_service.dart
import 'dart:math' as math;

import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/agents/files/agents_attachment_store.dart';
import 'package:chuk_chat/features/model_selection/services/provider_resolution_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/data/input_validator.dart';
import 'package:chuk_chat/features/chat/services/token_estimator.dart';
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart';
import 'package:flutter/foundation.dart';

/// Result of message composition preparation
class MessageCompositionResult {
  final bool isValid;
  final String? errorMessage;
  final String? displayMessageText;
  final String? aiPromptContent;
  final String? accessToken;
  final String? providerSlug;
  final int? maxResponseTokens;
  final String? effectiveSystemPrompt;
  final List<String>? images;

  const MessageCompositionResult({
    required this.isValid,
    this.errorMessage,
    this.displayMessageText,
    this.aiPromptContent,
    this.accessToken,
    this.providerSlug,
    this.maxResponseTokens,
    this.effectiveSystemPrompt,
    this.images,
  });

  factory MessageCompositionResult.error(String message) {
    return MessageCompositionResult(isValid: false, errorMessage: message);
  }

  factory MessageCompositionResult.success({
    required String displayMessageText,
    required String aiPromptContent,
    required String accessToken,
    required String providerSlug,
    required int maxResponseTokens,
    String? effectiveSystemPrompt,
    List<String>? images,
  }) {
    return MessageCompositionResult(
      isValid: true,
      displayMessageText: displayMessageText,
      aiPromptContent: aiPromptContent,
      accessToken: accessToken,
      providerSlug: providerSlug,
      maxResponseTokens: maxResponseTokens,
      effectiveSystemPrompt: effectiveSystemPrompt,
      images: images,
    );
  }
}

/// Service for composing and validating chat messages before sending
class MessageCompositionService {
  const MessageCompositionService._();

  /// Prepare a message for sending with all necessary validation and processing
  static Future<MessageCompositionResult> prepareMessage({
    required String userInput,
    required List<AttachedFile> attachedFiles,
    required String selectedModelId,
    required List<Map<String, dynamic>> apiHistory,
    String? systemPrompt,
    required Future<String?> Function() getProviderSlug,
    // "Continue generating": an empty message is the request
    // (turn_continuation.dart), so no content is needed.
    bool continuation = false,
  }) async {
    // Validate message length
    if (userInput.isNotEmpty) {
      final validationResult = InputValidator.validateAndSanitizeMessage(
        userInput,
      );
      if (!validationResult['valid']) {
        return MessageCompositionResult.error(
          validationResult['error'] ?? 'Invalid input',
        );
      }
    }

    // Check if there's content to send
    final bool hasText = userInput.isNotEmpty;
    final bool hasAttachments = attachedFiles.any(
      (f) => f.markdownContent != null || f.encryptedImagePath != null,
    );

    // Debug: Log what we received
    if (kDebugMode) {
      debugPrint('📝 [MessageComposition] prepareMessage called:');
      debugPrint('  - userInput: ${userInput.length} chars');
      debugPrint('  - attachedFiles: ${attachedFiles.length}');
      for (final f in attachedFiles) {
        debugPrint(
          '    - ${f.fileName}: isImage=${f.isImage}, encPath=${f.encryptedImagePath != null}, markdown=${f.markdownContent != null}',
        );
      }
      debugPrint('  - hasAttachments: $hasAttachments');
    }

    if (!hasText && !hasAttachments && !continuation) {
      return MessageCompositionResult.error('No content to send');
    }

    // Build display message and AI prompt with attachments
    final messageContent = await _buildMessageContent(
      userInput: userInput,
      attachedFiles: attachedFiles,
    );
    final String aiPromptContent = messageContent.aiPromptContent;

    // Refresh session and get access token
    final session =
        await SupabaseService.refreshSession() ??
        SupabaseService.auth.currentSession;

    if (session == null) {
      return MessageCompositionResult.error(
        'Session expired. Please sign in again.',
      );
    }

    final String accessToken = session.accessToken;
    if (accessToken.isEmpty) {
      return MessageCompositionResult.error(
        'Unable to authenticate your session.',
      );
    }

    // Get provider slug for the model
    // Every caller's answer goes through the resolver once more: a resend or
    // a continuation hands over the stored choice, which can be the Auto
    // marker, and the server only knows real provider slugs.
    final String? providerSlug = await ProviderResolutionService.resolveForSend(
      selectedModelId,
      await getProviderSlug(),
    );
    if (providerSlug == null || providerSlug.isEmpty) {
      return MessageCompositionResult.error(
        'No provider is configured for $selectedModelId. '
        'Select a provider in Settings and try again.',
      );
    }

    // Prepare system prompt
    final String? effectiveSystemPrompt =
        (systemPrompt != null && systemPrompt.trim().isNotEmpty)
        ? systemPrompt
        : null;

    // Calculate token limits
    final tokenLimits = _calculateTokenLimits(
      selectedModelId: selectedModelId,
      apiHistory: apiHistory,
      aiPromptContent: aiPromptContent,
      systemPrompt: effectiveSystemPrompt,
    );

    if (!tokenLimits.isValid) {
      return MessageCompositionResult.error(tokenLimits.errorMessage!);
    }

    return MessageCompositionResult.success(
      displayMessageText: messageContent.displayText,
      aiPromptContent: aiPromptContent,
      accessToken: accessToken,
      providerSlug: providerSlug,
      maxResponseTokens: tokenLimits.maxResponseTokens!,
      effectiveSystemPrompt: effectiveSystemPrompt,
      images: messageContent.images.isNotEmpty ? messageContent.images : null,
    );
  }

  /// Build message content with attachments
  static Future<_MessageContent> _buildMessageContent({
    required String userInput,
    required List<AttachedFile> attachedFiles,
  }) async {
    String displayMessageText = userInput;
    String aiPromptContent = userInput;

    final bool hasAttachments = attachedFiles.any(
      (f) => f.markdownContent != null || f.encryptedImagePath != null,
    );

    if (hasAttachments) {
      // Separate images from documents
      final imageFiles = attachedFiles
          .where((f) => f.isImage && f.encryptedImagePath != null)
          .toList();
      // Keyed on markdown, not on "not an image": a scanned PDF is replaced
      // by its page images, and the note explaining that it is a scan (and
      // how many pages are missing) rides on the first of them.
      final documentFiles = attachedFiles
          .where((f) => f.markdownContent != null)
          .toList();
      // AGENTS: a file kept sealed on this device for the host (no markdown,
      // not a picture). It rides with the pictures as a path; the Agents
      // transport uploads it and the task names it by `blob_id`.
      final agentsFiles = attachedFiles
          .where(
            (f) =>
                !f.isImage &&
                f.markdownContent == null &&
                AgentsAttachmentStore.isRef(f.encryptedImagePath),
          )
          .toList();

      if (kDebugMode) {
        debugPrint(
          '🖼️ [MessageComposition] Found ${imageFiles.length} images, ${documentFiles.length} documents',
        );
      }

      // Build display message with attachment names
      // Note: Image filenames (e.g. "scaled_1234.jpg" from camera) are not
      // meaningful to the AI model, so we only show the count for images.
      // Document filenames are kept since they provide useful context.
      final attachmentNames = <String>[];
      if (imageFiles.isNotEmpty) {
        final count = imageFiles.length;
        attachmentNames.add(
          count == 1 ? '1 image attached' : '$count images attached',
        );
      }
      if (documentFiles.isNotEmpty) {
        final docNames = documentFiles
            .map((f) {
              final sanitized = InputValidator.sanitizeFileName(f.fileName);
              final escaped = InputValidator.escapeFileNameForDisplay(
                sanitized,
              );
              return '"$escaped"';
            })
            .join(', ');
        attachmentNames.add('Documents: $docNames');
      }

      if (attachmentNames.isNotEmpty) {
        final String attachmentsLine = attachmentNames.join(', ');
        if (displayMessageText.isNotEmpty) {
          displayMessageText = '$attachmentsLine\n\n$displayMessageText';
        } else {
          displayMessageText = attachmentsLine;
        }
      }

      // Build AI prompt with attachments
      final promptParts = <String>[];
      final imageStoragePaths = <String>[];

      // Collect storage paths for images (NOT Base64)
      // Base64 conversion happens on-the-fly in WebSocketChatService when sending to AI
      if (imageFiles.isNotEmpty) {
        for (final imageFile in imageFiles) {
          if (imageFile.encryptedImagePath != null) {
            imageStoragePaths.add(imageFile.encryptedImagePath!);
          }
        }
        if (kDebugMode) {
          debugPrint(
            '🖼️ [MessageComposition] Collected ${imageStoragePaths.length} image storage paths',
          );
        }
      }

      for (final f in agentsFiles) {
        final String? ref = f.encryptedImagePath;
        if (ref != null) imageStoragePaths.add(ref);
      }
      if (agentsFiles.isNotEmpty && displayMessageText.isEmpty) {
        displayMessageText = agentsFiles.map((f) => f.fileName).join(', ');
      }

      // Add documents with markdown content
      if (documentFiles.isNotEmpty) {
        final markdownSections = documentFiles
            .map((f) {
              final sanitized = InputValidator.sanitizeFileName(f.fileName);
              final escaped = InputValidator.escapeFileNameForDisplay(
                sanitized,
              );
              return 'Document: "$escaped"\n```\n${f.markdownContent}\n```';
            })
            .join('\n\n');
        promptParts.add(markdownSections);
      }

      final String queryText = userInput.isNotEmpty
          ? userInput
          : (imageFiles.isNotEmpty
                ? '1 image attached'
                : agentsFiles.isNotEmpty
                ? 'Please look at the attached files.'
                : 'Please review the uploaded documents.');

      if (promptParts.isNotEmpty) {
        aiPromptContent =
            '${promptParts.join('\n\n')}\n\nUser query: $queryText';
      } else {
        aiPromptContent = queryText;
      }

      return _MessageContent(
        displayText: displayMessageText,
        aiPromptContent: aiPromptContent,
        images: imageStoragePaths,
      );
    }

    return _MessageContent(
      displayText: displayMessageText,
      aiPromptContent: aiPromptContent,
    );
  }

  /// Calculate token limits and validate context length
  /// Public view of the token budget, for send paths that do not go through
  /// [prepareMessage].
  ///
  /// The desktop edit/resend path used to hardcode `maxTokens: 4096`, which
  /// overshoots any model whose completion cap is lower (provider 400) and
  /// ignores how much context the history has already consumed.
  static ({int? maxResponseTokens, String? error}) resolveResponseTokenBudget({
    required String selectedModelId,
    required List<Map<String, dynamic>> apiHistory,
    required String aiPromptContent,
    String? systemPrompt,
  }) {
    final limits = _calculateTokenLimits(
      selectedModelId: selectedModelId,
      apiHistory: apiHistory,
      aiPromptContent: aiPromptContent,
      systemPrompt: systemPrompt,
    );
    return (
      maxResponseTokens: limits.maxResponseTokens,
      error: limits.isValid ? null : limits.errorMessage,
    );
  }

  static _TokenLimits _calculateTokenLimits({
    required String selectedModelId,
    required List<Map<String, dynamic>> apiHistory,
    required String aiPromptContent,
    String? systemPrompt,
  }) {
    final ModelProviderLimits? providerLimits =
        ModelSelectionDropdown.providerLimitsForModel(selectedModelId);

    final int promptTokens = TokenEstimator.estimatePromptTokens(
      history: apiHistory,
      currentMessage: aiPromptContent,
      systemPrompt: systemPrompt,
      modelId: selectedModelId,
    );

    int maxResponseTokens = 512; // Default

    if (providerLimits?.contextLength != null &&
        providerLimits!.contextLength! > 0) {
      final int contextLength = providerLimits.contextLength!;

      // No hard stop when the prompt is over the window: the send compacts
      // the chat first (ChatCompaction, docs/GOTCHAS.md "Chat compaction"),
      // which frees the room. The answer budget then is the model's cap.
      final int availableForCompletion = promptTokens >= contextLength
          ? contextLength
          : contextLength - promptTokens;
      final int completionCap =
          providerLimits.maxCompletionTokens != null &&
              providerLimits.maxCompletionTokens! > 0
          ? providerLimits.maxCompletionTokens!
          : math.max(256, contextLength ~/ 4);

      maxResponseTokens = math.max(
        1,
        math.min(completionCap, availableForCompletion),
      );

      if (kDebugMode) {
        debugPrint(
          'Prompt tokens (est): $promptTokens / $contextLength, '
          'max completion tokens: $maxResponseTokens',
        );
      }
    } else {
      if (kDebugMode) {
        debugPrint(
          'Prompt tokens (est): $promptTokens (no context limit data)',
        );
      }
    }

    return _TokenLimits.success(maxResponseTokens);
  }
}

/// Internal class for message content
class _MessageContent {
  final String displayText;
  final String aiPromptContent;
  final List<String> images;

  const _MessageContent({
    required this.displayText,
    required this.aiPromptContent,
    this.images = const [],
  });
}

/// Internal class for token limits. Always valid now: an over-long prompt
/// is compacted by the send instead of refused (ChatCompaction).
class _TokenLimits {
  final bool isValid;
  final int? maxResponseTokens;

  String? get errorMessage => null;

  const _TokenLimits({required this.isValid, this.maxResponseTokens});

  factory _TokenLimits.success(int maxResponseTokens) {
    return _TokenLimits(isValid: true, maxResponseTokens: maxResponseTokens);
  }
}
