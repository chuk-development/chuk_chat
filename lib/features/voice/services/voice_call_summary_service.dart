// lib/features/voice/services/voice_call_summary_service.dart
//
// Summarizes a finished call with the built-in DeepSeek chat model.
// The request is hosted and carries no chat id, so it never claims the chat's
// stream slot and never goes to an Agents host. docs/VOICE_CALL_LAYER.md.

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/features/model_selection/services/provider_resolution_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/voice_call_summary.dart';

class VoiceCallSummaryService {
  VoiceCallSummaryService._();

  /// Use Auto for the built-in chat model even when this conversation
  /// normally uses a different model or runs on a Sidekick host.
  @visibleForTesting
  static Future<({String modelId, String providerSlug})?> summaryRoute() async {
    const modelId = ChatProfileService.builtinModelId;
    final provider = await ProviderResolutionService.cheapestSlugFor(modelId);
    return provider == null ? null : (modelId: modelId, providerSlug: provider);
  }

  /// Null when there is no session, the request failed or the answer had
  /// nothing to use. Never throws.
  static Future<VoiceCallSummary?> summarize(
    VoiceCallRecord record,
    List<VoiceDelegatedTask> tasks,
  ) async {
    try {
      final session = SupabaseService.isInitialized
          ? SupabaseService.auth.currentSession
          : null;
      if (session == null) return null;
      final route = await summaryRoute();
      if (route == null) return null;
      final StringBuffer answer = StringBuffer();
      await for (final ChatStreamEvent event
          in WebSocketChatService.sendStreamingChat(
            accessToken: session.accessToken,
            message: buildVoiceSummaryRequest(record, tasks),
            modelId: route.modelId,
            providerSlug: route.providerSlug,
            systemPrompt: kVoiceSummarySystemPrompt,
            maxTokens: 2048,
            temperature: 0.2,
            reasoningEffort: 'none',
            chatId: null,
            requestPurpose: 'voice_summary',
          )) {
        switch (event) {
          case ContentEvent(:final text):
            answer.write(text);
          case FinalContentEvent(:final text):
            answer
              ..clear()
              ..write(text);
          case ErrorEvent():
            if (kDebugMode) debugPrint('[VoiceSummary] request failed');
            return null;
          default:
            break;
        }
      }
      final VoiceCallSummary? summary = parseVoiceCallSummary(
        answer.toString(),
      );
      if (kDebugMode) {
        debugPrint(
          '[VoiceSummary] ${summary == null ? 'empty' : 'ready'}, '
          'open=${summary?.openTasks.length ?? 0}',
        );
      }
      return summary;
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceSummary] error: ${e.runtimeType}');
      return null;
    }
  }
}
