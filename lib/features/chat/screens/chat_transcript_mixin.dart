import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/features/agents/activity/agents_live_status.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart'
    show isAgentsRunNoticeRow;
import 'package:chuk_chat/features/agents/thread/agents_turn_auto_resume.dart';
import 'package:chuk_chat/features/agents/widgets/agents_checkpoints_sheet.dart';
import 'package:chuk_chat/features/chat/messages/bubble/read_aloud_action.dart';
import 'package:chuk_chat/features/chat/messages/chat_message_list_item.dart';
import 'package:chuk_chat/features/chat/messages/chat_turn_rail.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/chat/messages/messenger_typing_indicator.dart';
import 'package:chuk_chat/features/chat/messages/row_extent_cache.dart';
import 'package:chuk_chat/features/chat/messages/unread_jump_pill.dart';
import 'package:chuk_chat/features/chat/models/chat_message.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen.dart';
import 'package:chuk_chat/features/chat/screens/chat_screen_common_mixin.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/voice/services/tts_audio_service.dart';

/// Only the phone's messenger surface offers reactions and quoted replies.
/// The callbacks look up the current message at the time of the interaction.
typedef MessengerActions = ({
  String? Function(int) reactionAt,
  String? Function(int) agentReactionAt,
  void Function(int, String, String?) react,
  ValueChanged<int> reply,
});

