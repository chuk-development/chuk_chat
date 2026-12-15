import 'dart:convert';

import 'package:chuk_chat/features/artifacts/services/artifact_tag_processor.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/parsing/tool_parser.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';

/// Finalize a fresh desktop answer and a regenerated answer identically.
/// The flat transcript includes the prefix. Rich blocks already contain
/// that prefix, so append only text from the final pass to those.
Future<({String text, String? blocksJson, List<ToolCall> calls})>
completeDesktopAnswer({
  required String chatId,
  required ToolLoopResult result,
  required String content,
  required String prefix,
  required List<ContentBlock> blocks,
}) async {
  final answer = content.isEmpty && result.inlineArtifacts.isEmpty
      ? 'The model returned an empty response. Tap resend on your last message to continue.'
      : content;
  final calls = result.toolCalls.toList();
  finalizeStaleToolCalls(calls);
  for (final block in blocks) {
    final nested = block.toolCalls;
    if (block.type == ContentBlockType.toolCalls && nested != null) {
      finalizeStaleToolCalls(nested);
    }
  }

  // Persist inline artifacts before the screen stores the final message.
  calls.addAll(
    await ArtifactTagProcessor.processTags(
      inlineArtifacts: result.inlineArtifacts,
      priorCalls: calls,
      chatId: chatId,
    ),
  );

  blocks.addAll(result.producedBlocks);
  if (blocks.isNotEmpty) {
    final text = stripToolCallBlocksForDisplay(answer).trim();
    if (text.isNotEmpty) blocks.add(ContentBlock.text(text));
  }
  return (
    text: '$prefix$answer',
    blocksJson: blocks.isEmpty
        ? null
        : jsonEncode(blocks.map((b) => b.toJson()).toList()),
    calls: calls,
  );
}
