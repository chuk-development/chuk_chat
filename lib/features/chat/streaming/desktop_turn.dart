import 'dart:convert';

import 'package:chuk_chat/core/network/client_request_ids.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/services/round_content_block_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/streaming/stream_error_notice.dart';
import 'package:chuk_chat/features/chat/streaming/turn_continuation.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';

enum DesktopTurnKind { send, continuation, edit, regenerate }

/// The origin of a desktop turn, captured before building its prompt or
/// compacting history. The visible chat and its rows can change during either.
final class DesktopTurn {
  DesktopTurn({
    required this.kind,
    required this.chatId,
    required this.input,
    required Iterable<Map<String, String>> history,
    required Map<String, String>? user,
  }) : rows = history.map(Map<String, String>.of).toList(),
       sentAt = user?['sentAt'],
       messageKey = ClientRequestIds.messageKeyOf(user);

  final DesktopTurnKind kind;
  final String chatId;
  final String input;
  final List<Map<String, String>> rows;
  final String? sentAt;
  final String? messageKey;

  bool get isResend =>
      kind == DesktopTurnKind.edit || kind == DesktopTurnKind.regenerate;

  // A continuation includes the interrupted answer in the summary input,
  // but must measure it again after compaction.
  int get madeAt =>
      kind == DesktopTurnKind.continuation ? rows.length - 1 : rows.length;

  // An Agents continuation has a written prompt. Only the empty hosted
  // request asks the server to continue the previous answer.
  String? get retryKind => kind == DesktopTurnKind.continuation && input.isEmpty
      ? TurnContinuation.retryKind
      : null;

  // Dropping the host's previous answer a second time would eat the new turn.
  bool regenerateAt(int pass) =>
      kind == DesktopTurnKind.regenerate && pass == 0;

  // Consume a parked id only after setup succeeds. An outbox replay owns
  // its id even if the user also retried the same message.
  String takeRequestBase() =>
      ClientRequestIds.take(chatId) ??
      (isResend ? ClientRequestIds.takeForRetry(chatId, messageKey) : null) ??
      ClientRequestIds.freshBase();

  // The host owns Agents runs. Only hosted API errors with a server-side
  // record can be retried under the original ids to avoid a second bill.
  bool retryPassOnSameId(String? code, int retries) =>
      ClientRequestIds.resendPassOnSameId(
        code,
        retries,
        StreamErrorCodes.resendSameId,
      ) &&
      !ChatOrigin.isAgentsThread(chatId);

  void keepForRetry(String? code, String base) {
    if (!retryPassOnSameId(code, 0)) return;
    ClientRequestIds.keepForRetry(chatId, messageKey, base);
  }
}

/// The answer under construction. Retrying an empty response drops only
/// this attempt's tool rounds, never the answer being continued.
///
/// In an Agents thread ([agentsThread]) the new text is its own paragraph
/// after what the turn kept: the host writes a new message, it does not go
/// on mid-sentence. Glued on, "... try again later." and the answer read
/// as one line ("later.Berechtigter Einwand").
final class DesktopTurnOutput {
  DesktopTurnOutput({
    String? priorText,
    List<ContentBlock>? priorBlocks,
    bool agentsThread = false,
  }) : prefix = _prefixOf(priorText, agentsThread),
       _seed = [...?priorBlocks] {
    final String kept = (priorText ?? '').trimRight();
    if (_seed.isEmpty && kept.isNotEmpty) {
      _seed.add(ContentBlock.text(kept));
    }
    blocks.addAll(_seed);
  }

  static String _prefixOf(String? priorText, bool agentsThread) {
    final String kept = (priorText ?? '').trimRight();
    if (!agentsThread || kept.trim().isEmpty) return kept;
    return '${kept.trim()}\n\n';
  }

  /// What the turn kept, with the separator the new text needs after it.
  final String prefix;
  final List<ContentBlock> _seed;
  final blocks = <ContentBlock>[];
  int previousToolCallCount = 0;
  bool _retried = false;

  bool retryEmpty(String content, {required bool hasArtifacts}) {
    if (_retried || hasArtifacts || content.trim().isNotEmpty) return false;
    _retried = true;
    blocks
      ..clear()
      ..addAll(_seed);
    previousToolCallCount = 0;
    return true;
  }

  String liveText(String content) {
    // A continuation's prior blocks do not hide live answer text. Tool
    // rounds of *this* attempt stay hidden until the answer is final.
    if (blocks.length > _seed.length || hasToolCallStartMarker(content)) {
      return prefix;
    }
    return '$prefix${stripToolCallBlocksForDisplay(content)}';
  }

  /// The text and blocks of a turn that ended on [error]. The reader gets
  /// one plain sentence ([userFacingStreamError]), drawn as an error card
  /// under what the turn did write, as on mobile. An Agents thread draws a
  /// failed turn as its own row, so it keeps the sentence without the card.
  (String, String?) interruption(
    String? partial,
    String error, {
    String? code,
    bool agentsThread = false,
  }) {
    final String friendly = userFacingStreamError(
      error,
      code: code,
      messageIsUserFacing: agentsThread,
    );
    final note = agentsThread ? friendly : turnErrorNote(friendly);
    // A retry starts from the stored body, which already ends on this note.
    final text = withoutTurnNote(
      stripToolCallBlocksForDisplay(partial ?? ''),
      note,
    );
    final kept = withoutTurnNote('$prefix$text'.trim(), note);
    final interrupted = RoundContentBlockService.withInterruptionNote(
      blocks,
      interruptedText: text,
      errorNote: note,
    );
    return (
      kept.isEmpty ? note : '$kept\n\n$note',
      interrupted == null
          ? null
          : jsonEncode(interrupted.map((b) => b.toJson()).toList()),
    );
  }
}
