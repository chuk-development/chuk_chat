// lib/features/chat/composer/chat_reference_picker.dart
//
// The "Reference a chat" picker: the app's searchable picker
// (docs/DESIGN.md §2.3) over the user's other chats. The pick becomes a
// read-only snapshot attachment (ChatReferenceService). Opened from the
// chat's attach menu, never from the composer text.

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/features/chat/services/chat_reference_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/widgets/chat_picker.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';

/// The chats that can be referenced from [currentChatId]: every other plain
/// chat that is not locked, newest first.
List<StoredChat> referenceableChats(
  List<StoredChat> all, {
  String? currentChatId,
}) {
  final out = all
      .where(
        (c) =>
            c.id != currentChatId &&
            !c.isLocked &&
            !ChatOrigin.isAgentsThread(c.id),
      )
      .toList();
  out.sort(
    (a, b) =>
        (b.updatedAt ?? b.createdAt).compareTo(a.updatedAt ?? a.createdAt),
  );
  return out;
}

/// Shows the picker and returns the snapshot attachment of the chosen chat,
/// or null (cancelled, or the chat could not be loaded; a notice says so).
/// The caller adds it to the turn's attached files.
Future<AttachedFile?> pickChatReference(
  BuildContext context, {
  String? currentChatId,
  Future<AttachedFile?> Function(String chatId) load =
      ChatReferenceService.loadAttachment,
}) async {
  final chats = referenceableChats(
    ChatStorageService.savedChats,
    currentChatId: currentChatId,
  );
  final l =
      AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
  final chat = await showChatPicker(
    context,
    title: l.chatReferenceAction,
    chats: chats,
  );
  if (chat == null || !context.mounted) return null;
  AttachedFile? file;
  try {
    file = await load(chat.id);
  } catch (_) {
    file = null;
  }
  if (file == null && context.mounted) {
    AppNotifications.show(context, l.chatReferenceLoadFailed);
  }
  return file;
}
