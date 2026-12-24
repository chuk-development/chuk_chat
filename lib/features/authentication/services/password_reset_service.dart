import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_crud.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_sync.dart'
    show toChatPayloadV3Async;
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/core/encryption/key_version_service.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/errors/user_error.dart';

/// Exception thrown by password reset recovery operations. [message] is a
/// plain sentence for people (CHAT-434).
class RecoveryException implements UserFacingException {
  final String message;
  const RecoveryException(this.message);

  @override
  String get userMessage => message;

  @override
  String toString() => message;
}

/// Service for recovering or deleting chats encrypted with old keys
/// after a password reset.
class PasswordResetService {
  const PasswordResetService._();

  /// Get info about locked chats: map of key version → count.
  static Map<int, int> getLockedChatInfo() {
    final counts = <int, int>{};
    for (final chat in ChatStorageService.savedChats) {
      if (chat.isLocked) {
        // Legacy chats without kv field are assumed to be key version 1
        final version = chat.keyVersion ?? 1;
        counts[version] = (counts[version] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Total number of locked chats across all key versions.
  static int get lockedChatCount {
    return ChatStorageService.savedChats.where((c) => c.isLocked).length;
  }

  /// Versions that still have a previous key registered — i.e. recovery
  /// candidates — regardless of whether any chat is currently flagged
  /// `isLocked`. This is the robust source of truth: on desktop a plaintext
  /// cache can hold readable copies of old-key chats, which would otherwise
  /// zero out [lockedChatCount] and hide recovery entirely.
  static List<int> getRecoverableVersions() {
    final user = SupabaseService.auth.currentUser;
    if (user == null) return [];
    final versions = KeyVersionService.getPreviousKeys(user)
        .map((k) => k.version)
        .toList();
    versions.sort();
    return versions;
  }

  /// Attempt to recover all locked chats for a specific key version
  /// using the old password. Returns the number of recovered chats.
  ///
  /// Throws [RecoveryException] if the password is wrong or recovery fails.
  static Future<int> recoverChatsWithOldPassword({
    required String oldPassword,
    required int targetVersion,
    ValueChanged<String>? onProgress,
  }) async {
    final user = SupabaseService.auth.currentUser;
    if (user == null) {
      throw const RecoveryException(
        'You are signed out. Sign in again to recover your chats.',
      );
    }

    // 1. Find the salt for this key version
    final salt = KeyVersionService.getSaltForVersion(user, targetVersion);
    if (salt == null) {
      throw const RecoveryException(
        'The old key for these chats is not in your account any more.',
      );
    }

    onProgress?.call('Deriving encryption key...');

    // 2. Derive the old key (this is slow — 600k PBKDF2 iterations)
    final oldKey = await KeyVersionService.deriveKeyForVersion(
      oldPassword,
      salt,
    );

    onProgress?.call('Verifying password...');

    // 3. Determine candidate chats. Prefer the chats flagged locked in memory;
    //    but on desktop a plaintext cache can hold readable copies so nothing
    //    is flagged. In that case scan ALL of the user's server rows and match
    //    by the key version embedded in each encrypted payload. (null version
    //    = legacy = version 1, mirroring the (keyVersion ?? 1) convention.)
    const selectCols =
        'id, encrypted_payload, encrypted_title, created_at, updated_at, is_starred';
    final flaggedLockedIds = ChatStorageService.savedChats
        .where((c) => c.isLocked && (c.keyVersion ?? 1) == targetVersion)
        .map((c) => c.id)
        .toList();

    // 4. Fetch encrypted payloads from Supabase.
    final List<Map<String, dynamic>> rows;
    if (flaggedLockedIds.isNotEmpty) {
      rows = await SupabaseService.client
          .from('encrypted_chats')
          .select(selectCols)
          .eq('user_id', user.id)
          .inFilter('id', flaggedLockedIds)
          .timeout(const Duration(seconds: 30));
    } else {
      final allRows = await SupabaseService.client
          .from('encrypted_chats')
          .select(selectCols)
          .eq('user_id', user.id)
          .timeout(const Duration(seconds: 30));
      rows = allRows.where((r) {
        final payload = r['encrypted_payload'] as String?;
        if (payload == null || payload.isEmpty) return false;
        final kv = EncryptionService.extractKeyVersion(payload) ?? 1;
        return kv == targetVersion;
      }).toList();
    }

    if (rows.isEmpty) {
      throw const RecoveryException(
        'No chats found to recover for this version.',
      );
    }

    // 5. Try to decrypt first payload to verify password
    final firstPayload = rows.first['encrypted_payload'] as String?;
    if (firstPayload == null || firstPayload.isEmpty) {
      throw const RecoveryException(
        'The saved chat data is damaged and cannot be read.',
      );
    }
    final testDecrypt = await EncryptionService.tryDecryptWithKey(
      firstPayload,
      oldKey,
    );
    if (testDecrypt == null) {
      throw const RecoveryException(
        'Wrong password. The chats could not be decrypted.',
      );
    }

    // 6. Decrypt all payloads
    final payloads = rows
        .map((r) => r['encrypted_payload'] as String?)
        .whereType<String>()
        .toList();
    if (payloads.length != rows.length) {
      throw const RecoveryException(
        'Some saved chat data is damaged and cannot be read.',
      );
    }
    final decrypted = await EncryptionService.tryDecryptBatchWithKey(
      payloads,
      oldKey,
    );

    // 7. Re-encrypt each chat with the current key
    int recoveredCount = 0;
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final plaintext = decrypted[i];
      if (plaintext == null) continue;

      final chatId = row['id'] as String;
      onProgress?.call('Recovering chat ${i + 1} of ${rows.length}...');

      try {
        // Re-encrypt payload with current key, in the current format (v3,
        // compressed): a recovered chat needs no second rewrite later.
        final newEncPayload = await EncryptionService.encryptChatPayload(
          await toChatPayloadV3Async(plaintext),
        );

        // Re-encrypt title if present
        String? newEncTitle;
        final encTitle = row['encrypted_title'] as String?;
        if (encTitle != null && encTitle.isNotEmpty) {
          final plainTitle = await EncryptionService.tryDecryptWithKey(
            encTitle,
            oldKey,
          );
          if (plainTitle != null) {
            newEncTitle = await EncryptionService.encrypt(plainTitle);
          }
        }

        // Update Supabase with re-encrypted data.
        // If title re-encryption failed, clear it to avoid orphaned old-key ciphertext.
        final updateData = <String, dynamic>{
          'encrypted_payload': newEncPayload,
          'encrypted_title': newEncTitle,
        };

        await SupabaseService.client
            .from('encrypted_chats')
            .update(updateData)
            .eq('id', chatId)
            .eq('user_id', user.id)
            .timeout(const Duration(seconds: 10));

        recoveredCount++;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to recover chat $chatId: $e');
        }
        // Continue with other chats — partial recovery is acceptable
      }
    }

    // 8. If all chats recovered, remove old key entry
    if (recoveredCount == rows.length) {
      final updatedUser = await KeyVersionService.removePreviousKey(
        user,
        targetVersion,
      );
      if (kDebugMode && updatedUser != null) {
        debugPrint('Removed previous key version $targetVersion');
      }
    }

    // 9. Reload chats to refresh state
    await ChatStorageService.loadChats();

    return recoveredCount;
  }

  /// Delete all locked chats for a specific key version.
  /// Returns the number of deleted chats.
  static Future<int> deleteLockedChats({
    required int keyVersion,
    ValueChanged<String>? onProgress,
  }) async {
    final lockedChats = ChatStorageService.savedChats
        .where((c) => c.isLocked && (c.keyVersion ?? 1) == keyVersion)
        .toList();

    if (lockedChats.isEmpty) return 0;

    int deletedCount = 0;
    for (int i = 0; i < lockedChats.length; i++) {
      final chat = lockedChats[i];
      onProgress?.call('Deleting chat ${i + 1} of ${lockedChats.length}...');
      try {
        await ChatStorageCrud.deleteChat(chat.id);
        deletedCount++;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to delete locked chat ${chat.id}: $e');
        }
      }
    }

    // If all deleted, clean up previous key entry
    if (deletedCount == lockedChats.length) {
      final user = SupabaseService.auth.currentUser;
      if (user != null) {
        await KeyVersionService.removePreviousKey(user, keyVersion);
      }
    }

    // Reload chats to refresh state
    await ChatStorageService.loadChats();

    return deletedCount;
  }
}