/// Shared transcript for both layouts. The desktop rail keys, phone pin and
/// first-unread marker must wrap the same measured rows across rebuilds.
mixin ChatTranscriptMixin<T extends ChatScreen> on ChatScreenCommonMixin<T> {
  @override
  bool get anchoredTranscript => true;

  @override
  List<Map<String, String>> get transcriptRows => messages;

  @override
  bool get transcriptStreaming => commonIsStreaming || commonIsSending;

  /// The follow of a long answer stops when its question reaches the top.
  @override
  int get followAnchorRow {
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i]['sender'] == 'user') return i;
    }
    return -1;
  }

  /// A remounted screen (an Agents replay) opens where the reader was.
  @override
  String? get scrollMemoryKey => activeChatId;

  bool get showsHostTyping =>
      widget.isAgentsChat &&
      widget.hostRunActive &&
      !(messages.isNotEmpty &&
          messages.last['sender'] != 'user' &&
          transcriptStreaming);

  Widget buildUnreadPill() => Positioned(
    top: widget.topInset + 8,
    left: 0,
    right: 0,
    child: Center(
      child: UnreadJumpPill(
        key: ValueKey<String>('unread-pill-${widget.selectedChatId}'),
        controller: scrollController,
        targetKey: firstUnreadKey,
        count: unreadPillCount,
        topInset: widget.topInset,
        onSeen: markUnreadSeen,
      ),
    ),
  );

  /// Hands a failed last row of an Agents thread to [AgentsTurnAutoResume],
  /// which asks again by itself (owner, 2026-12-25: no Retry, no Continue).
  /// Only when the transport put the turn on record as one that can go on.
  void _offerAgentsResume(Uuid uuid) {
    final String? chatId = activeChatId;
    if (chatId == null ||
        !ChatOrigin.isAgentsThread(chatId) ||
        !AgentsTurnAutoResume.instance.owns(chatId) ||
        messages.isEmpty) {
      return;
    }
    final Map<String, String> row = messages.last;
    if (row['sender'] != 'ai' || !_agentsTurnFailed(row)) return;
    final String rowKey = ChatUiHelpers.stableUiKey(row, uuid);
    final String? question = _lastUserText();
    AgentsResumeReadiness readiness() {
      if (!mounted || activeChatId != chatId) {
        return AgentsResumeReadiness.away;
      }
      if (commonIsStreaming || commonIsSending) {
        return AgentsResumeReadiness.busy;
      }
      if (messages.isEmpty) return AgentsResumeReadiness.gone;
      final Map<String, String> last = messages.last;
      // Answered meanwhile (the replay), or the user wrote something new.
      if (last['sender'] != 'ai' ||
          !_agentsTurnFailed(last) ||
          _lastUserText() != question) {
        return AgentsResumeReadiness.gone;
      }
      return AgentsResumeReadiness.ready;
    }

    // After the frame: the service tells the row to draw its paused line.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AgentsTurnAutoResume.instance.offer(
        chatId,
        AgentsResumeBinding(
          rowKey: rowKey,
          readiness: readiness,
          // Automatic: the reader keeps the place they read at.
          resume: () =>
              commonContinueGenerationAt(messages.length - 1, automatic: true),
        ),
      );
    });
  }

  static bool _agentsTurnFailed(Map<String, String> row) =>
      isTurnError(row) ||
      row['status'] == 'interrupted' ||
      isAgentsRunNoticeRow(row);

  String? _lastUserText() {
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i]['sender'] == 'user') return messages[i]['text'] ?? '';
    }
    return null;
  }

  Widget buildChatTranscript({
    required EdgeInsets padding,
    required double expandedInputWidth,
    required ScrollCacheExtent cacheExtent,
    required bool showHostTyping,
    required Uuid uuid,
    required String? flyInKey,
    String? pinnedUiKey,
    ChatTurnRailController? rail,
    MessengerActions? messenger,
  }) {
    final bool desktop = rail != null;
    final int firstUnreadIndex = firstUnreadMessageIndex;
    rowMemo.trimTo(messages.length);
    final Widget? footer = widget.transcriptFooter;
    final int footerIndex = messages.length + (showHostTyping ? 1 : 0);
    final int itemCount = footerIndex + (footer != null ? 1 : 0);
    Widget rowBuilder(BuildContext _, int i) {
      if (footer != null && i == footerIndex) {
        return Padding(
          key: const ValueKey<String>('transcript-footer'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: footer,
        );
      }
      if (i == messages.length) {
        final String? hostKey = activeChatId ?? widget.selectedChatId;
        return Padding(
          key: const ValueKey<String>('host-run-typing'),
          padding: EdgeInsets.symmetric(vertical: desktop ? 6 : 8),
          child: Align(
            alignment: Alignment.centerLeft,
            // Only the dots. A tap on them opens what the host's run is
            // doing, step by step, with its clock.
            child: hostKey != null && hostKey.isNotEmpty
                ? AgentsLiveStatusLine(sessionKey: hostKey)
                : const MessengerTypingIndicator(),
          ),
        );
      }
      // Everything the row below reads besides its own message map. Equal
      // inputs and an equal map hand back the row built last time, so a
      // rebuild of this screen does not rebuild every bubble on it
      // ([TranscriptRowMemo]).
      final Map<String, String> raw = messages[i];
      final bool isLast = i == messages.length - 1;
      if (isLast) _offerAgentsResume(uuid);
      final bool isFlyInRow =
          flyInKey != null &&
          raw['sender'] == 'user' &&
          ChatUiHelpers.stableUiKey(raw, uuid) == flyInKey;
      final String? activeTtsText = TtsAudioService.activeText.value;
      final Object? rowTtsPhase =
          activeTtsText != null &&
              (raw['text'] ?? '').trimRight() == activeTtsText
          ? TtsAudioService.phase.value
          : null;
      final bool rowNeedsStreamingFlag =
          isLast || (messenger != null && raw['sender'] == 'user');
      final reaction = messenger?.reactionAt(i);
      final agentReaction = messenger?.agentReactionAt(i);
      final List<Object?> rowInputs = <Object?>[
        activeChatId,
        isLast,
        i == 0 ? null : messages[i - 1]['sender'],
        i + 1 < messages.length ? messages[i + 1]['sender'] : null,
        rowNeedsStreamingFlag ? commonIsStreaming : false,
        isLast ? commonIsSending : false,
        expandedInputWidth,
        isFlyInRow,
        widget.showToolCalls,
        widget.showReasoningTokens,
        widget.showModelInfo,
        widget.showTps,
        messenger != null,
        rowTtsPhase,
        if (!desktop) ...[hasTopPin, pinnedUiKey],
        i == firstUnreadIndex,
        // The ask_user chips of the last answer hide while a question
        // holds the composer's seat.
        isLast ? commonOpenChatQuestion() != null : null,
        reaction, agentReaction,
      ];
      final Widget? kept = rowMemo.lookup(i, raw, rowInputs);
      if (kept != null) return kept;
      final data = messageRenderCache.build(
        messages: messages,
        index: i,
        isStreaming: commonIsStreaming,
      );
      // Desktop actions operate on the original raw text, whereas mobile
      // uses the parsed display text (including for read aloud).
      final actionText = desktop ? raw['text'] ?? '' : data.displayText;
      final actions = withReadAloudAction(
        messageActionsHandler.buildActionsForMessage(
          index: i,
          messageText: actionText,
          isUser: data.isUser,
          isStreaming: data.isStreamingMessage,
          onResendMessage: resendMessageAt,
          onBranch: branchFromIndex,
          failed:
              isTurnError(messages[i]) ||
              data.status == ChatMessageStatus.interrupted,
          agentsThread: ChatOrigin.isAgentsThread(activeChatId),
        ),
        messageText: actionText,
        isUser: data.isUser,
        isStreaming: data.isStreamingMessage,
        activeText: TtsAudioService.activeText.value,
        phase: TtsAudioService.phase.value,
        onSpeak: speakMessage,
      );
      final userActions = data.isUser
          ? messageActionsHandler.buildUserMessageActions(
              index: i,
              messageText: actionText,
              onEdit: editMessageAt,
              forkFromHere: agentsForkAction(
                context,
                activeChatId,
                messages[i],
              ),
            )
          : const <MessageBubbleAction>[];
      // The message the reader just sent carries
      // the pin key, so the scroll mixin can put
      // it at the top and hold it there while the
      // answer arrives underneath.
      final bool isPinned =
          hasTopPin &&
          pinnedUiKey != null &&
          ChatUiHelpers.stableUiKey(messages[i], uuid) == pinnedUiKey;
      final Widget item = ChatMessageListItem(
        key: isPinned ? pinnedTopKey : null,
        messages: messages,
        index: i,
        data: data,
        uuid: uuid,
        maxWidth: expandedInputWidth,
        activeChatId: activeChatId,
        flyInKey: flyInKey,
        showToolCalls: widget.showToolCalls,
        showReasoningTokens: widget.showReasoningTokens,
        showModelInfo: widget.showModelInfo,
        showTps: widget.showTps,
        actions: actions,
        userMessageActions: userActions,
        onAskUserAnswer: askUserCallbackForMessage(i, data),
        onConnectMcpServer: connectMcpCallbackForMessage(i, data),
        onOpenUiMessage: sendOpenUiMessage,
        onSwitchVariant: (variant) => switchVariantAt(i, variant),
        // An Agents thread offers no Continue: a failed turn goes on by
        // itself (_offerAgentsResume).
        onContinueGeneration:
            !data.isUser &&
                i == messages.length - 1 &&
                data.status == ChatMessageStatus.interrupted &&
                !commonIsStreaming &&
                (desktop || !commonIsSending) &&
                !ChatOrigin.isAgentsThread(activeChatId)
            ? () => commonContinueGenerationAt(i)
            : null,
        messengerMode: messenger != null,
        reaction: reaction,
        agentReaction: agentReaction,
        onReaction: messenger != null && !data.isStreamingMessage
            ? (emoji) => messenger.react(
                i,
                emoji,
                data.isUser ? null : data.displayText,
              )
            : null,
        onReply: messenger != null && data.displayText.trim().isNotEmpty
            ? () => messenger.reply(i)
            : null,
        onEditRequested: messenger != null && data.isUser && !commonIsStreaming
            ? () => editMessageAt(i)
            : null,
      );
      // Every row reports its height, so the list's length (and the
      // scrollbar) stays put while scrolling (row_extent_cache.dart).
      final Widget measured = RowExtentReporter(
        cache: rowExtents,
        rowKey: ChatUiHelpers.stableUiKey(messages[i], uuid),
        estimate: estimateChatRowExtent(messages[i]),
        child: item,
      );
      // The first row the reader has not seen carries the unread pill's key.
      final Widget railed = rail != null && data.isUser
          ? KeyedSubtree(key: rail.keyFor(i), child: measured)
          : measured;
      final Widget row = i == firstUnreadIndex
          ? KeyedSubtree(key: firstUnreadKey, child: railed)
          : railed;
      rowMemo.store(i, raw, rowInputs, row);
      return row;
    }

    // The pin room comes and goes; the bottom of the thread does not.
    transcriptBottomInset = padding.bottom - (desktop ? 0 : pinnedExtraSpace);
    transcriptTopInset = padding.top;
    return buildAnchoredTranscript(
      split: resolveTranscriptSplit(),
      itemCount: itemCount,
      padding: padding,
      itemBuilder: rowBuilder,
      scrollCacheExtent: cacheExtent,
      addAutomaticKeepAlives: desktop,
      extentOf: rowExtentOf,
    );
  }
}
