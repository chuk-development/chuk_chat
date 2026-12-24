// lib/features/chat/controllers/mobile_workspace_handler.dart
import 'package:flutter/material.dart';

import 'package:chuk_chat/features/workspaces/screens/workspace_management_page.dart';
import 'package:chuk_chat/features/workspaces/services/workspace_storage_service.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';

/// Handles mobile-specific workspace selection UI and workspace–chat linking.
///
/// All methods are static because they build standalone widgets or show
/// dialogs that receive the required state via parameters and
/// communicate mutations back through callbacks.
class MobileWorkspaceHandler {
  const MobileWorkspaceHandler._();

  // ---------------------------------------------------------------------------
  // Dialog – create new workspace
  // ---------------------------------------------------------------------------

  /// Shows a dialog that lets the user create a new workspace.
  ///
  /// On success the [onOpenWorkspaceManagement] callback is invoked with the
  /// newly created workspace's id so the caller can navigate to the management
  /// page.
  static Future<void> createNewProject({
    required BuildContext context,
    required ValueChanged<String> onShowSnackBar,
    required void Function(String workspaceId) onOpenWorkspaceManagement,
  }) async {
    final nameController = TextEditingController();
    final descController = TextEditingController();
    // A failed create opens the dialog again with what the user typed and
    // the reason under the name field (CHAT-434: never wipe typed text).
    String? errorText;

    while (true) {
      if (!context.mounted) return;
      final result = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Create Workspace'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Workspace Name',
                  errorText: errorText,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: descController,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                ),
                maxLines: 2,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(errorText == null ? 'Create' : 'Try again'),
            ),
          ],
        ),
      );

      if (result != true || nameController.text.trim().isEmpty) return;
      try {
        final workspace = await WorkspaceStorageService.createProject(
          nameController.text.trim(),
          description: descController.text.trim().isEmpty
              ? null
              : descController.text.trim(),
        );
        onShowSnackBar('Workspace "${workspace.name}" created');
        onOpenWorkspaceManagement(workspace.id);
        return;
      } catch (e, st) {
        logUserError(e, st, 'create workspace');
        if (!context.mounted) return;
        errorText = errorMessageFor(
          context,
          e,
          what: 'The workspace was not created.',
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Workspace–chat linking
  // ---------------------------------------------------------------------------

  /// Adds the chat identified by [activeChatId] to the given workspace.
  static Future<void> addChatToProject({
    required String workspaceId,
    required String? activeChatId,
    required ValueChanged<String> onShowSnackBar,
    required VoidCallback onStateChanged,
  }) async {
    if (activeChatId == null) {
      onShowSnackBar('No active chat to add');
      return;
    }
    try {
      await WorkspaceStorageService.addChatToProject(workspaceId, activeChatId);
      onShowSnackBar('Chat added to workspace');
      onStateChanged();
    } catch (e, st) {
      logUserError(e, st, 'add chat to workspace');
      onShowSnackBar(
        'The chat was not added to the workspace. '
        '${describeUserError(null, classifyError(e))}',
      );
    }
  }

  /// Removes the chat identified by [activeChatId] from the given workspace.
  static Future<void> removeChatFromProject({
    required String workspaceId,
    required String? activeChatId,
    required ValueChanged<String> onShowSnackBar,
    required VoidCallback onStateChanged,
  }) async {
    if (activeChatId == null) return;
    try {
      await WorkspaceStorageService.removeChatFromProject(
        workspaceId,
        activeChatId,
      );
      onShowSnackBar('Chat removed from workspace');
      onStateChanged();
    } catch (e, st) {
      logUserError(e, st, 'remove chat from workspace');
      onShowSnackBar(
        'The chat was not removed from the workspace. '
        '${describeUserError(null, classifyError(e))}',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Navigation helper
  // ---------------------------------------------------------------------------

  /// Pushes the [WorkspaceManagementPage] for the given [workspaceId].
  ///
  /// [onStartNewChat] is forwarded to the management page so the user can
  /// start a new chat with the workspace's context.
  static void openProjectManagement({
    required BuildContext context,
    required String workspaceId,
    required void Function(String? workspaceId) onStartNewChat,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => WorkspaceManagementPage(
          workspaceId: workspaceId,
          onStartNewChat: (selectedWorkspaceId) {
            onStartNewChat(selectedWorkspaceId);
          },
        ),
      ),
    );
  }
}
