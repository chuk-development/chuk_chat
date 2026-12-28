// lib/features/chat/messages/message_bubble.dart
//
// The chat message bubble. This file is the library root: it owns the imports,
// the shared spacing / regex / preference constants, the [MessageBubble]
// widget, and the core [_MessageBubbleState] (fields + lifecycle + build). The
// heavy rendering is split across `part` files by concern:
//
//   message_bubble/models.dart       — data + render-segment types
//   message_bubble/layout.dart       — user/AI containers + the two layouts
//   message_bubble/chrome.dart       — action bars + pending/failed status
//   message_bubble/rich_blocks.dart  — <chart>/<map>/<email>/<news>/… blocks
//   message_bubble/tools.dart        — tool timeline, detail sheet, artifacts
//   message_bubble/images.dart       — image grids, loaders, attachment chips
//   message_bubble/cards.dart        — thumbnail, artifact card, news card
//
// Every part is `part of` this library, so the split is purely physical: the
// private members below stay reachable from each part with no API change.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:chuk_chat/core/network/favicon.dart';
import 'package:chuk_chat/features/voice/widgets/voice_playback_caption.dart';
import 'package:chuk_chat/features/voice/voice_playback_context.dart';
import 'package:chuk_chat/features/chat/models/chat_message.dart'
    show ChatMessageStatus;
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/models/stream_phase.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/agents/activity/agent_activity_model.dart';
import 'package:chuk_chat/features/agents/activity/agent_activity_timeline.dart';
import 'package:chuk_chat/features/agents/activity/source_list.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';
import 'package:chuk_chat/features/agents/activity/agents_live_status.dart';
import 'package:chuk_chat/features/agents/activity/tool_activity_category.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/terminal_block.dart';
import 'package:chuk_chat/features/agents/services/agents_approval_grants.dart';
import 'package:chuk_chat/features/agents/approvals/agents_approval_row.dart';
import 'package:chuk_chat/features/agents/thread/agents_reconnect_card.dart';
import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';
import 'package:chuk_chat/features/agents/thread/agents_context_chip.dart';
import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/settings/services/app_theme_service.dart';
import 'package:chuk_chat/features/automations/services/automation_message.dart';
import 'package:chuk_chat/shared/theme/chat_font_resolver.dart';
import 'package:chuk_chat/features/chat/streaming/streaming_manager.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_document.dart';
import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';
import 'package:chuk_chat/core/files/file_save_service.dart';
import 'package:chuk_chat/features/media/widgets/image_delete_dialog.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/features/media/services/image_display_loader.dart';
import 'package:chuk_chat/features/tools/parsing/ask_user_args.dart';
import 'package:chuk_chat/core/data/lenient_json.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/chart_widget.dart';
import 'package:chuk_chat/features/artifacts/widgets/diff_widget.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/email_draft_card.dart';
import 'package:chuk_chat/features/maps/widgets/map_block_renderer.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/weather_widget.dart';
import 'package:chuk_chat/features/tools/parsing/tool_detail_format.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/features/media/widgets/media_tab_action.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';
import 'package:chuk_chat/features/openui/openui_message_block.dart';
import 'package:chuk_chat/features/openui/openui_fence.dart';
import 'package:chuk_chat/features/chat/messages/growing_text_scan.dart';
import 'package:chuk_chat/features/chat/models/chat_reply.dart';
import 'package:chuk_chat/shared/components/app_sheet.dart';
import 'package:chuk_chat/shared/widgets/menu_tile_group.dart';
import 'package:chuk_chat/features/chat/messages/messenger_context_menu.dart';
import 'package:chuk_chat/features/chat/messages/message_reaction_badge.dart';
import 'package:chuk_chat/features/agents/activity/turn_status.dart'
    show isMeasuredTurnLength;
