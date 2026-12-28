// lib/features/chat/widgets/chat_picker.dart
//
// Pick one of the user's chats: the app's searchable picker (docs/DESIGN.md
// §2.3) with the chat's title and its last activity. "Reference a chat" and
// "Add a chat to the workspace" are the same picker.

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/message_time_label.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/services/chat_reference_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/widgets/searchable_picker.dart';

/// Shows [chats] in their order and returns the picked one, or null.
Future<StoredChat?> showChatPicker(
  BuildContext context, {
  required String title,
  required List<StoredChat> chats,
}) {
  final AppLocalizations l =
      AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
  return showSearchablePicker<StoredChat>(
    context,
    title: title,
    hintText: l.chatReferenceSearchHint,
    emptyText: l.chatReferenceEmpty,
    searchThreshold: 1,
    // The menu that opened it is closed, so there is no control left to
    // anchor to.
    anchored: false,
    options: <PickerOption<StoredChat>>[
      for (final StoredChat chat in chats) _option(context, chat),
    ],
  );
}

PickerOption<StoredChat> _option(BuildContext context, StoredChat chat) {
  final String title = ChatReferenceService.chatTitle(chat);
  return PickerOption<StoredChat>(
    key: ValueKey<String>('chat-ref-${chat.id}'),
    value: chat,
    label: title.isEmpty ? '…' : title,
    subtitle: messageTimeLabel(context, chat.updatedAt ?? chat.createdAt),
    searchText: title,
    icon: Icons.chat_bubble_outline,
  );
}
