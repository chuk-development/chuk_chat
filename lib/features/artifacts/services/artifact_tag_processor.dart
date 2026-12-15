import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_tag_parser.dart';

/// Processes inline `<artifact>` tags emitted by the assistant. For each tag:
///
/// - if the id is new, creates a fresh artifact
/// - if the id exists, rewrites it (bumps version, keeping history)
///
/// Returns synthetic completed [ToolCall] objects shaped like
/// `artifact_manager` outputs, so the existing inline-card render path in
/// `message_bubble.dart` picks them up with no extra branching.
class ArtifactTagProcessor {
  static Future<List<ToolCall>> processTags({
    required String chatId,
    required List<ParsedArtifactTag> inlineArtifacts,
    List<ToolCall> priorCalls = const [],
    String? messageId,
  }) async {
    if (!kFeatureArtifacts ||
        inlineArtifacts.isEmpty ||
        ChatOrigin.isAgentsThread(chatId)) {
      return const [];
    }

    // One write per handle. A model sometimes repeats its successful tool
    // output inline, or emits a revised tag at the end of the same answer.
    final saved = {
      for (final call in priorCalls)
        if (call.name == 'artifact_manager' &&
            call.status == ToolCallStatus.completed &&
            call.arguments['artifact_id'] is String)
          (call.arguments['artifact_id'] as String).trim(),
    };
    final latest = {
      for (final tag in inlineArtifacts)
        if (!saved.contains(tag.id)) tag.id: tag,
    };
    final calls = <ToolCall>[];
    for (final tag in latest.values) {
      calls.add(await _processOne(tag, chatId: chatId, messageId: messageId));
    }
    return calls;
  }

  static Future<ToolCall> _processOne(
    ParsedArtifactTag tag, {
    required String chatId,
    String? messageId,
  }) async {
    final ArtifactType type;
    try {
      type = ArtifactTypeX.fromValue(tag.type);
    } catch (e) {
      return _errorCall(tag, action: 'create', message: 'invalid type: $e');
    }

    // Determine create-vs-rewrite, then persist. Any failure (load lookup,
    // create, or rewrite) surfaces as an error ToolCall rather than silently
    // picking the wrong action — otherwise a transient load failure could
    // produce a spurious create attempt against an existing id.
    try {
      final existing = await ArtifactStorageService.loadArtifactById(tag.id);
      if (existing != null && existing.chatId != chatId) {
        return _errorCall(
          tag,
          action: 'create',
          message: 'This page ID already belongs to a different chat.',
        );
      }
      if (type == ArtifactType.typst || existing?.type == ArtifactType.typst) {
        return _errorCall(
          tag,
          action: 'create',
          message: 'Use typst_compile for Typst documents.',
        );
      }
      final action = existing == null ? 'create' : 'rewrite';
      final args = <String, dynamic>{
        'action': action,
        'artifact_id': tag.id,
        'title': tag.title,
        'type': tag.type,
        if (tag.language != null) 'language': tag.language,
        'content': tag.content,
      };

      if (existing == null) {
        final created = await ArtifactStorageService.createArtifact(
          chatId: chatId,
          artifactId: tag.id,
          title: tag.title,
          type: type,
          content: tag.content,
          language: tag.language,
          messageId: messageId,
        );
        return ToolCall(
          name: 'artifact_manager',
          arguments: args,
          result:
              'Artifact "${created.id}" created '
              '(type: ${created.type.value}, version: ${created.version}).',
          status: ToolCallStatus.completed,
          completedAt: DateTime.now(),
        );
      }

      final rewritten = await ArtifactStorageService.rewriteArtifact(
        artifactId: tag.id,
        content: tag.content,
        title: tag.title,
        type: type,
        language: tag.language,
      );
      return ToolCall(
        name: 'artifact_manager',
        arguments: args,
        result:
            'Artifact "${rewritten.id}" rewritten to '
            'version ${rewritten.version}.',
        status: ToolCallStatus.completed,
        completedAt: DateTime.now(),
      );
    } catch (e) {
      return _errorCall(tag, action: 'create', message: e.toString());
    }
  }

  static ToolCall _errorCall(
    ParsedArtifactTag tag, {
    required String action,
    required String message,
  }) {
    return ToolCall(
      name: 'artifact_manager',
      arguments: {
        'action': action,
        'artifact_id': tag.id,
        'title': tag.title,
        'type': tag.type,
        if (tag.language != null) 'language': tag.language,
        'content': tag.content,
      },
      result: 'Error: $message',
      status: ToolCallStatus.error,
      completedAt: DateTime.now(),
    );
  }
}