import 'package:chuk_chat/features/chat/messages/reaction_popover.dart';
import 'package:chuk_chat/features/settings/services/mobile_chat_preferences.dart';
import 'package:chuk_chat/features/chat/messages/messenger_typing_indicator.dart';
import 'package:chuk_chat/features/agents/thread/agent_thread_accent.dart';
import 'package:chuk_chat/features/agents/thread/agents_bubble_hover_actions.dart';
import 'package:chuk_chat/features/chat/messages/bubble/web_search_sources.dart';
import 'package:chuk_chat/features/chat/messages/bubble/voice_message_bubble.dart';
import 'package:chuk_chat/features/chat/messages/bubble/outbox_status_line.dart';
import 'package:chuk_chat/features/media/widgets/image_viewer.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_card.dart';
import 'package:chuk_chat/features/media/widgets/document_viewer.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_viewer.dart'
    show saveChatFile;
import 'package:chuk_chat/features/chat/documents/file_viewer_shell.dart'
    show unwrapPlainTextFileMarkdown;
import 'package:chuk_chat/features/artifacts/spreadsheet/spreadsheet_parser.dart'
    show SpreadsheetDocument;
import 'package:chuk_chat/features/artifacts/spreadsheet/widgets/spreadsheet_viewer.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';
import 'package:chuk_chat/features/artifacts/widgets/sandbox_artifact_block.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/theme/color_extensions.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/shared/expressive/bubble_shape.dart'
    show
        bubblePositionFromFlags,
        bubblePositionInStack,
        bubbleRadius,
        kBubbleGapBetweenGroups,
        userMessageMargin;
import 'package:chuk_chat/features/chat/messages/answer_blocks/ask_user_card.dart';
import 'package:chuk_chat/features/connectors/widgets/mcp_connect_card.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_availability.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/office/chat/office_tool_card.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:chuk_chat/core/data/json_helpers.dart';
import 'package:chuk_chat/core/encryption/secret_mask.dart';
import 'package:chuk_chat/shared/text/masked_secret_text.dart';
import 'package:chuk_chat/shared/text/linkified_text.dart';
import 'package:chuk_chat/features/chat/models/turn_usage.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/agents/files/agents_attachments.dart'
    show AgentsAttachmentInfo;
import 'package:chuk_chat/features/agents/thread/agents_attachment_chips.dart'
    show AgentsAttachmentChips;
import 'package:chuk_chat/features/media/widgets/display_size_image.dart';
import 'package:chuk_chat/features/office/widgets/office_open_action.dart';

part 'bubble/models.dart';
part 'bubble/layout.dart';
part 'bubble/chrome.dart';
part 'bubble/rich_blocks.dart';
part 'bubble/tools.dart';
part 'bubble/images.dart';
part 'bubble/cards.dart';

// ─── Vertical rhythm ─────────────────────────────────────────────────────
// Block widgets (the things the message body stacks vertically — text
// paragraphs, tool-call bars, reasoning cards, artifact cards, sandbox
// artifacts, info status bars, image grids, attachment chips, ask-user
// cards, etc.) MUST render with NO external margin. Callers (the layout
// methods _buildClassicLayout / _buildContentBlocksLayout) own every gap
// between sibling blocks via explicit SizedBox using one of the constants
// below.
//
// This is the single source of truth for vertical spacing. Picking a
// constant by what the gap MEANS, not by pixel value, keeps the layout
// readable and prevents the "hidden margin under one widget that
// silently adds to a caller-side SizedBox" bug class (see
// b8e4414 + ce91f6b).

/// Gap between two sibling "block" rounds inside the same assistant
/// message — e.g. between a text paragraph and the next tool-call bar,
/// or between two consecutive tool-call bars across rounds.
const double _kBlockGap = 8;

/// Gap between a tool-call bar and its attached artifact cards, and
/// between consecutive artifact cards in the same stack. Smaller than
/// _kBlockGap because artifacts visually belong to the bar above them.
const double _kArtifactGap = 6;

/// Gap between sibling expandable cards stacked inside the expanded
/// section of a tool-call bar / info status bar. Same value as the
/// artifact gap by coincidence — they're conceptually different (this
/// is intra-bar list spacing, not block-to-block spacing).
const double _kCardStackGap = 6;

/// Air under the "Thought for 4s" bar, before the answer starts.
///
/// Tighter than a card stack: the bar is a label on the answer below it, not
/// a block of its own, and at the card gap it read as detached.
const double _kInfoBarGap = 2;

/// Visible air around a file an agent hands over: between the answer text
/// and the file card, and between the card and what follows it (the meta
/// line or the action row). One value, so the card sits evenly between them.
const double _kFileGap = 12;

