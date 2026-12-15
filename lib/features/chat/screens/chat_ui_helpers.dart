// lib/features/chat/screens/chat_ui_helpers.dart

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/settings/screens/coming_soon_page.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_context_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/authentication/services/current_user.dart';
import 'package:chuk_chat/features/model_selection/services/model_capabilities_service.dart';
import 'package:chuk_chat/features/model_selection/services/provider_resolution_service.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_message_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/shared/expressive/bubble_shape.dart'
    show kBubbleGroupPause;
import 'package:chuk_chat/features/chat/messages/message_bubble.dart'
    show DocumentAttachment, ImageMeta;
import 'package:chuk_chat/features/model_selection/widgets/model_selection_dropdown.dart';
import 'package:chuk_chat/features/chat/models/turn_usage.dart';

/// Data class holding pre-parsed render information for a single chat message.
///
/// Shared by both desktop and mobile chat UIs to avoid duplicating parsing
/// logic.
class MessageRenderData {
  const MessageRenderData({
    required this.sender,
    required this.displayText,
    required this.reasoning,
    required this.isReasoningStreaming,
    this.modelLabel,
    this.modelProvider,
    this.tps,
    this.usage,
    this.images,
    this.imageMetas,
    this.imageCostEur,
    this.imageGeneratedAt,
    this.attachments,
    this.toolCalls,
    this.contentBlocks,
    this.isStreamingMessage = false,
    this.turnStartedAt,
    this.workedFor,
    this.status,
    this.queueId,
    this.lastError,
    this.variantIndex = 0,
    this.variantCount = 0,
  });

  final String sender;
  final String displayText;
  final String reasoning;
  final bool isReasoningStreaming;
  final String? modelLabel;
  final String? modelProvider;
  final double? tps;

  /// Token usage of an answer, from `raw['usage']` (see [TurnUsage]).
  final TurnUsage? usage;
  final List<String>? images;

  /// Per-image metadata aligned with [images]. Each entry carries a
  /// `source` ("generated"|"fetched") and optional `caption`.
  final List<ImageMeta>? imageMetas;
  final double? imageCostEur;
  final DateTime? imageGeneratedAt;
  final List<DocumentAttachment>? attachments;
  final List<ToolCall>? toolCalls;
  final List<ContentBlock>? contentBlocks;
  final bool isStreamingMessage;

  /// When the request behind this answer went out. The header counts from
  /// here while the turn runs.
  final DateTime? turnStartedAt;

  /// How long the finished turn took, as written down when it was saved.
  /// Null while it still runs, and on messages from before it was recorded.
  final Duration? workedFor;

  /// Local-only delivery status. `pending` / `failed` apply to user
  /// messages (offline queue); `interrupted` applies to assistant
  /// messages whose stream was torn down mid-emission. `null` = sent.
  final ChatMessageStatus? status;

  /// Offline queue id linking this user message to its pending entry.
  final String? queueId;

  /// Last error message recorded while trying to send (for failed status).
  final String? lastError;

  /// Zero-based index of the answer variant currently shown, for the OpenAI-
  /// style ‹ k/n › pager. `0` when the message was never regenerated.
  final int variantIndex;

  /// Number of answer variants on this message. `0` or `1` means no pager
  /// (nothing to switch between); `> 1` renders the pager.
  final int variantCount;

  bool get isUser => sender == 'user';
}

/// Owns decoded message payloads for one visible chat and builds render data.
///
/// A surface keeps one instance and clears it whenever it replaces the active
/// message list. Cache keys are the raw JSON payloads, so an updated field
/// naturally gets a new decoded entry during streaming.
///
/// The Agents thread surface passes [shared]: every such instance reads and
/// writes ONE process-wide set of maps. There the chat screen is mounted again
/// on every agent switch, so a cache owned by the screen died with it and
/// every switch decoded every tool call again. The keys are the raw payloads,
/// so an entry can never belong to the wrong message; [clear] leaves the
/// shared maps alone, and their size is bounded like the per-screen maps,
/// only higher. chuk_chat's screen keeps its own maps, in the Agents build
/// too.
class MessageRenderCache {
  MessageRenderCache({bool shared = false})
    : _shared = shared,
      _maps = shared ? _sharedMaps : _MessageRenderMaps() {
    // The shared maps hold one account's decoded plaintext: a screen that
    // mounts for another user starts them empty.
    if (_shared) {
      final String? user = CurrentUser.id;
      if (user != _sharedOwner) {
        _sharedOwner = user;
        _sharedMaps.clear();
      }
    }
  }

  final bool _shared;
  final _MessageRenderMaps _maps;

  static final _MessageRenderMaps _sharedMaps = _MessageRenderMaps();
  static String? _sharedOwner;

  /// Entries per shared map before it is emptied: four agents with a long
  /// thread each fit, a whole day of switching does not grow without bound.
  static const int _sharedMaxEntries = 1200;

  /// Empties the shared maps. For tests.
  @visibleForTesting
  static void debugClearShared() => _sharedMaps.clear();

  MessageRenderData build({
    required List<Map<String, String>> messages,
    required int index,
    required bool isStreaming,
  }) {
    final List<Map<dynamic, dynamic>> maps = <Map<dynamic, dynamic>>[
      _maps.images,
      _maps.attachments,
      _maps.toolCalls,
      _maps.contentBlocks,
    ];
    if (_shared) {
      for (final map in maps) {
        if (map.length > _sharedMaxEntries) map.clear();
      }
    } else {
      ChatUiHelpers.trimCachesIfNeeded(maps);
    }
    return ChatUiHelpers.buildMessageRenderData(
      raw: messages[index],
      index: index,
      messageCount: messages.length,
      isStreaming: isStreaming,
      imagesCache: _maps.images,
      attachmentsCache: _maps.attachments,
      toolCallsCache: _maps.toolCalls,
      contentBlocksCache: _maps.contentBlocks,
    );
  }

  void clear() {
    if (_shared) return;
    _maps.clear();
  }
}

