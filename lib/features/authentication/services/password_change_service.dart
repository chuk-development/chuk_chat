import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/connectors/chukdoo/chukdoo_connector.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/authentication/services/password_revision_service.dart';
import 'package:chuk_chat/features/chat/storage/agents_chat_store.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/settings/services/user_preferences_service.dart';
import 'package:chuk_chat/core/platform/client_platform.dart';
import 'package:chuk_chat/core/data/input_validator.dart';

class PasswordChangeService {
  const PasswordChangeService();

  Future<String> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final trimmedCurrent = currentPassword.trim();
    final trimmedNew = newPassword.trim();

    if (trimmedCurrent.isEmpty) {
      throw const PasswordChangeException(
        'Enter your current password to continue.',
      );
    }
    if (trimmedNew.isEmpty) {
      throw const PasswordChangeException('Enter a new password.');
    }
    final passwordError = InputValidator.validatePassword(trimmedNew);
    if (passwordError != null) {
      throw PasswordChangeException(passwordError);
    }
    if (trimmedCurrent == trimmedNew) {
      throw const PasswordChangeException(
        'New password must be different from your current password.',
      );
    }

    final user = SupabaseService.auth.currentUser;
    if (user == null) {
      throw const PasswordChangeException(
        'You need to be signed in to change your password.',
      );
    }

    try {
      await EncryptionService.initializeForPassword(trimmedCurrent);
    } on StateError catch (error) {
      throw PasswordChangeException(error.message);
    }

    await ChatStorageService.loadChats();
    final chatsSnapshot = ChatStorageService.savedChats
        .map(
          (chat) =>
              chat.copyWith(messages: List<ChatMessage>.from(chat.messages)),
        )
        .toList();

    // AGENTS: no Agents cloud write may land between the snapshot and the
    // re-encrypt (an older snapshot would overwrite it, or it would be sealed
    // with the old key). Writes wait in the outbox until the key is settled.
    final pauseAgents = ChatOrigin.agentsEnabled;
    if (pauseAgents) await AgentsChatStore.pauseCloudWrites();
    try {
      // AGENTS: the Agents threads live in `cowork_chats`, sealed with the same
      // key. `reencryptChats` only rewrites `encrypted_chats`, so without this
      // every Agents cloud copy would be unreadable after the change. Nothing
      // is read from that table with the Agents flag off.
      List<AgentsCloudThread>? agentsSnapshot;
      if (ChatOrigin.agentsEnabled) {
        try {
          agentsSnapshot = await AgentsChatStore.snapshotCloudThreads();
        } catch (error) {
          throw PasswordChangeException(
            'Could not read your agent threads to re-encrypt them: $error',
          );
        }
      }

      // The Chukdoo connector's cloud copy is sealed with the same key. Take
      // the newest record first (the local copy is missing after a fresh
      // sign-in): a row left under the old key is unreadable for every
      // install, so the change waits until the read works.
      if (!await ChukdooConnector.instance.pullForRekey()) {
        throw const PasswordChangeException(
          'Could not read the Chukdoo connector to re-encrypt it. Check the '
          'connection and try again.',
        );
      }
      final chukdooSnapshot = ChukdooConnector.instance.recordSnapshot();

      // Load system prompt snapshot for migration
      String? systemPromptSnapshot;
      try {
        systemPromptSnapshot = await UserPreferencesService.loadSystemPrompt();
      } catch (_) {
        // If loading fails, we'll just skip system prompt migration
        systemPromptSnapshot = null;
      }

      try {
        await _rotateEncryptionForPasswordChange(
          chatsSnapshot: chatsSnapshot,
          agentsSnapshot: agentsSnapshot,
          chukdooSnapshot: chukdooSnapshot,
          systemPromptSnapshot: systemPromptSnapshot,
          fromPassword: trimmedCurrent,
          toPassword: trimmedNew,
        );
      } on StateError catch (error) {
        throw PasswordChangeException(error.message);
      } catch (error) {
        throw PasswordChangeException(
          'Failed to prepare encrypted chats for the new password: $error',
        );
      }

      try {
        await SupabaseService.auth.updateUser(
          UserAttributes(
            password: trimmedNew,
            data: {'pw_change_client': clientPlatformName()},
          ),
        );
      } on AuthException catch (error) {
        final restored = await _tryRestoreEncryption(
          chatsSnapshot: chatsSnapshot,
          agentsSnapshot: agentsSnapshot,
          chukdooSnapshot: chukdooSnapshot,
          systemPromptSnapshot: systemPromptSnapshot,
          currentPassword: trimmedNew,
          previousPassword: trimmedCurrent,
        );
        final reason = restored
            ? 'Supabase rejected the password change: ${error.message}'
            : 'Supabase rejected the password change and the encrypted data could not be restored: ${error.message}';
        throw PasswordChangeException(reason);
      } catch (error) {
        final restored = await _tryRestoreEncryption(
          chatsSnapshot: chatsSnapshot,
          agentsSnapshot: agentsSnapshot,
          chukdooSnapshot: chukdooSnapshot,
          systemPromptSnapshot: systemPromptSnapshot,
          currentPassword: trimmedNew,
          previousPassword: trimmedCurrent,
        );
        final reason = restored
            ? 'Failed to update password: $error'
            : 'Failed to update password and the encrypted data could not be restored: $error';
        throw PasswordChangeException(reason);
      }
    } finally {
      if (pauseAgents) await AgentsChatStore.resumeCloudWrites();
    }

