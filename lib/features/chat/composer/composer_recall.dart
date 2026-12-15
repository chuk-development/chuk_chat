// lib/features/chat/composer/composer_recall.dart
//
// A message whose send failed for good goes back into the composer
// (deepseek-harness idea 114, docs/OFFLINE_SEND.md "Drafts"). The outbox
// line of a failed message has "Edit": the queued row and its bubble go, and
// the text comes back as the chat's draft, so the user can change it and
// send it again. The text is stored as the chat's draft first
// ([ComposerDraftStore]), so it is not lost when no screen shows the chat;
// the screen that shows it puts it into its composer at once.
import 'dart:async';

import 'package:chuk_chat/features/chat/composer/composer_draft_store.dart';

/// One recalled text for the composer of [chatId].
typedef ComposerRecallEvent = ({String chatId, String text});

abstract final class ComposerRecall {
  static final StreamController<ComposerRecallEvent> _events =
      StreamController<ComposerRecallEvent>.broadcast();

  /// Recalled texts, for the chat screens.
  static Stream<ComposerRecallEvent> get events => _events.stream;

  /// Puts [text] back for the composer of [chatId]: a stored draft of the
  /// chat stays first, the recalled text goes after it.
  static Future<void> recall(String chatId, String text) async {
    final String recalled = text.trim();
    if (recalled.isEmpty) return;
    final String? draft = await ComposerDraftStore.load(chatId);
    await ComposerDraftStore.save(chatId, merge(draft, recalled));
    _events.add((chatId: chatId, text: recalled));
  }

  /// [draft] first, then [recalled], one blank line between them.
  static String merge(String? draft, String recalled) {
    final String kept = draft?.trimRight() ?? '';
    if (kept.isEmpty) return recalled;
    if (kept.contains(recalled)) return kept;
    return '$kept\n\n$recalled';
  }
}