/// The four decode maps behind a [MessageRenderCache].
class _MessageRenderMaps {
  final Map<String, List<String>?> images = <String, List<String>?>{};
  final Map<String, List<DocumentAttachment>?> attachments =
      <String, List<DocumentAttachment>?>{};
  final Map<String, List<ToolCall>?> toolCalls = <String, List<ToolCall>?>{};
  final Map<String, List<ContentBlock>?> contentBlocks =
      <String, List<ContentBlock>?>{};

  void clear() {
    images.clear();
    attachments.clear();
    toolCalls.clear();
    contentBlocks.clear();
  }
}

/// Immutable input for resuming the latest interrupted assistant message.
///
/// Both chat surfaces use this object so continuation history, model/provider
/// fallback, and partial-answer preservation cannot drift between platforms.
class ChatContinuationRequest {
  const ChatContinuationRequest({
    required this.messageIndex,
    required this.historyMessages,
    required this.priorText,
    required this.priorContentBlocksJson,
    required this.modelId,
    required this.provider,
  });

  final int messageIndex;
  final List<Map<String, String>> historyMessages;
  final String priorText;
  final String? priorContentBlocksJson;
  final String modelId;
  final String? provider;
}

/// Static utility functions shared between the desktop and mobile chat UIs.
class ChatUiHelpers {
  const ChatUiHelpers._();

  /// Ephemeral, UI-only field holding a stable per-message identity key for
  /// `ListView` item keys. Never persisted (the raw-map -> [ChatMessage]
  /// conversion reads only known keys) and never sent to the API.
  static const String kUiKeyField = '_uiKey';

  static const String continueGenerationPrompt =
      'Continue your previous response. Do not repeat what you already '
      'wrote. Pick up exactly where you left off.';

  /// Builds the common continuation input for the latest assistant row.
  ///
  /// Older rows are rejected because later turns may depend on their partial
  /// answer; resuming one in place would make the visible transcript diverge
  /// from the history that produced those later turns.
  static ChatContinuationRequest? prepareContinuation({
    required List<Map<String, String>> messages,
    required int messageIndex,
    required String fallbackModelId,
    required String? fallbackProvider,
  }) {
    if (messageIndex < 0 ||
        messageIndex != messages.length - 1 ||
        messages[messageIndex]['sender'] != 'ai') {
      return null;
    }

    final message = messages[messageIndex];
    // A transport error is stored in the body, so it would otherwise be
    // continued as if the model had written it.
    final String rawText = message['text'] ?? '';
    final String? rawBlocks = message['contentBlocks'];
    final bool carriedNotice =
        rawText.contains(kConnectionErrorNotice) ||
        (rawBlocks?.contains(kConnectionErrorNotice) ?? false);
    final priorText = stripStreamErrorNotice(rawText.trim());
    final priorContentBlocksJson = stripStreamErrorNoticeFromBlocksJson(
      rawBlocks,
    );
    if (priorText.isEmpty &&
        (priorContentBlocksJson == null ||
            priorContentBlocksJson.trim().isEmpty)) {
      return null;
    }

    // The same row goes into the history the next pass is built from, so it
    // is cleaned there too — otherwise the notice is sent to the model.
    final List<Map<String, String>> history = messages
        .sublist(0, messageIndex + 1)
        .map(Map<String, String>.from)
        .toList();
    if (carriedNotice) {
      final Map<String, String> lastRow = history.last;
      lastRow['text'] = priorText;
      if (priorContentBlocksJson == null) {
        lastRow.remove('contentBlocks');
      } else {
        lastRow['contentBlocks'] = priorContentBlocksJson;
      }
    }

    return ChatContinuationRequest(
      messageIndex: messageIndex,
      historyMessages: List<Map<String, String>>.unmodifiable(history),
      priorText: priorText,
      priorContentBlocksJson: priorContentBlocksJson,
      modelId: message['modelId']?.trim().isNotEmpty == true
          ? message['modelId']!
          : fallbackModelId,
      provider: message['provider']?.trim().isNotEmpty == true
          ? message['provider']
          : fallbackProvider,
    );
  }

  /// Whether parsed message content contains a completed call to [toolName].
  static bool hasCompletedTool(MessageRenderData data, String toolName) {
    bool matches(List<ToolCall>? calls) =>
        calls?.any(
          (call) =>
              call.name == toolName && call.status == ToolCallStatus.completed,
        ) ??
        false;

    if (matches(data.toolCalls)) return true;
    return data.contentBlocks?.any(
          (block) =>
              block.type == ContentBlockType.toolCalls &&
              matches(block.toolCalls),
        ) ??
        false;
  }

  /// Encodes tool calls in the canonical format stored on message maps.
  static String encodeToolCalls(List<ToolCall> toolCalls) =>
      jsonEncode(toolCalls.map((call) => call.toJson()).toList());

  /// Replaces one field without mutating the existing message map in place.
  ///
  /// Both chat surfaces rely on a fresh map identity so their list builders
  /// and persistence snapshots observe streaming metadata updates.
  static bool replaceMessageField<T>(
    List<Map<String, T>> messages,
    int index,
    String field,
    T value,
  ) {
    if (index < 0 || index >= messages.length) return false;
    messages[index] = Map<String, T>.from(messages[index])..[field] = value;
    return true;
  }

  /// Appends one request payload to the stored debug-request history.
  /// Invalid JSON is retained as a `raw` field instead of being discarded.
  static String appendDebugRequest(String? existing, String requestPayload) {
    final payloads = <dynamic>[];
    if (existing != null && existing.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(existing);
        if (decoded is List) payloads.addAll(decoded);
      } catch (_) {}
    }

