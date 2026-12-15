// lib/features/chat/models/chat_message.dart

/// Delivery status of a chat message in the local queue/UI.
///
/// - [sent]: server acknowledged or stored — default for historical messages
///   and the only state visible until offline support landed.
/// - [pending]: in the persistent offline queue, awaiting connectivity.
/// - [failed]: retried and gave up (non-retryable error or max attempts).
/// - [interrupted]: assistant stream was disposed/cancelled before its final
///   `done` event fired — the persisted body is partial and the UI offers a
///   "Continue generation" affordance.
enum ChatMessageStatus { sent, pending, failed, interrupted }

ChatMessageStatus? _statusFromString(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  switch (raw) {
    case 'pending':
      return ChatMessageStatus.pending;
    case 'failed':
      return ChatMessageStatus.failed;
    case 'sent':
      return ChatMessageStatus.sent;
    case 'interrupted':
      return ChatMessageStatus.interrupted;
  }
  return null;
}

/// Parse an int that may arrive as an int, a num, or a String — the UI map
/// stores `activeVariant` as a stringified int, while a decoded JSON payload
/// carries it as a number.
int? parseFlexibleInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

String? _statusToString(ChatMessageStatus? status) {
  if (status == null) return null;
  switch (status) {
    case ChatMessageStatus.sent:
      return 'sent';
    case ChatMessageStatus.pending:
      return 'pending';
    case ChatMessageStatus.failed:
      return 'failed';
    case ChatMessageStatus.interrupted:
      return 'interrupted';
  }
}

/// Represents a single message in a chat.
class ChatMessage {
  ChatMessage({
    required this.role,
    required this.text,
    this.reasoning,
    this.voicePlayback,
    this.replyContext,
    this.images,
    this.imageMetas,
    this.imageCostEur,
    this.imageGeneratedAt,
    this.attachments,
    this.attachedFilesJson,
    this.toolCalls,
    this.contentBlocks,
    this.modelId,
    this.provider,
    this.status,
    this.queueId,
    this.messageId,
    this.sentAt,
    this.startedAt,
    this.generationMs,
    this.variants,
    this.activeVariant,
    this.inputMode,
    this.voiceDurationMs,
    this.modelContext,
    this.usage,
    this.signedReasoning,
    this.compactSummary,
    this.hostMid, // checkpoints
    this.agentReaction, // CHAT-288
    this.voiceCall,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      role: json['role'] as String? ?? json['sender'] as String? ?? 'user',
      text: json['text'] as String? ?? '',
      reasoning: json['reasoning'] as String?,
      voicePlayback: json['voicePlayback'] as String?,
      replyContext: json['replyContext'] as String?,
      images: json['images'] as String?,
      imageMetas: json['imageMetas'] as String?,
      imageCostEur: json['imageCostEur'] as String?,
      imageGeneratedAt: json['imageGeneratedAt'] as String?,
      attachments: json['attachments'] as String?,
      attachedFilesJson: json['attachedFilesJson'] as String?,
      toolCalls: json['toolCalls'] as String?,
      contentBlocks: json['contentBlocks'] as String?,
      modelId: json['modelId'] as String?,
      provider: json['provider'] as String?,
      status: _statusFromString(json['status'] as String?),
      queueId: json['queueId'] as String?,
      messageId: json['messageId'] as String?,
      sentAt: json['sentAt']?.toString(),
      startedAt: json['startedAt']?.toString(),
      generationMs: json['generationMs']?.toString(),
      variants: json['variants'] as String?,
      activeVariant: parseFlexibleInt(json['activeVariant']),
      inputMode: json['inputMode'] as String?,
      voiceDurationMs: json['voiceDurationMs']?.toString(),
      modelContext: json['modelContext'] as String?,
      usage: json['usage'] as String?,
      signedReasoning: json['signedReasoning'] as String?,
      compactSummary: json['compactSummary'] as String?,
      hostMid: json['hostMid']?.toString(), // checkpoints
      agentReaction: json['agentReaction']?.toString(), // CHAT-288
      voiceCall: json['voiceCall'] as String?,
    );
  }

