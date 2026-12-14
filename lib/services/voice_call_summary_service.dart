// lib/services/voice_call_summary_service.dart
//
// Summarizes a finished voice call with the small model titles use
// (TitleGenerationService.smallModel, provider from the model cache). The
// request is hosted and carries no chat id, so it never claims the chat's
// stream slot and never goes to an Agents host. docs/VOICE_CALL_LAYER.md.

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/models/chat_stream_event.dart';
import 'package:chuk_chat/services/supabase_service.dart';
import 'package:chuk_chat/services/title_generation_service.dart';
import 'package:chuk_chat/services/websocket_chat_service.dart';
import 'package:chuk_chat/voice/voice_call_models.dart';
import 'package:chuk_chat/voice/voice_call_summary.dart';

class VoiceCallSummaryService {
  VoiceCallSummaryService._();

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
      final String provider =
          await TitleGenerationService.resolveSmallModelProvider();
      final StringBuffer answer = StringBuffer();
      await for (final ChatStreamEvent event
          in WebSocketChatService.sendStreamingChat(
            accessToken: session.accessToken,
            message: buildVoiceSummaryRequest(record, tasks),
            modelId: TitleGenerationService.smallModel,
            providerSlug: provider,
            systemPrompt: kVoiceSummarySystemPrompt,
            // Advisory today (the backend does not forward it); room for
            // the mandatory reasoning of the gpt-oss endpoint plus the JSON.
            maxTokens: 1500,
            temperature: 0.2,
            reasoningEffort: 'low',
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