    try {
      payloads.add(jsonDecode(requestPayload));
    } catch (_) {
      payloads.add({'raw': requestPayload});
    }
    return jsonEncode(payloads);
  }

  /// Returns a stable per-message key for `ListView` identity, assigning one
  /// lazily (idempotent) if absent.
  ///
  /// Index-based keys (`ValueKey('msg_$i')`) make Flutter discard and rebuild
  /// bubble element state (and its decode/markdown caches) whenever a message
  /// is edited, resent, or inserted and the indices shift. A stable per-message
  /// key keeps each bubble's state attached to its message.
  ///
  /// Prefers the persisted [ChatMessage.messageId] so the key survives reloads
  /// for assistant messages; falls back to a fresh UUID for user/legacy
  /// messages. The assigned value is stored back into the (mutable, by-ref)
  /// message map so it stays constant for the message's lifetime in the list.
  static String stableUiKey(Map<String, String> raw, Uuid uuid) {
    final String? existing = raw[kUiKeyField];
    if (existing != null && existing.isNotEmpty) return existing;
    final String? messageId = raw['messageId'];
    final String id = (messageId != null && messageId.isNotEmpty)
        ? messageId
        : uuid.v4();
    raw[kUiKeyField] = id;
    return id;
  }

  /// Format model info for display in message bubble.
  static String? formatModelInfo(String? modelId, String? provider) {
    final String normalizedModel = (modelId ?? '').trim();
    final String normalizedProvider = (provider ?? '').trim();
    if (normalizedModel.isEmpty && normalizedProvider.isEmpty) {
      return null;
    }
    if (normalizedModel.isEmpty) {
      return normalizedProvider;
    }
    return normalizedModel;
  }

  /// Check if the selected model supports image input.
  static bool modelSupportsImageInput(String selectedModelId) =>
      ModelCapabilitiesService.supportsImageInputSync(selectedModelId);

  /// Show a styled snack bar.
  static void showSnackBar(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    AppNotifications.showOn(messenger, message);
  }

  /// Navigate to Coming Soon page.
  static void openComingSoonFeature(BuildContext context, String featureName) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ComingSoonPage(
          title: featureName,
          message: 'Stay tuned for $featureName.',
        ),
      ),
    );
  }

  /// Load provider slug for a model.
  static Future<String?> loadProviderSlugForModel(String modelId) async {
    if (modelId.isEmpty) return null;

    final String? dropdownSlug = ModelSelectionDropdown.providerSlugForModel(
      modelId,
    );
    if (dropdownSlug != null && dropdownSlug.isNotEmpty) {
      return dropdownSlug;
    }

    final String? prefsSlug = await UserPreferencesService.loadSelectedProvider(
      modelId,
    );
    if (prefsSlug != null && prefsSlug.isNotEmpty) return prefsSlug;

    // Nothing stored: the cheapest provider from the model catalogue.
    return ProviderResolutionService.cheapestSlugFor(modelId);
  }

  /// Ensure provider slug is available for the current model. Resolves the
  /// Auto marker; never returns it.
  static Future<String?> ensureProviderSlug(
    String selectedModelId,
    String? currentSlug,
  ) async {
    if (selectedModelId.isEmpty) return null;
    final String? slug = (currentSlug != null && currentSlug.isNotEmpty)
        ? currentSlug
        : await loadProviderSlugForModel(selectedModelId);
    return ProviderResolutionService.resolveForSend(selectedModelId, slug);
  }

  /// Load system prompt from preferences.
  static Future<String?> loadSystemPrompt() async {
    try {
      return await UserPreferencesService.loadSystemPrompt();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading system prompt: $e');
      }
      return null;
    }
  }

  /// Resolve system prompt with workspace + artifact context.
  static Future<String?> resolveSystemPromptForSend({
    required String? cachedSystemPrompt,
    required String? selectedWorkspaceId,
    required String? activeChatId,
  }) async {
    String? basePrompt;
    try {
      // Fast path: in-memory / local cache, no per-send Supabase round-trip.
      basePrompt = await UserPreferencesService.loadSystemPromptFast();
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Error resolving system prompt for send: $error');
      }
      basePrompt = cachedSystemPrompt;
    }

    var resolvedPrompt = basePrompt;

    // If a workspace is active, prepend workspace context.
    if (selectedWorkspaceId != null) {
      try {
        final projectContext =
            await WorkspaceMessageService.buildProjectSystemMessage(
              selectedWorkspaceId,
            );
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
      }
    }

    // Inject active artifact context for this chat (when feature is enabled).
    if (kFeatureArtifacts) {
      final chatId = activeChatId ?? ChatStorageService.selectedChatId;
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

  /// Convert a [ChatMessage] to a raw `Map<String, String>`.
  static Map<String, String> messageToRawMap(ChatMessage message) {
    final map = <String, String>{
      // Older versions stored call records on the assistant side.
      'sender': (message.voiceCall?.isNotEmpty ?? false)
          ? 'user'
          : message.sender,
      'text': message.text,
      'reasoning': message.reasoning ?? '',
    };
    if (message.modelId != null && message.modelId!.isNotEmpty) {
      map['modelId'] = message.modelId!;
    }
    if (message.provider != null && message.provider!.isNotEmpty) {
      map['provider'] = message.provider!;
    }
    if (message.images != null && message.images!.isNotEmpty) {
      map['images'] = message.images!;
    }
    if (message.imageMetas != null && message.imageMetas!.isNotEmpty) {
      map['imageMetas'] = message.imageMetas!;
    }
    if (message.imageCostEur != null && message.imageCostEur!.isNotEmpty) {
      map['imageCostEur'] = message.imageCostEur!;
    }
    if (message.imageGeneratedAt != null &&
        message.imageGeneratedAt!.isNotEmpty) {
      map['imageGeneratedAt'] = message.imageGeneratedAt!;
    }
    if (message.attachments != null && message.attachments!.isNotEmpty) {
      map['attachments'] = message.attachments!;
    }
    if (message.attachedFilesJson != null &&
        message.attachedFilesJson!.isNotEmpty) {
      map['attachedFilesJson'] = message.attachedFilesJson!;
    }
    if (message.toolCalls != null && message.toolCalls!.isNotEmpty) {
      map['toolCalls'] = message.toolCalls!;
    }
    if (message.contentBlocks != null && message.contentBlocks!.isNotEmpty) {
      map['contentBlocks'] = message.contentBlocks!;
    }
    if (message.messageId != null && message.messageId!.isNotEmpty) {
      map['messageId'] = message.messageId!;
    }
    if (message.sentAt != null && message.sentAt!.isNotEmpty) {
      map['sentAt'] = message.sentAt!;
    }
    // The turn's clock survives reload: without these two, a reloaded answer
    // loses the request timestamp and its recorded duration, so the header
    // falls back to the tool-call stamps for a turn that had already timed
    // itself.
    if (message.startedAt != null && message.startedAt!.isNotEmpty) {
      map['startedAt'] = message.startedAt!;
    }
    if (message.voicePlayback != null && message.voicePlayback!.isNotEmpty) {
      map['voicePlayback'] = message.voicePlayback!;
    }
    if (message.generationMs != null && message.generationMs!.isNotEmpty) {
      map['generationMs'] = message.generationMs!;
    }
    // What the model was told around a user message (prompt snapshot,
    // notes, loaded skills): the next request rebuilds the same bytes from
    // it, so the prompt cache keeps hitting (prompt_context.dart).
    if (message.modelContext != null && message.modelContext!.isNotEmpty) {
      map['modelContext'] = message.modelContext!;
    }
    // Preserve local delivery status + offline-queue id so a message that was
    // pending/failed/interrupted keeps its state (and "Continue generation"
    // affordance) across reload instead of silently reverting to "sent".
    final String? statusStr = message.statusString;
    if (statusStr != null) {
      map['status'] = statusStr;
    }
    if (message.queueId != null && message.queueId!.isNotEmpty) {
      map['queueId'] = message.queueId!;
    }
    // Answer-version pager: carry the variant archive + active index back into
    // the UI map so a reloaded regenerated answer keeps its ‹ k/n › pager and
    // can still switch between versions. `variants` stays a JSON string;
    // `activeVariant` is stringified (the map is String-valued).
    if (message.variants != null && message.variants!.isNotEmpty) {
      map['variants'] = message.variants!;
    }
    if (message.activeVariant != null) {
      map['activeVariant'] = message.activeVariant!.toString();
    }
    // A dictated message keeps its voice bubble across reload.
    if (message.inputMode != null && message.inputMode!.isNotEmpty) {
      map['inputMode'] = message.inputMode!;
    }
    if (message.voiceDurationMs != null &&
        message.voiceDurationMs!.isNotEmpty) {
      map['voiceDurationMs'] = message.voiceDurationMs!;
    }
    // The reply's token usage and a compaction summary survive reload.
    final String? usage = message.usage;
    if (usage != null && usage.isNotEmpty) {
      map['usage'] = usage;
    }
    final String? compactSummary = message.compactSummary;
    if (compactSummary != null && compactSummary.isNotEmpty) {
      map['compactSummary'] = compactSummary;
    }
    final String? signedReasoning = message.signedReasoning;
    if (signedReasoning != null && signedReasoning.isNotEmpty) {
      map['signedReasoning'] = signedReasoning;
    }
    final String? hostMid = message.hostMid; // checkpoints
    if (hostMid != null && hostMid.isNotEmpty) map['hostMid'] = hostMid;
    final String? agentReaction = message.agentReaction; // CHAT-288
    if (agentReaction != null && agentReaction.isNotEmpty) {
      map['agentReaction'] = agentReaction;
    }
    // A finished voice call keeps its card across reload.
    final String? voiceCall = message.voiceCall;
    if (voiceCall != null && voiceCall.isNotEmpty) {
      map['voiceCall'] = voiceCall;
    }
    return map;
  }

  /// Content keys that make up one answer variant — the swappable body of an
  /// assistant answer. Snapshotting copies these (plus [kVariantArchiveOnlyKeys]);
  /// switching a variant copies only these back onto the message's top level.
  static const List<String> kVariantContentKeys = <String>[
    'text',
    'reasoning',
    'contentBlocks',
    'toolCalls',
    'modelId',
    'provider',
    'voicePlayback',
    'generationMs',
    'tps',
    'images',
    'imageMetas',
    'imageCostEur',
    'imageGeneratedAt',
  ];

  /// Extra keys captured into a variant snapshot for round-trip completeness
  /// but never restored onto the top level when switching — the message keeps
  /// its own stable [ChatMessage.messageId] (UI key + artifact rollback anchor)
  /// and [ChatMessage.startedAt].
  static const List<String> kVariantArchiveOnlyKeys = <String>[
    'messageId',
    'startedAt',
    'sentAt',
  ];

  /// Build a variant snapshot of one assistant message's swappable content.
  /// Only present, non-empty keys are captured, mirroring the JSON guards on
  /// [ChatMessage.toJson].
  static Map<String, dynamic> variantSnapshotOf(Map<String, String> message) {
    final snapshot = <String, dynamic>{};
    for (final key in kVariantContentKeys) {
      final value = message[key];
      if (value != null && value.isNotEmpty) snapshot[key] = value;
    }
    for (final key in kVariantArchiveOnlyKeys) {
      final value = message[key];
      if (value != null && value.isNotEmpty) snapshot[key] = value;
    }
    return snapshot;
  }

  /// Decode the variant archive stored on a message map. Returns an empty list
  /// when absent or malformed.
  static List<Map<String, dynamic>> decodeVariants(String? variantsJson) {
    if (variantsJson == null || variantsJson.isEmpty) {
      return <Map<String, dynamic>>[];
    }
    try {
      final decoded = jsonDecode(variantsJson);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  /// Write a variant archive + active index onto [message]. [seed] holds the
  /// previously archived variants (the discarded answers) and [current] is the
  /// snapshot of the freshly generated answer, appended as the last (active)
  /// variant. Idempotent per call: it always rebuilds from `seed + current`.
  static void writeVariants({
    required Map<String, String> message,
    required List<Map<String, dynamic>> seed,
    required Map<String, dynamic> current,
  }) {
    final all = <Map<String, dynamic>>[...seed, current];
    message['variants'] = jsonEncode(all);
    message['activeVariant'] = '${all.length - 1}';
  }

  /// Switch [message] to variant [newIndex]: copy that variant's content keys
  /// onto the top level (removing any key the target variant lacks so stale
  /// images/tool cards do not linger) and update `activeVariant`. Returns true
  /// when the switch was applied.
  static bool switchVariant(Map<String, String> message, int newIndex) {
    final variants = decodeVariants(message['variants']);
    if (newIndex < 0 || newIndex >= variants.length) return false;
    final target = variants[newIndex];
    for (final key in kVariantContentKeys) {
      final value = target[key];
      if (value != null && value.toString().isNotEmpty) {
        message[key] = value.toString();
      } else {
        message.remove(key);
      }
    }
    message['activeVariant'] = '$newIndex';
    return true;
  }

  /// Finalize stale tool-call statuses in a raw message map.
  ///
  /// This heals orphaned `running/pending` tool calls that can remain after
  /// app/process interruptions. Returns `true` if the message was modified.
  static bool finalizeStaleToolCallsInRawMessage(Map<String, String> message) {
    var modified = false;

    final toolCallsJson = message['toolCalls'];
    if (toolCallsJson != null &&
        toolCallsJson.isNotEmpty &&
        !_knownWithoutStaleCalls(toolCallsJson)) {
      try {
        final decoded = jsonDecode(toolCallsJson);
        if (decoded is List) {
          final toolCalls = decoded
              .whereType<Map>()
              .map((item) => ToolCall.fromJson(Map<String, dynamic>.from(item)))
              .toList();
          if (_finalizeStaleToolCallsForRecovery(toolCalls)) {
            message['toolCalls'] = jsonEncode(
              toolCalls.map((call) => call.toJson()).toList(),
            );
            modified = true;
          } else {
            _rememberWithoutStaleCalls(toolCallsJson);
          }
        }
      } catch (_) {}
    }

    final contentBlocksJson = message['contentBlocks'];
    if (contentBlocksJson != null &&
        contentBlocksJson.isNotEmpty &&
        !_knownWithoutStaleCalls(contentBlocksJson)) {
      try {
        final decoded = jsonDecode(contentBlocksJson);
        if (decoded is List) {
          final blocks = decoded
              .whereType<Map>()
              .map(
                (item) =>
                    ContentBlock.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList();
          var blockModified = false;
          for (final block in blocks) {
            if (block.type == ContentBlockType.toolCalls &&
                block.toolCalls != null &&
                _finalizeStaleToolCallsForRecovery(block.toolCalls!)) {
              blockModified = true;
            }
          }
          if (blockModified) {
            message['contentBlocks'] = jsonEncode(
              blocks.map((block) => block.toJson()).toList(),
            );
            modified = true;
          } else {
            _rememberWithoutStaleCalls(contentBlocksJson);
          }
        }
      } catch (_) {}
    }

    return modified;
  }

  /// Payloads (`toolCalls` or `contentBlocks` JSON) already decoded once and
  /// found to hold no running or pending call.
  ///
  /// The recovery above runs over every message of a chat each time the chat
  /// is loaded, and decodes every payload to look. Its answer depends on the
  /// payload string alone, so a payload that had nothing to heal never has,
  /// and the next load of the same chat (in the Agents build: every agent
  /// switch) can skip the decode. Only the "nothing to heal" answer is kept.
  ///
  /// The payloads are plaintext of one account, so the set is emptied when the
  /// signed-in user changes ([_withoutStaleCallsOwner]).
  static final Set<String> _withoutStaleCalls = <String>{};
  static const int _withoutStaleCallsMax = 4000;
  static String? _withoutStaleCallsOwner;

  static bool _knownWithoutStaleCalls(String json) {
    final String? user = CurrentUser.id;
    if (user != _withoutStaleCallsOwner) {
      _withoutStaleCallsOwner = user;
      _withoutStaleCalls.clear();
      return false;
    }
    return _withoutStaleCalls.contains(json);
  }

  static void _rememberWithoutStaleCalls(String json) {
    if (_withoutStaleCalls.length >= _withoutStaleCallsMax) {
      _withoutStaleCalls.clear();
    }
    _withoutStaleCalls.add(json);
  }

  static bool _finalizeStaleToolCallsForRecovery(List<ToolCall> toolCalls) {
    return finalizeStaleToolCalls(toolCalls);
  }

  /// Decode images from JSON with caching support.
  static List<String>? decodeImages(
    String json,
    Map<String, List<String>?> cache,
  ) {
    if (cache.containsKey(json)) {
      return cache[json];
    }
    List<String>? parsed;
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        parsed = decoded.cast<String>();
      }
    } catch (_) {}
    cache[json] = parsed;
    return parsed;
  }

  /// Decode document attachments from JSON with caching support.
  static List<DocumentAttachment>? decodeAttachments(
    String json,
    Map<String, List<DocumentAttachment>?> cache,
  ) {
    if (cache.containsKey(json)) {
      return cache[json];
    }
    List<DocumentAttachment>? parsed;
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        parsed = decoded
            .whereType<Map>()
            .map(
              (item) =>
                  DocumentAttachment.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList();
      }
    } catch (_) {}
    cache[json] = parsed;
    return parsed;
  }

  /// Decode tool calls from JSON with caching support.
  static List<ToolCall>? decodeToolCalls(
    String json,
    Map<String, List<ToolCall>?> cache,
  ) {
    if (cache.containsKey(json)) {
      return cache[json];
    }
    List<ToolCall>? parsed;
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        parsed = decoded
            .whereType<Map>()
            .map((item) => ToolCall.fromJson(Map<String, dynamic>.from(item)))
            .toList();
      }
    } catch (_) {}
    cache[json] = parsed;
    return parsed;
  }

  /// Decode content blocks from JSON with caching support.
  static List<ContentBlock>? decodeContentBlocks(
    String json,
    Map<String, List<ContentBlock>?> cache,
  ) {
    if (cache.containsKey(json)) {
      return cache[json];
    }
    List<ContentBlock>? parsed;
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        parsed = decoded
            .whereType<Map>()
            .map(
              (item) => ContentBlock.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList();
      }
    } catch (_) {}
    cache[json] = parsed;
    return parsed;
  }

  /// Extracts artifact_ids emitted by `artifact_manager` tool calls inside a
  /// raw message map. Scans both the legacy `toolCalls` JSON and the newer
  /// `contentBlocks` JSON. Used on resend to delete artifacts that belonged
  /// to the AI message being replaced so no orphan cards linger in the chat.
  static Set<String> extractArtifactIdsFromRawMessage(
    Map<String, String> message,
  ) {
    final ids = <String>{};

    void scanCalls(List<ToolCall> calls) {
      for (final call in calls) {
        if (call.name != 'artifact_manager') continue;
        final raw = call.arguments['artifact_id'];
        if (raw is String && raw.trim().isNotEmpty) {
          ids.add(raw.trim());
        }
      }
    }

    final toolCallsJson = message['toolCalls'];
    if (toolCallsJson != null && toolCallsJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(toolCallsJson);
        if (decoded is List) {
          scanCalls(
            decoded
                .whereType<Map>()
                .map(
                  (item) => ToolCall.fromJson(Map<String, dynamic>.from(item)),
                )
                .toList(),
          );
        }
      } catch (_) {}
    }

    final contentBlocksJson = message['contentBlocks'];
    if (contentBlocksJson != null && contentBlocksJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(contentBlocksJson);
        if (decoded is List) {
          for (final item in decoded.whereType<Map>()) {
            final block = ContentBlock.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (block.type == ContentBlockType.toolCalls &&
                block.toolCalls != null) {
              scanCalls(block.toolCalls!);
            }
          }
        }
      } catch (_) {}
    }

    return ids;
  }

  /// Trim decode caches if they get too large.
  static void trimCachesIfNeeded(List<Map<dynamic, dynamic>> caches) {
    const int maxEntriesPerCache = 240;
    for (final cache in caches) {
      if (cache.length > maxEntriesPerCache) {
        cache.clear();
      }
    }
  }

  /// Reconstruct [AttachedFile] objects from stored JSON for resend.
  static List<AttachedFile> reconstructAttachedFilesForResend(
    Map<String, String> message,
    Uuid uuid,
  ) {
    final attachedFiles = <AttachedFile>[];
    final String? attachedFilesJson = message['attachedFilesJson'];

    if (attachedFilesJson != null && attachedFilesJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(attachedFilesJson);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              attachedFiles.add(
                AttachedFile.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to parse attachedFilesJson: $e');
        }
      }
    }

    if (attachedFiles.isNotEmpty) {
      return attachedFiles;
    }

    // Fallback for older messages.
    final String? attachmentsJson = message['attachments'];
    if (attachmentsJson != null && attachmentsJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(attachmentsJson);
        if (decoded is List) {
          for (final item in decoded.whereType<Map>()) {
            final data = Map<String, dynamic>.from(item);
            final String fileName = (data['fileName'] as String? ?? '').trim();
            final String markdownContent =
                (data['markdownContent'] as String? ?? '').trim();
            if (fileName.isEmpty || markdownContent.isEmpty) continue;
            attachedFiles.add(
              AttachedFile(
                id: uuid.v4(),
                fileName: fileName,
                markdownContent: markdownContent,
                isUploading: false,
                isImage: false,
              ),
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to parse attachments JSON: $e');
        }
      }
    }

    return attachedFiles;
  }

  /// Overwrite a stored message's attachment fields so the rendered bubble and
  /// any future edit/resend reflect [attachedFiles] (e.g. after the user removed
  /// an image while editing). Mirrors the field layout written on first send:
  ///   * `images`           — encrypted storage paths for image attachments,
  ///   * `attachments`      — document attachments (fileName + markdownContent),
  ///   * `attachedFilesJson`— full AttachedFile objects for resend.
  /// Fields are removed entirely when the corresponding set becomes empty.
  static void writeAttachmentsToMessage(
    Map<String, String> message,
    List<AttachedFile> attachedFiles,
  ) {
    final imagePaths = attachedFiles
        .where((f) => f.isImage && f.encryptedImagePath != null)
        .map((f) => f.encryptedImagePath!)
        .toList();
    if (imagePaths.isNotEmpty) {
      message['images'] = jsonEncode(imagePaths);
    } else {
      message.remove('images');
    }

    final documents = attachedFiles
        .where((f) => !f.isImage && f.markdownContent != null)
        .map(
          (f) => {'fileName': f.fileName, 'markdownContent': f.markdownContent},
        )
        .toList();
    if (documents.isNotEmpty) {
      message['attachments'] = jsonEncode(documents);
    } else {
      message.remove('attachments');
    }

    if (attachedFiles.isNotEmpty) {
      message['attachedFilesJson'] = jsonEncode(
        attachedFiles.map((f) => f.toJson()).toList(),
      );
    } else {
      message.remove('attachedFilesJson');
    }
  }

  /// Extract the user's original query from display text that may include
  /// attachment headers.
  static String extractResendUserQuery(
    String displayText,
    List<AttachedFile> attachedFiles,
  ) {
    final text = displayText.trim();
    if (text.isEmpty || attachedFiles.isEmpty) return text;

    final separatorIndex = text.indexOf('\n\n');
    if (separatorIndex < 0) {
      return _looksLikeGeneratedAttachmentHeader(text) ? '' : text;
    }

    final header = text.substring(0, separatorIndex).trim();
    if (!_looksLikeGeneratedAttachmentHeader(header)) return text;

    return text.substring(separatorIndex + 2).trim();
  }

  static bool _looksLikeGeneratedAttachmentHeader(String text) {
    if (text.startsWith('Documents: ')) return true;
    return RegExp(r'^\d+ images? attached(?:, Documents: .+)?$').hasMatch(text);
  }

  /// Build the user prompt for resending with attachments.
  static String buildResendUserPrompt(
    String userQuery,
    List<AttachedFile> attachedFiles,
  ) {
    final normalizedQuery = userQuery.trim();
    final documentFiles = attachedFiles
        .where(
          (file) =>
              !file.isImage &&
              file.markdownContent != null &&
              file.markdownContent!.isNotEmpty,
        )
        .toList(growable: false);

    if (documentFiles.isEmpty) {
      if (normalizedQuery.isNotEmpty) return normalizedQuery;
      final hasImageAttachments = attachedFiles.any(
        (file) => file.isImage && file.encryptedImagePath != null,
      );
      return hasImageAttachments ? '1 image attached' : '';
    }

    final markdownSections = documentFiles
        .map((file) {
          final safeName = file.fileName
              .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
              .replaceAll('"', "'")
              .trim();
          final content = file.markdownContent ?? '';
          final fence = _buildMarkdownFence(content);
          return 'Document: "$safeName"\n$fence\n$content\n$fence';
        })
        .join('\n\n');

    final effectiveQuery = normalizedQuery.isNotEmpty
        ? normalizedQuery
        : 'Please review the uploaded documents.';

    return '$markdownSections\n\nUser query: $effectiveQuery';
  }

  static String _buildMarkdownFence(String content) {
    var maxBacktickRun = 0;
    for (final match in RegExp(r'`+').allMatches(content)) {
      final runLength = match.group(0)?.length ?? 0;
      if (runLength > maxBacktickRun) maxBacktickRun = runLength;
    }
    final fenceLength = math.max(3, maxBacktickRun + 1);
    return List<String>.filled(fenceLength, '`').join();
  }

  /// Detect image MIME type from byte header.
  static String detectImageMimeType(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return 'image/gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'image/bmp';
    }
    return 'image/jpeg';
  }

  /// Build a [MessageRenderData] from a raw message map, using decode caches.
  static MessageRenderData buildMessageRenderData({
    required Map<String, String> raw,
    required int index,
    required int messageCount,
    required bool isStreaming,
    required Map<String, List<String>?> imagesCache,
    required Map<String, List<DocumentAttachment>?> attachmentsCache,
    required Map<String, List<ToolCall>?> toolCallsCache,
    required Map<String, List<ContentBlock>?> contentBlocksCache,
  }) {
    final String sender = raw['sender'] ?? 'ai';
    final String displayText = (raw['text'] ?? '').trimRight();
    final String reasoning = raw['reasoning'] ?? '';
    final bool isAiMessage = sender != 'user';
    final bool isStreamingMessage =
        isStreaming && index == messageCount - 1 && isAiMessage;
    // The turn's own clock. `startedAt` is stamped on the placeholder and
    // `generationMs` when the answer is saved, so a running turn counts up
    // from the first and a finished one shows the second unchanged. A user
    // message stamps it as it is created, which is what its bubble clock
    // shows; only the assistant's copy also drives the live counter, and
    // that reads it only while a turn streams.
    final DateTime? turnStartedAt = DateTime.tryParse(raw['startedAt'] ?? '');
    final int? workedForMs = isAiMessage
        ? int.tryParse(raw['generationMs'] ?? '')
        : null;
    final String? modelLabel = isAiMessage
        ? formatModelInfo(raw['modelId'], raw['provider'])
        : null;
    final String? modelProvider = isAiMessage
        ? (raw['provider'] ?? '').trim()
        : null;

    List<String>? images;
    final String? imagesJson = raw['images'];
    if (imagesJson != null && imagesJson.isNotEmpty) {
      images = decodeImages(imagesJson, imagesCache);
    }

    List<DocumentAttachment>? attachments;
    final String? attachmentsJson = raw['attachments'];
    if (attachmentsJson != null && attachmentsJson.isNotEmpty) {
      attachments = decodeAttachments(attachmentsJson, attachmentsCache);
    }

    final tpsStr = raw['tps'];
    final double? tps = (tpsStr != null && tpsStr.isNotEmpty)
        ? double.tryParse(tpsStr)
        : null;

    List<ToolCall>? toolCalls;
    final String? toolCallsJson = raw['toolCalls'];
    if (toolCallsJson != null && toolCallsJson.isNotEmpty) {
      toolCalls = decodeToolCalls(toolCallsJson, toolCallsCache);
    }

    List<ContentBlock>? parsedContentBlocks;
    final String? contentBlocksJson = raw['contentBlocks'];
    if (contentBlocksJson != null && contentBlocksJson.isNotEmpty) {
      parsedContentBlocks = decodeContentBlocks(
        contentBlocksJson,
        contentBlocksCache,
      );
    }

    final String? imageCostStr = raw['imageCostEur'];
    final double? imageCostEur = imageCostStr != null && imageCostStr.isNotEmpty
        ? double.tryParse(imageCostStr)
        : null;
    final String? imageGeneratedAtStr = raw['imageGeneratedAt'];
    final DateTime? imageGeneratedAt =
        imageGeneratedAtStr != null && imageGeneratedAtStr.isNotEmpty
        ? DateTime.tryParse(imageGeneratedAtStr)
        : null;
    final List<ImageMeta>? imageMetas = ImageMeta.decode(raw['imageMetas']);

    ChatMessageStatus? status;
    final statusRaw = raw['status'];
    if (statusRaw != null && statusRaw.isNotEmpty) {
      switch (statusRaw) {
        case 'pending':
          status = ChatMessageStatus.pending;
          break;
        case 'failed':
          status = ChatMessageStatus.failed;
          break;
        case 'sent':
          status = ChatMessageStatus.sent;
          break;
        case 'interrupted':
          status = ChatMessageStatus.interrupted;
          break;
      }
    }
    final queueId = raw['queueId'];
    final lastError = raw['lastError'];

    // Answer-version pager: how many variants exist and which is shown.
    int variantCount = 0;
    int variantIndex = 0;
    if (isAiMessage) {
      final variants = decodeVariants(raw['variants']);
      variantCount = variants.length;
      if (variantCount > 0) {
        final parsed = int.tryParse(raw['activeVariant'] ?? '') ?? 0;
        variantIndex = parsed.clamp(0, variantCount - 1);
      }
    }

    return MessageRenderData(
      sender: sender,
      displayText: displayText,
      reasoning: reasoning,
      // The status header belongs to the whole running turn, not only to the
      // part of it that produced reasoning tokens: while the request is still
      // travelling there is neither reasoning nor text, and that is exactly
      // the wait the reader most needs named.
      isReasoningStreaming: isStreamingMessage,
      modelLabel: modelLabel,
      modelProvider: modelProvider,
      tps: tps,
      usage: isAiMessage ? TurnUsage.tryDecode(raw['usage']) : null,
      images: images,
      imageMetas: imageMetas,
      imageCostEur: imageCostEur,
      imageGeneratedAt: imageGeneratedAt,
      attachments: attachments,
      toolCalls: toolCalls,
      contentBlocks: parsedContentBlocks,
      isStreamingMessage: isStreamingMessage,
      turnStartedAt: turnStartedAt,
      workedFor: workedForMs == null || workedForMs < 0
          ? null
          : Duration(milliseconds: workedForMs),
      status: status,
      queueId: queueId,
      lastError: lastError,
      variantIndex: variantIndex,
      variantCount: variantCount,
    );
  }
}