  final String role;
  final String text;
  final String? reasoning;

  /// Encrypted voice playback metadata; [text] contains only what was heard.
  final String? voicePlayback;
  final String? replyContext;
  final String? images;

  /// JSON-encoded list of per-image metadata objects aligned with [images].
  /// Each entry: `{"source": "generated"|"fetched", "caption": "..."}`.
  /// Absent for legacy messages — fall back to message-level metadata.
  final String? imageMetas;
  final String? imageCostEur;
  final String? imageGeneratedAt;
  final String? attachments;
  final String? attachedFilesJson;
  final String? toolCalls;

  /// JSON-encoded list of [ContentBlock] objects representing the ordered
  /// content of an AI response.  When present, the UI renders these blocks
  /// in sequence instead of the flat text + tool-calls layout.
  final String? contentBlocks;

  final String? modelId;
  final String? provider;

  /// Local-only delivery status. `null` is treated as [ChatMessageStatus.sent]
  /// so existing chats stay unchanged.
  final ChatMessageStatus? status;

  /// Optional offline-queue id linking this user message to its pending entry
  /// in [OfflineQueueService]. Local-only.
  final String? queueId;

  /// Stable id assigned to an assistant message at placeholder creation time.
  /// Persisted so the artifact rollback path (regenerate / resend) can match
  /// `artifact_versions.message_id` rows across reloads. `null` for legacy
  /// messages that pre-date the field; the rollback then falls back to
  /// hard-deleting any artifacts created by the discarded message via the
  /// `artifacts.message_id` link (which has been populated since artifact
  /// creation was introduced).
  final String? messageId;

  /// Actual message timestamp (ISO-8601), independent of the run-duration
  /// clock. Null for historical messages whose host supplied no timestamp.
  final String? sentAt;

  /// When the request for this answer went out, ISO-8601. Stamped on the
  /// placeholder, so the header can count from the send rather than from
  /// the first tool call.
  final String? startedAt;

  /// How long the turn took, in whole milliseconds, written down when the
  /// answer was saved. Absent on messages from before it was recorded —
  /// the header then falls back to the tool-call stamps.
  final String? generationMs;

  /// JSON-encoded `List` of answer-variant snapshots for a regenerated
  /// assistant message. Each entry captures the swappable content of one
  /// answer (`text`, `reasoning`, `contentBlocks`, `toolCalls`, `modelId`,
  /// `provider`, `generationMs`, `startedAt`, `messageId`, `images`,
  /// `imageMetas`, `imageCostEur`, `imageGeneratedAt`). The currently shown
  /// answer lives in the message's own top-level fields; this list is the
  /// archive the OpenAI-style pager switches between. `null`/absent for
  /// messages that were never regenerated (legacy + first answers).
  final String? variants;

  /// Index into [variants] of the answer currently shown at top level.
  /// `null` when there are no variants.
  final int? activeVariant;

  /// How the user wrote this message: `'voice'` when it was dictated with
  /// the composer microphone, absent (null) for a typed one. Only the look
  /// of the bubble depends on it; no audio is stored. An older app ignores
  /// the field and shows the message as typed.
  final String? inputMode;

  /// Length of the dictation in whole milliseconds, when it is known.
  final String? voiceDurationMs;

  /// User messages: what the model was told around this message, as JSON
  /// (`TurnPromptContext`, lib/features/chat/prompt_cache/prompt_context.dart):
  /// the chat's prompt snapshot, `[memory updated]` style notes and the
  /// skills loaded in this turn. Rebuilding the history from it gives the
  /// bytes that were sent, so the provider's prompt cache keeps hitting. Never
  /// shown. An older app ignores the field.
  ///
  /// Bounded in storage (`PromptContextLedger.storedContextOf`): the snapshot
  /// is stored once per chat, a later change only as the fields that changed
  /// (`stateDiff`), a skill body the transcript holds is not stored twice,
  /// and a transcript over the replay budget (never replayed) keeps only its
  /// size and skill names. Older, unbounded values still load.
  final String? modelContext;

