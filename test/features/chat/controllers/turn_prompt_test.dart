import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/controllers/turn_prompt.dart';

void main() {
  test('an explicit prompt bypasses the preference loader', () async {
    var loaded = false;
    final result = await resolveTurnPrompt(
      chatId: null,
      workspaceId: null,
      overridePrompt: 'override',
      loadPrompt: () async {
        loaded = true;
        return 'saved';
      },
    );
    expect(result, 'override');
    expect(loaded, isFalse);
  });

  test('a failed preference lookup preserves the cached prompt', () async {
    final result = await resolveTurnPrompt(
      chatId: null,
      workspaceId: null,
      cachedPrompt: 'saved',
      loadPrompt: () async => throw StateError('offline'),
      onLoaded: (_) => fail('failure must not update preferences'),
    );
    expect(result, 'saved');
  });

  test('a successful empty setting clears the cached prompt', () async {
    String? cache = 'old';
    final result = await resolveTurnPrompt(
      chatId: null,
      workspaceId: null,
      cachedPrompt: cache,
      loadPrompt: () async => null,
      onLoaded: (value) => cache = value,
    );
    expect(result, isNull);
    expect(cache, isNull);
  });
}