/// Message grouping — the one place that decides which rows form a run.
///
/// A messenger draws a run of consecutive messages from one sender as ONE
/// group: the touching corners go small, the gap inside the run goes tight.
/// Both chat screens used to derive that from the sender alone, so a run kept
/// running across a day divider and across a two-hour pause, and the divider
/// ended up inside a connected group. The divider and the flags now read the
/// same rules from here.
///
/// The clock of a row: what the day divider and the bubble stamp show. A row
/// carries `sentAt` when the client wrote it and `startedAt` when the turn
/// began; a replayed row can carry neither.
///
/// Memoized per stamp: every row build asks for its own time and its
/// neighbours' (day divider, run start, run end), and each answer is a parse
/// plus a local-time conversion — which on Linux is a time-zone lookup in
/// libc. A [DateTime] is immutable, so the same string always gives the same
/// answer.
DateTime? messageRowTime(Map<String, String> raw) =>
    _rowTimeFor(raw['sentAt'] ?? raw['startedAt'] ?? '');

/// How long the talk must rest before an Agents thread draws a new time
/// line ([messageOpensTimeDivider]).
const Duration kTimeDividerPause = Duration(hours: 1);

/// Whether the row at [index] opens a centred time line in an Agents
/// thread: the first dated row, a new local day, or the first row after a
/// pause of [kTimeDividerPause]. An undated row never opens one.
bool messageOpensTimeDivider(List<Map<String, String>> messages, int index) {
  final Map<String, String> row = messages[index];
  final DateTime? now = messageRowTime(row);
  if (now == null) return false;
  if (index <= 0) return true;
  final Map<String, String> previous = messages[index - 1];
  if (messageOpensDay(previous, row)) return true;
  final DateTime? before = messageRowTime(previous);
  if (before == null) return false;
  return now.difference(before) >= kTimeDividerPause;
}