/// The air above every answer block of an Agents thread, and above the
/// typing dots of a turn that is still working: one value for all of them,
/// whatever came before, so consecutive answers sit evenly (CHAT-256).
const double _kAgentsAnswerGap = 6;

/// AI action / user long-press action bars share this fixed height on mobile
/// so the two button strips look the same size.
const double _kMobileBottomBarHeight = 36.0;

/// Regex to find visual output blocks (`<chart>`, `<map>`, `<email>`,
/// `<weather>`, `<news>`, `<image>`, `<diff>`).
final RegExp _richBlockRegex = RegExp(
  r'<\s*(chart|map|email|weather|news|image|diff)\s*>([\s\S]*?)<\s*/\s*\1\s*>',
  multiLine: true,
  caseSensitive: false,
);

final RegExp _visualBlockStartRegex = RegExp(
  r'<\s*(chart|map|email|weather|news|image|diff)\b',
  caseSensitive: false,
);

/// The opening tag of a [_richBlockRegex] block.
final RegExp _richBlockOpenerRegex = RegExp(
  r'<\s*(chart|map|email|weather|news|image|diff)\s*>',
  caseSensitive: false,
);

/// A program fence needs `openui` in its opening line.
final RegExp _openUiWordRegex = RegExp('openui', caseSensitive: false);

/// Matches `<diff>...</diff>` blocks embedded in tool results.
final RegExp _diffBlockRegex = RegExp(
  r'<\s*diff\s*>([\s\S]*?)<\s*/\s*diff\s*>',
  caseSensitive: false,
);

final RegExp _attachmentHeaderRe = RegExp(
  r'^\d+ images? attached(?:, Documents: .+)?$',
);

/// Default chat font family, resolved once. Used when the user has explicitly
/// picked the system font (the historic Arimo default).
final String _kAiResponseFontFamilyDefault = kFontFamilyArimo;

/// Cross-instance cache of the two display preferences, so a freshly built
/// bubble can render with the last known value before its own async load
/// resolves. Written by [_MessageBubbleState._loadPreferences].
bool? _cachedShowReasoningTokens;
bool? _cachedShowModelInfo;

