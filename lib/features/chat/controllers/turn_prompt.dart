import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_context_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_message_service.dart';

/// Build a prompt for the initiating conversation. Optional context is
/// best effort so that a failed lookup never blocks the offline outbox.
Future<String?> resolveTurnPrompt({
  required String? chatId,
  required String? workspaceId,
  String? overridePrompt,
  String? cachedPrompt,
  void Function(String?)? onLoaded,
  Future<String?> Function() loadPrompt =
      UserPreferencesService.loadSystemPrompt,
}) async {
  var prompt = overridePrompt;
  if (prompt == null) {
    try {
      prompt = await loadPrompt();
      onLoaded?.call(prompt);
    } catch (_) {
      prompt = cachedPrompt;
    }
  }
  if (workspaceId != null) {
    try {
      final workspace = await WorkspaceMessageService.buildProjectSystemMessage(
        workspaceId,
      );
      prompt = prompt == null || prompt.isEmpty
          ? workspace
          : '$workspace\n\n---\n\nAdditional User Instructions:\n$prompt';
    } catch (_) {
      // Keep the user's prompt if workspace files are inaccessible.
    }
  }
  if (kFeatureArtifacts && chatId != null && chatId.isNotEmpty) {
    try {
      final artifacts =
          await ArtifactContextService.buildArtifactsSystemMessage(chatId);
      if (artifacts != null && artifacts.isNotEmpty) {
        prompt = prompt == null || prompt.isEmpty
            ? artifacts
            : '$artifacts\n\n---\n\n$prompt';
      }
    } catch (_) {
      // A missing artifact must not drop the rest of the prompt.
    }
  }
  return prompt;
}