/// The row key that marks an answer whose turn ended on an error (provider
/// error, broken stream, failed start). Only such an answer offers Retry.
const String kTurnErrorKey = 'turnError';

/// Sets or clears the error mark on an answer row as it is finalized. A
/// regenerate that succeeds clears the mark of the attempt before it.
void markTurnError(Map<String, String> row, {required bool failed}) {
  if (failed) {
    row[kTurnErrorKey] = '1';
  } else {
    row.remove(kTurnErrorKey);
    // The failure code of the attempt before (turn_continuation.dart).
    row.remove(kTurnErrorCodeKey);
  }
}

/// Row key of the failure code a turn ended on, in memory only. Same value
/// as `TurnContinuation.failureCodeKey`.
const String kTurnErrorCodeKey = 'turnErrorCode';

/// Whether the answer row ended on an error ([markTurnError]).
bool isTurnError(Map<String, String> row) => row[kTurnErrorKey] == '1';

const int _kRowTimeCacheCap = 4096;
final Map<String, DateTime?> _rowTimeCache = <String, DateTime?>{};
final Map<String, int> _rowLocalDayCache = <String, int>{};

DateTime? _rowTimeFor(String stamp) {
  if (stamp.isEmpty) return null;
  if (_rowTimeCache.containsKey(stamp)) return _rowTimeCache[stamp];
  if (_rowTimeCache.length >= _kRowTimeCacheCap) _rowTimeCache.clear();
  return _rowTimeCache[stamp] = DateTime.tryParse(stamp);
}