  /// Assistant messages: the token usage of the reply (`TurnUsage.encode`,
  /// lib/features/chat/models/turn_usage.dart: prompt, completion, total and cached
  /// tokens). The meta line and the stats row read it after a reload, and
  /// the context estimate anchors on it (`TokenEstimator.anchoredPrompt
  /// Tokens`). Absent on older messages; an older app ignores it.
  final String? usage;

  /// Assistant messages: the answer's signed reasoning blocks with the model
  /// and request prefix they are bound to (`SignedReasoning` JSON,
  /// lib/features/chat/prompt_cache/reasoning_replay.dart). Sent back only to the
  /// same model after the same prefix. Absent on most messages; an older
  /// app ignores it.
  final String? signedReasoning;

  /// User messages: a summary of everything before this message, as JSON
  /// (`CompactionRecord`, lib/features/chat/services/chat_compaction.dart). The newest one
  /// in a chat makes the history start with the summary and continue with
  /// this message (docs/GOTCHAS.md, "Chat compaction"). Stored encrypted
  /// with the rest of the payload. An older app ignores it and sends the
  /// whole history.
  final String? compactSummary;

  /// Agents threads: the host's message-store row id (`mid`) of a replayed
  /// message, so "Fork from here" can name it (docs/WIRE_CONTRACT.md,
  /// "Checkpoints, rewind and fork"). Null for every other chat.
  final String? hostMid;

  /// Agents threads: the agent's emoji on this user message, from its
  /// `react` tool (docs/REACTIONS.md, CHAT-288). Null for every other row.
  final String? agentReaction;

  /// A finished voice call: the `VoiceCallRecord` JSON (turns, cards,
  /// summary, open requests). The row draws as the call card; its [text]
  /// is the summary the chat model reads, never the transcript
  /// (docs/VOICE_CALL_LAYER.md). An older app ignores the field and shows
  /// [text] as an answer.
  final String? voiceCall;

  /// [generationMs] as a duration, or null when it was never recorded or
  /// cannot be read.
  Duration? get workedFor {
    final ms = int.tryParse(generationMs ?? '');
    if (ms == null || ms < 0) return null;
    return Duration(milliseconds: ms);
  }

  // Alias for backwards compatibility
  String get sender => role == 'assistant' ? 'ai' : role;

  /// Effective status — defaults to [ChatMessageStatus.sent] for legacy rows.
  ChatMessageStatus get effectiveStatus => status ?? ChatMessageStatus.sent;

  /// Wire string for [status] (`null` when unset), matching the persisted
  /// `status` field so raw-map bridges can round-trip it without duplicating
  /// the enum switch.
  String? get statusString => _statusToString(status);

  ChatMessage copyWith({
    String? role,
    String? text,
    String? reasoning,
    String? voicePlayback,
    String? replyContext,
    String? images,
    String? imageMetas,
    String? imageCostEur,
    String? imageGeneratedAt,
    String? attachments,
    String? attachedFilesJson,
    String? toolCalls,
    String? contentBlocks,
    String? modelId,
    String? provider,
    ChatMessageStatus? status,
    String? queueId,
    String? messageId,
    String? sentAt,
    String? startedAt,
    String? generationMs,
    String? variants,
    int? activeVariant,
    String? inputMode,
    String? voiceDurationMs,
    String? modelContext,
    String? usage,
    String? signedReasoning,
    String? compactSummary,
    String? hostMid,
    String? agentReaction,
    String? voiceCall,
  }) {
    return ChatMessage(
      role: role ?? this.role,
      text: text ?? this.text,
      reasoning: reasoning ?? this.reasoning,
      voicePlayback: voicePlayback ?? this.voicePlayback,
      replyContext: replyContext ?? this.replyContext,
      images: images ?? this.images,
      imageMetas: imageMetas ?? this.imageMetas,
      imageCostEur: imageCostEur ?? this.imageCostEur,
      imageGeneratedAt: imageGeneratedAt ?? this.imageGeneratedAt,
      attachments: attachments ?? this.attachments,
      attachedFilesJson: attachedFilesJson ?? this.attachedFilesJson,
      toolCalls: toolCalls ?? this.toolCalls,
      contentBlocks: contentBlocks ?? this.contentBlocks,
      modelId: modelId ?? this.modelId,
      provider: provider ?? this.provider,
      status: status ?? this.status,
      queueId: queueId ?? this.queueId,
      messageId: messageId ?? this.messageId,
      sentAt: sentAt ?? this.sentAt,
      startedAt: startedAt ?? this.startedAt,
      generationMs: generationMs ?? this.generationMs,
      variants: variants ?? this.variants,
      activeVariant: activeVariant ?? this.activeVariant,
      inputMode: inputMode ?? this.inputMode,
      voiceDurationMs: voiceDurationMs ?? this.voiceDurationMs,
      modelContext: modelContext ?? this.modelContext,
      usage: usage ?? this.usage,
      signedReasoning: signedReasoning ?? this.signedReasoning,
      compactSummary: compactSummary ?? this.compactSummary,
      hostMid: hostMid ?? this.hostMid,
      agentReaction: agentReaction ?? this.agentReaction,
      voiceCall: voiceCall ?? this.voiceCall,
    );
  }

