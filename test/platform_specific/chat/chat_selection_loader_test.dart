import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/chat/controllers/chat_selection_loader.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_mobile.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

StoredChat _chat(String id, {bool loaded = true}) => StoredChat(
  id: id,
  createdAt: DateTime.utc(2025),
  isStarred: false,
  messages: loaded ? [ChatMessage(role: 'user', text: 'message in $id')] : null,
);

class _Phone extends ChukChatUIMobile {
  _Phone(String id, this.loader)
    : super(
        selectedChatId: id,
        onToggleSidebar: () {},
        onChatIdChanged: (_) {},
        isSidebarExpanded: false,
        showReasoningTokens: false,
        showModelInfo: false,
        showTps: false,
        autoSendVoiceTranscription: false,
      );

  final ChatSelectionLoader loader;

  @override
  ChukChatUIMobileState createState() => _PhoneState();
}

class _PhoneState extends ChukChatUIMobileState {
  @override
  ChatSelectionLoader get chatLoader => (widget as _Phone).loader;
}

void main() {
  testWidgets('a slow phone load cannot replace a reselected cached chat', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final pending = Completer<StoredChat?>();
    final loader = ChatSelectionLoader(
      lookup: (id) => _chat(id, loaded: id == 'A'),
      fetch: (_) => pending.future,
    );
    Future<void> select(String id) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: _Phone(id, loader),
      ),
    );
    await select('A');
    await tester.pumpAndSettle();
    final state = tester.state<_PhoneState>(find.byType(_Phone));
    expect(state.messages.single['text'], 'message in A');
    await select('B');
    expect(state.messages, isEmpty);
    await select('A');
    expect(state.messages.single['text'], 'message in A');
    pending.complete(_chat('B'));
    await tester.pumpAndSettle();
    expect(state.activeChatId, 'A');
    expect(state.messages.single['text'], 'message in A');
    await tester.pumpWidget(const SizedBox.shrink());
    await MultiplexSession.shutdown();
    await tester.pumpAndSettle();
  });

  test('only the latest request for the same chat can finish', () async {
    final pending = <Completer<StoredChat?>>[];
    final loader = ChatSelectionLoader(
      lookup: (id) => _chat(id, loaded: false),
      fetch: (_) {
        final result = Completer<StoredChat?>();
        pending.add(result);
        return result.future;
      },
    );
    final events = <String>[];
    Future<void> select(String? id) => loader.select(
      id,
      onCached: (_) => fail('no cached rows'),
      onLoading: () => events.add('loading'),
      onEmpty: () => events.add('empty'),
      onFetched: (chat, _) => events.add(chat.id),
    );
    final older = select('A');
    await select(null);
    final newer = select('A');
    pending.last.complete(_chat('A'));
    await newer;
    pending.first.complete(null);
    await older;
    expect(events, ['loading', 'empty', 'loading', 'A']);

    final cancelled = select('B');
    loader.cancel();
    pending.last.complete(_chat('B'));
    await cancelled;
    expect(events.last, 'loading');
  });
}