/// The local calendar day of a row's stamp as `yyyymmdd`, or null when the
/// row is undated. Memoized like [messageRowTime].
int? _rowLocalDay(Map<String, String> raw) {
  final String stamp = raw['sentAt'] ?? raw['startedAt'] ?? '';
  final int? cached = _rowLocalDayCache[stamp];
  if (cached != null) return cached;
  final DateTime? time = _rowTimeFor(stamp);
  if (time == null) return null;
  final DateTime local = time.toLocal();
  if (_rowLocalDayCache.length >= _kRowTimeCacheCap) _rowLocalDayCache.clear();
  return _rowLocalDayCache[stamp] =
      local.year * 10000 + local.month * 100 + local.day;
}

/// Whether a day divider is drawn above [row]. An undated row gets none — an
/// undated message is no evidence of a day.
bool messageOpensDay(Map<String, String>? previous, Map<String, String> row) {
  final int? day = _rowLocalDay(row);
  if (day == null) return false;
  final int? before = previous == null ? null : _rowLocalDay(previous);
  return before == null || before != day;
}

/// Whether the row at [index] opens a new run: it is the first row, the sender
/// changed, a day divider sits above it, or the sender paused for longer than
/// [kBubbleGroupPause].
bool messageStartsRun(List<Map<String, String>> messages, int index) {
  if (index <= 0) return true;
  final Map<String, String> previous = messages[index - 1];
  final Map<String, String> row = messages[index];
  if ((previous['sender'] ?? 'ai') != (row['sender'] ?? 'ai')) return true;
  if (messageOpensDay(previous, row)) return true;
  final DateTime? before = messageRowTime(previous);
  final DateTime? now = messageRowTime(row);
  if (before == null || now == null) return false;
  return now.difference(before).abs() > kBubbleGroupPause;
}

/// Whether the row at [index] closes its run: the last row, or the next row
/// opens a new one.
bool messageEndsRun(List<Map<String, String>> messages, int index) =>
    index >= messages.length - 1 || messageStartsRun(messages, index + 1);