  Map<String, dynamic> toJson() => {
    'role': role,
    'text': text,
    if (voicePlayback != null && voicePlayback!.isNotEmpty)
      'voicePlayback': voicePlayback,
    if (reasoning != null && reasoning!.isNotEmpty) 'reasoning': reasoning,
    if (replyContext != null && replyContext!.isNotEmpty)
      'replyContext': replyContext,
    if (images != null && images!.isNotEmpty) 'images': images,
    if (imageMetas != null && imageMetas!.isNotEmpty) 'imageMetas': imageMetas,
    if (imageCostEur != null && imageCostEur!.isNotEmpty)
      'imageCostEur': imageCostEur,
    if (imageGeneratedAt != null && imageGeneratedAt!.isNotEmpty)
      'imageGeneratedAt': imageGeneratedAt,
    if (attachments != null && attachments!.isNotEmpty)
      'attachments': attachments,
    if (attachedFilesJson != null && attachedFilesJson!.isNotEmpty)
      'attachedFilesJson': attachedFilesJson,
    if (toolCalls != null && toolCalls!.isNotEmpty) 'toolCalls': toolCalls,
    if (contentBlocks != null && contentBlocks!.isNotEmpty)
      'contentBlocks': contentBlocks,
    if (modelId != null && modelId!.isNotEmpty) 'modelId': modelId,
    if (provider != null && provider!.isNotEmpty) 'provider': provider,
    if (_statusToString(status) != null) 'status': _statusToString(status),
    if (queueId != null && queueId!.isNotEmpty) 'queueId': queueId,
    if (messageId != null && messageId!.isNotEmpty) 'messageId': messageId,
    if (sentAt != null && sentAt!.isNotEmpty) 'sentAt': sentAt,
    if (startedAt != null && startedAt!.isNotEmpty) 'startedAt': startedAt,
    if (generationMs != null && generationMs!.isNotEmpty)
      'generationMs': generationMs,
    if (variants != null && variants!.isNotEmpty) 'variants': variants,
    if (activeVariant != null) 'activeVariant': activeVariant,
    if (inputMode != null && inputMode!.isNotEmpty) 'inputMode': inputMode,
    if (voiceDurationMs != null && voiceDurationMs!.isNotEmpty)
      'voiceDurationMs': voiceDurationMs,
    if (modelContext != null && modelContext!.isNotEmpty)
      'modelContext': modelContext,
    if (usage case final String u when u.isNotEmpty) 'usage': u,
    if (signedReasoning case final String r when r.isNotEmpty)
      'signedReasoning': r,
    if (compactSummary case final String c when c.isNotEmpty)
      'compactSummary': c,
    if (hostMid case final String m when m.isNotEmpty) 'hostMid': m,
    if (agentReaction case final String r when r.isNotEmpty) 'agentReaction': r,
    if (voiceCall case final String v when v.isNotEmpty) 'voiceCall': v,
  };
}
