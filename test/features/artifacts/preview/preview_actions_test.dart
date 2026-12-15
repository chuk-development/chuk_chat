import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/chat/services/headless_turn_scope.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';
import 'package:chuk_chat/features/tools/services/tool_registry.dart';

void main() {
  test(
    'address bar accepts bare hosts and local projects, tools need a scheme',
    () {
      expect(
        previewAddress('example.org', typed: true).toString(),
        'https://example.org',
      );
      expect(
        previewAddress('localhost:3000/home', typed: true).toString(),
        'http://localhost:3000/home',
      );
      expect(previewAddress('[::1]:8080', typed: true)?.host, '::1');
      expect(previewAddress('127.0.0.1:8000', typed: true)?.scheme, 'http');
      expect(previewAddress('example.org'), isNull);
      expect(previewAddress('http://localhost:5173/x?x=3')?.port, 5173);
      for (final address in [
        'https://',
        'file:///home/test',
        'data:text/html,hi',
        'javascript:alert(1)',
        'http://a:b@host',
        'https://a@localhost/',
        'http://x:65536',
        'http://x:0',
        'https://a\\@b',
        'https://exam ple.org',
        'https://a/\u202eb',
      ]) {
        expect(previewAddress(address), isNull, reason: address);
        expect(previewAddress(address, typed: true), isNull, reason: address);
      }
    },
  );

  test(
    'a navigation waits for explicit approval and can be declined only once',
    () async {
      PreviewOpen? pending;
      final unbind = PreviewActions.bindBrowser((chatId, request) {
        if (chatId != 'active') return false;
        pending = request;
        return true;
      });
      addTearDown(unbind);
      const args = {'action': 'open', 'url': 'http://localhost:3000'};
      expect((await PreviewActions.execute('other', args))['ok'], isFalse);
      expect(
        (await HeadlessTurnScope.run(
          'active',
          () => PreviewActions.execute('active', args),
        ))['ok'],
        isFalse,
      );
      expect(pending, isNull);
      final waiting = PreviewActions.execute('active', args);
      expect(pending?.pending, isTrue);
      pending?.cancel();
      pending?.finish({'ok': true});
      expect((await waiting)['ok'], isFalse);
    },
  );

  test('tool runs only on the owning pane, validates actions and survives stale detach', () async {
    final executor = ToolExecutor();
    registerBuiltinTools(executor);
    final seen = <String>[];
    final detach = PreviewActions.bindPane(
      'a',
      (action, {selector, text}) async => {'ok': false},
    );
    addTearDown(
      PreviewActions.bindPane('a', (action, {selector, text}) async {
        seen.add('$action/$selector/$text');
        return {'ok': true};
      }),
    );
    detach();
    for (final args in [
      {'action': 'open', 'url': 'file:///etc/hosts'},
      {'action': 'click'},
      {'action': 'click', 'selector': 'x' * 513},
      {'action': 'type', 'selector': 'button', 'text': 'y' * 4097},
      {'action': 'evaluate', 'text': 'alert(3)'},
      {'action': 'pick'},
    ]) {
      expect(
        (await executor.execute('web_preview', args, chatId: 'a')).isError,
        isTrue,
      );
    }
    const query = {'action': 'snapshot'};
    expect((await PreviewActions.execute('b', query))['ok'], isFalse);
    expect((await PreviewActions.execute(null, query))['ok'], isFalse);
    expect(
      (await HeadlessTurnScope.run(
        'a',
        () => executor.execute('web_preview', query, chatId: 'a'),
      )).isError,
      isTrue,
    );
    expect(
      (await executor.execute('web_preview', query, chatId: 'b')).isError,
      isTrue,
    );
    expect((await executor.execute('web_preview', query)).isError, isTrue);
    expect(seen, isEmpty);
    final result = await executor.execute('web_preview', query, chatId: 'a');
    expect(result.isError, isFalse, reason: result.output);
    expect(jsonDecode(result.output), {'ok': true});
    await executor.execute('web_preview', {
      'action': 'click',
      'selector': '#go',
    }, chatId: 'a');
    await executor.execute('web_preview', {
      'action': 'type',
      'selector': '#name',
      'text': 'Test',
    }, chatId: 'a');
    expect(seen, ['snapshot/null/null', 'click/#go/null', 'type/#name/Test']);
  });
}