class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.isUser,
    this.messengerMode = false,
    this.startsNewGroup = true,
    this.endsGroup = true,
    this.maxWidth,
    this.actions = const <MessageBubbleAction>[],
    this.reasoning,
    this.voicePlayback,
    this.isVoiceInput = false,
    this.voiceInputDuration,
    this.isReasoningStreaming = false,
    this.modelLabel,
    this.modelProvider,
    this.tps,
    this.usage,
    this.showReasoningTokens,
    this.showModelInfo,
    this.showTps,
    this.toolCalls,
    this.showToolCalls = true,
    this.contentBlocks,
    this.isStreamingMessage = false,
    this.chatId,
    this.turnStartedAt,
    this.sentAt,
    this.workedFor,
    this.images,
    this.imageMetas,
    this.attachments,
    this.agentsAttachments,
    this.imageCostEur,
    this.imageGeneratedAt,
    this.onAskUserAnswer,
    this.onConnectMcpServer,
    this.userMessageActions = const <MessageBubbleAction>[],
    this.useSharedSelectionArea = false,
    this.status,
    this.turnFailed = false,
    this.queueId,
    this.lastError,
    this.onRetryPending,
    this.onContinueGeneration,
    this.variantIndex = 0,
    this.variantCount = 0,
    this.onPrevVariant,
    this.onNextVariant,
    this.onReply,
    this.onEditRequested,
    this.reaction,
    this.onReaction,
    this.agentReaction,
    this.senderLabel,
    this.mentionHandles = const <String>{},
    this.uniformAnswerBubbles = false,
    this.messageId,
    this.onOpenUiMessage,
  });

  final String message;

  /// A stable id of this message. It keys the form values and `$state` of
  /// the OpenUI views in the answer, so they survive a scroll or a stream
  /// rebuild. `null`: the views keep no memory.
  final String? messageId;

  /// Sends a user message in the same chat. An OpenUI view in the answer
  /// calls it for a button, a follow-up or a form submit (the text comes
  /// from `OpenUiActionHandler.composeMessage`). `null`: those controls do
  /// nothing; links still open.
  final ValueChanged<String>? onOpenUiMessage;
  final VoidCallback? onReply;
  final VoidCallback? onEditRequested;
  final String? reaction;
  final ValueChanged<String>? onReaction;

  /// The agent's emoji on this message (docs/REACTIONS.md, CHAT-288): 👀
  /// while it works on the user's message, or what it chose with `react`.
  /// Drawn in the same badge as [reaction], never marked as the reader's.
  final String? agentReaction;

  /// Who is talking, drawn above the first bubble of the run.
  ///
  /// A one-to-one thread leaves this null — there is exactly one other sender,
  /// so naming it over every run is noise. A group room passes it, because a
  /// run there could be any of several agents. The label rides INSIDE the
  /// run gap (the bubble gives its own top margin up to it), so a named run
  /// and an unnamed one keep the same rhythm.
  final Widget? senderLabel;

  /// A group's handles, lower case (`mention_text.dart`): an `@handle` of a
  /// member (or `@all`) is marked in the text, in the user's line and in an
  /// answer. Empty (every one-to-one chat): nothing is marked.
  final Set<String> mentionHandles;

  /// Every answer bubble takes one shape and one gap above it, as in an
  /// Agents thread (CHAT-256). A Sidekick thread gets it from its chat id;
  /// a group, which has no chat id, asks for it here (CHAT-286).
  final bool uniformAnswerBubbles;

  /// The messenger thread's behaviour: the long-press menu instead of the
  /// action bars, the reply quote, the reaction chip, live tool calls and the
  /// quiet work line. The look stays chuk_chat's.
  final bool messengerMode;
  final bool
  isUser; // true for bot, false for user in voice mode (to match image)
  // In regular chat, true for user, false for AI.
  final bool startsNewGroup;
  final bool endsGroup; // Last message before sender changes (shows tail)
  final double? maxWidth; // Neue optionale Eigenschaft für responsive Breite
  final List<MessageBubbleAction> actions;
  final String? reasoning;
  final String? voicePlayback;

  /// The user dictated this message: it draws as a voice bubble with the
  /// transcript folded. No audio exists behind it.
  final bool isVoiceInput;

  /// Length of the dictation, when it is known.
  final Duration? voiceInputDuration;
  final bool isReasoningStreaming;
  final String? modelLabel;
  final String? modelProvider;
  final double? tps; // Tokens per second metric

  /// Token usage of this answer (prompt, completion, cached), when the
  /// server reported it. Null on older answers and while streaming.
  final TurnUsage? usage;

  final bool? showReasoningTokens;
  final bool? showModelInfo;
  final bool? showTps;
  final List<ToolCall>? toolCalls;
  final bool showToolCalls;

  /// Ordered content blocks for interleaved AI responses.
  /// When present and non-empty, the bubble renders these in sequence
  /// instead of the flat text + single-tool-calls-bar layout.
  final List<ContentBlock>? contentBlocks;

  /// Whether this message is currently being streamed. Used with
  /// [contentBlocks] to show trailing text from the active streaming pass.
  final bool isStreamingMessage;

  /// The chat this message belongs to. The status header looks the live
  /// stream phase up by it, so the wording is read from the stream that is
  /// actually running rather than guessed from a global "active chat".
  final String? chatId;

  /// When the request behind this answer went out, so the activity header
  /// can count real seconds from the send rather than from the first tool
  /// call — which on a slow turn starts long after the reader began waiting.
  final DateTime? turnStartedAt;

  /// Actual message timestamp, distinct from the generation stopwatch.
  /// Null on undated legacy rows; never synthesised from the render clock.
  /// The bubble draws no clock, so this only travels into the long-press
  /// preview.
  final DateTime? sentAt;

  /// The finished turn's length as it was written down. Once present the
  /// header shows it unchanged, so reopening a chat cannot produce a
  /// different number than the one the reader watched arrive.
  final Duration? workedFor;

  final List<String>? images; // Base64 data URLs of images

  /// Per-image metadata aligned with [images]. Distinguishes fetched vs
  /// generated and carries the AI-supplied caption rendered under each image.
  final List<ImageMeta>? imageMetas;
  final List<DocumentAttachment>? attachments; // Document attachments

  /// The files a user sent to an Agents task (a live send's sealed files,
  /// or the host's replayed list), drawn as rows on the user bubble.
  final List<AgentsAttachmentInfo>? agentsAttachments;
  final double? imageCostEur;
  final DateTime? imageGeneratedAt;

  /// Called when the user taps an option button on an ask_user tool call.
  /// When non-null, the bubble renders interactive option buttons extracted
  /// from the most recent ask_user tool call in this message.
  final ValueChanged<String>? onAskUserAnswer;

  /// Called with the catalogue id when the user taps Connect on an inline
  /// MCP connect card (from a completed `request_mcp_server` tool call).
  /// When non-null, the bubble renders a Connect card for the most recent
  /// such call in this message.
  final ValueChanged<String>? onConnectMcpServer;

  /// Actions shown in a popup menu on long-press for user messages.
  /// These are hidden by default and only appear on long-press, matching
  /// the UX pattern of ChatGPT, Gemini, etc.
  final List<MessageBubbleAction> userMessageActions;
  final bool useSharedSelectionArea;

  /// Local offline-delivery status. Only rendered for user messages. `null`
  /// behaves like [ChatMessageStatus.sent].
  final ChatMessageStatus? status;

  /// The answer's turn ended on an error after the host's own retries
  /// (`turnError`, CHAT-64). An Agents thread draws it as a quiet status
  /// line, never as a bubble with a Resend.
  final bool turnFailed;

  /// The offline outbox row of this (user) message. The status line under
  /// the bubble reads the row's state by this id.
  final String? queueId;

  /// Last error text shown in the failed-status tooltip.
  final String? lastError;

  /// Retry for a pending/failed message that has no outbox row (an Agents
  /// outbox entry). A message with a row retries that row itself.
  final VoidCallback? onRetryPending;

  /// Called when the user taps the inline "Continue generation" button on
  /// an assistant message that was cut off mid-stream (status =
  /// [ChatMessageStatus.interrupted]). When null no button is rendered.
  final VoidCallback? onContinueGeneration;

  /// Zero-based index of the answer variant currently shown, for the
  /// OpenAI-style ‹ k/n › pager on a regenerated assistant answer.
  final int variantIndex;

  /// Total number of answer variants. The pager renders only when this is
  /// greater than 1.
  final int variantCount;

  /// Switch to the previous / next answer variant. Null (or when at the
  /// respective end) disables that arrow.
  final VoidCallback? onPrevVariant;
  final VoidCallback? onNextVariant;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  /// True while the long-press menu shows this message (CHAT-288). The
  /// bubble in the thread is then not painted: the menu draws its own copy
  /// on top, and the blurred original around it read as a coloured glow.
  bool _messengerMenuOpen = false;

  /// Files this answer produced. They are pulled out of the bubble while the
  /// body is built and drawn under it as messages of their own, so a document
  /// arrives the way a messenger delivers one. Payloads, not widgets: the
  /// block only learns its corner radii once the whole stack is known, and
  /// that is after the body is built.
  final List<SandboxArtifactPayload> _artifactPayloads =
      <SandboxArtifactPayload>[];

  /// The settled "12s · model" line of an answer that hands over files. The
  /// files belong to the answer, so they follow its text; the line describes
  /// the whole turn, so it goes under the files, next to the action row, as
  /// it sits right above the action row in every other answer. Null when the
  /// line stays at the end of the body (no files) or the turn has none.
  Widget? _metaBelowFiles;

  /// In an Agents thread: the index in the body where the final answer text
  /// starts. Everything before it is the turn's work (thinking, tools,
  /// interim text), drawn folded outside the bubble. Null: no answer text,
  /// so no bubble (CHAT-67, CHAT-69).
  int? _agentsAnswerStart;

  bool _complexBubbleLogged = false;
  bool _showUserActions = false;

  // User preferences for display - null until loaded
  bool? _showReasoningTokens;
  bool? _showModelInfo;

  // Memoized display text: stripToolCallBlocksForDisplay(widget.message) runs a
  // chain of regexes over the whole message and was previously called 4× per
  // build (and on every scroll/stream rebuild). Cache the result per distinct
  // message string so a rebuild that doesn't change the text is free.
  String? _strippedMessageCache;
  String? _strippedMessageSource;

  /// Counts the OpenUI programs while one build draws the answer. Reset at
  /// the start of each build, so each program keeps the same index.
  int _openUiProgramCount = 0;

  /// The visual-block scans of this bubble's texts. A streaming answer comes
  /// back longer on every flush; these read only its new part (CHAT-228).
  final GrowingTagStartScan _visualStartScan = GrowingTagStartScan(
    _visualBlockStartRegex,
  );
  final GrowingBlockScan _richBlockScan = GrowingBlockScan(
    _richBlockRegex,
    _richBlockOpenerRegex,
  );
  final GrowingWordScan _openUiWordScan = GrowingWordScan(
    _openUiWordRegex,
    'openui'.length,
  );

  @override
  void initState() {
    super.initState();
    // The first bubble reads the two preferences; every later one starts from
    // the process-wide copy. Without it each row that scrolls into view was
    // built twice: once on mount and again one frame later from the
    // SharedPreferences callback, with the same values.
    _showReasoningTokens = _cachedShowReasoningTokens;
    _showModelInfo = _cachedShowModelInfo;
    if ((widget.showReasoningTokens == null && _showReasoningTokens == null) ||
        (widget.showModelInfo == null && _showModelInfo == null)) {
      _loadPreferences();
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      final showReasoning =
          prefs.getBool('showReasoningTokens') ?? kDefaultShowReasoningTokens;
      final showModel = prefs.getBool('showModelInfo') ?? kDefaultShowModelInfo;

      // Cache for future instances
      _cachedShowReasoningTokens = showReasoning;
      _cachedShowModelInfo = showModel;
      if (showReasoning == _showReasoningTokens &&
          showModel == _showModelInfo) {
        return;
      }
      setState(() {
        _showReasoningTokens = showReasoning;
        _showModelInfo = showModel;
      });
    }
  }

  @override
  void didUpdateWidget(covariant MessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isStreamingMessage != oldWidget.isStreamingMessage) {
      _strippedMessageCache = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // The timing is reported at most once per bubble, so stop paying for a
    // Stopwatch on every later rebuild.
    final Stopwatch? stopwatch = _complexBubbleLogged
        ? null
        : (Stopwatch()..start());

    final bool isUserMessage = widget.isUser;
    _openUiProgramCount = 0;
    final Widget body = isUserMessage
        ? _buildUserBubble(context)
        : _buildAiBubble(context);
    // The messenger thread's reactions sit in one small badge that overlaps
    // the bottom corner of the bubble, as in a messenger (CHAT-288).
    final List<MessageReactionEntry> reactions = widget.messengerMode
        ? messageReactionEntries(
            own: widget.reaction,
            agent: widget.agentReaction,
          )
        : const <MessageReactionEntry>[];
    Widget result = reactions.isEmpty
        ? body
        : MessageReactionAnchor(
            alignEnd: widget.isUser,
            badge: MessageReactionBadge(
              reactions: reactions,
              onTap: widget.onReaction,
            ),
            child: body,
          );
    if (_messengerMenuOpen) {
      result = Opacity(opacity: 0, child: result);
    }

    stopwatch?.stop();
    final imageCount = widget.images?.length ?? 0;
    final isComplex = imageCount > 0 || widget.message.length > 3000;
    if (stopwatch != null &&
        isComplex &&
        !_complexBubbleLogged &&
        stopwatch.elapsedMilliseconds >= 8) {
      _complexBubbleLogged = true;
      unawaited(
        DiagnosticsLogService.timing(
          'chat_ui',
          'message_bubble_build',
          stopwatch.elapsedMilliseconds,
          data: {
            'is_user': isUserMessage,
            'message_len': widget.message.length,
            'image_count': imageCount,
            'has_attachments': (widget.attachments?.isNotEmpty ?? false),
            'has_content_blocks': (widget.contentBlocks?.isNotEmpty ?? false),
          },
        ),
      );
    }

    return result;
  }
}