    try {
      await PasswordRevisionService.bumpRevision(user);
    } on AuthException catch (error) {
      throw PasswordChangeException(
        'Password was updated but notifying other sessions failed: ${error.message}',
      );
    } catch (error) {
      throw PasswordChangeException(
        'Password was updated but notifying other sessions failed: $error',
      );
    }

    await ChatStorageService.loadChats();
    return 'Password updated.';
  }

  Future<void> _rotateEncryptionForPasswordChange({
    required List<StoredChat> chatsSnapshot,
    required List<AgentsCloudThread>? agentsSnapshot,
    required Map<String, dynamic>? chukdooSnapshot,
    required String? systemPromptSnapshot,
    required String fromPassword,
    required String toPassword,
  }) async {
    await EncryptionService.rotateKeyForPasswordChange(
      currentPassword: fromPassword,
      newPassword: toPassword,
      migrateWithNewKey: () async {
        // Re-encrypt chats with new key
        await ChatStorageService.reencryptChats(chatsSnapshot);
        if (agentsSnapshot != null) {
          await AgentsChatStore.reencryptCloudThreads(agentsSnapshot);
        }
        await ChukdooConnector.instance.remirror(chukdooSnapshot);

        // Re-encrypt system prompt with new key if it exists
        if (systemPromptSnapshot != null && systemPromptSnapshot.isNotEmpty) {
          await UserPreferencesService.saveSystemPrompt(systemPromptSnapshot);
        }
      },
      rollbackWithOldKey: () async {
        // Rollback chats to old key
        await ChatStorageService.reencryptChats(chatsSnapshot);
        if (agentsSnapshot != null) {
          await AgentsChatStore.reencryptCloudThreads(agentsSnapshot);
        }
        await ChukdooConnector.instance.remirror(
          chukdooSnapshot,
          strict: false,
        );

        // Rollback system prompt to old key if it exists
        if (systemPromptSnapshot != null && systemPromptSnapshot.isNotEmpty) {
          await UserPreferencesService.saveSystemPrompt(systemPromptSnapshot);
        }
      },
    );
  }

  Future<bool> _tryRestoreEncryption({
    required List<StoredChat> chatsSnapshot,
    required List<AgentsCloudThread>? agentsSnapshot,
    required Map<String, dynamic>? chukdooSnapshot,
    required String? systemPromptSnapshot,
    required String currentPassword,
    required String previousPassword,
  }) async {
    try {
      await _rotateEncryptionForPasswordChange(
        chatsSnapshot: chatsSnapshot,
        agentsSnapshot: agentsSnapshot,
        chukdooSnapshot: chukdooSnapshot,
        systemPromptSnapshot: systemPromptSnapshot,
        fromPassword: currentPassword,
        toPassword: previousPassword,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

class PasswordChangeException implements Exception {
  const PasswordChangeException(this.message);

  final String message;

  @override
  String toString() => message;
}
