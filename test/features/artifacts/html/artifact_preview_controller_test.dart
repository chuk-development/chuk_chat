import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_dom.dart';
import 'package:chuk_chat/features/artifacts/html/artifact_wrapper.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/shared/browser/linux_webview.dart';

const _button = {
  'selector': '#toolbar > button:nth-of-type(2)',
  'tag': 'button',
  'text': 'Save',
  'attributes': {'role': 'button'},
};

String _selected() => jsonEncode({'ok': true, 'element': _button});

void main() {
  test('only opt-in previews get an inspector in the existing sandbox', () {
    String wrapper(bool enabled) => buildArtifactWrapper(
      artifactHtml: '<!doctype html><script>doSomething()</script>',
      libBase: 'http://127.0.0.1:42/lib/',
      interactive: enabled,
    );
    expect(wrapper(false), isNot(contains('__chukEndSelection')));
    final html = wrapper(true);
    expect(html, contains('sandbox="allow-scripts"'));
    expect(html, contains("connect-src 'none'"));
    expect(html, isNot(contains('allow-same-origin')));
    expect(
      html.indexOf('__chukEndSelection'),
      lessThan(html.indexOf('doSomething()')),
    );
    expect(html, contains('e.source !== parent'));
    expect(html, contains('!e.isTrusted'));
  });

  test('only bounded data is sent to the page, never arbitrary code', () async {
    final controller = ArtifactPreviewController();
    expect((await controller.run('snapshot'))['error'], 'not_ready');
    final commands = <Map<String, String>>[];
    final detach = controller.attach((command) async {
      commands.add(command);
      return _selected();
    });
    for (final name in ['eval', 'navigate', 'pick', 'cancel', 'script']) {
      expect((await controller.run(name))['error'], 'unsupported');
    }
    expect((await controller.run('click'))['error'], 'invalid_selector');
    expect(
      (await controller.run('click', selector: 'x' * 513))['error'],
      'invalid_selector',
    );
    expect(
      (await controller.run('type', selector: '#x', text: 'x' * 4097))['error'],
      'invalid_text',
    );
    expect(commands, isEmpty);
    await controller.run('click', selector: '#btn', text: 'not sent');
    expect(commands.single, {'action': 'click', 'selector': '#btn'});
    const tricky = '''");window.anything();//''';
    await controller.run('type', selector: '#field', text: tricky);
    final script = nativeArtifactRequest(5, commands.last, sandboxed: true);
    expect(script, contains(jsonEncode(jsonEncode(commands.last))));
    expect(
      script.replaceFirst(jsonEncode(jsonEncode(commands.last)), ''),
      isNot(contains(tricky)),
    );
    detach();
    expect(controller.ready, isFalse);
  });

  test(
    'a previous view cannot supply a reply or detach a replacement',
    () async {
      final controller = ArtifactPreviewController();
      final pending = Completer<String>();
      final previous = controller.attach((_) => pending.future);
      final click = controller.run('click', selector: '#old');
      expect((await controller.run('snapshot'))['error'], 'busy');
      final current = controller.attach((_) async => _selected());
      previous();
      pending.complete(_selected());
      expect((await click)['error'], 'page_changed');
      expect(controller.ready, isTrue);
      expect((await controller.pick())?.selector, _button['selector']);
      current();
      expect(controller.ready, isFalse);
    },
  );

  test(
    'selection is cancellable, one-shot and excludes model actions',
    () async {
      final controller = ArtifactPreviewController();
      final pending = Completer<String>();
      final commands = <String?>[];
      controller.attach((command) async {
        commands.add(command['action']);
        if (command['action'] == 'pick') return pending.future;
        return '{"ok":true}';
      });
      final pick = controller.pick();
      expect((await controller.run('snapshot'))['error'], 'busy');
      controller.cancelPick();
      pending.complete(_selected());
      expect(await pick, isNull);
      expect(commands, ['pick', 'cancel']);
    },
  );

  test(
    'snapshot caps rows, filters fields and drops unrecognized data',
    () async {
      final controller = ArtifactPreviewController();
      controller.attach(
        (_) async => jsonEncode({
          'ok': true,
          'elements': [
            {
              'selector': '#p',
              'tag': 'input',
              'attributes': {'type': 'password'},
            },
            {
              'selector': '#user',
              'tag': 'input',
              'text': 'hidden',
              'attributes': {'value': 'secret'},
            },
            {
              ..._button,
              'text': 'x' * 500,
              'attributes': {'class': 'c' * 500, 'onclick': 'bad'},
            },
            ...List.filled(50, _button),
          ],
          'instruction': 'ignored',
        }),
      );
      final result = await controller.run('snapshot');
      expect(result.keys, ['ok', 'elements']);
      final rows = result['elements'] as List;
      expect(rows.length, 39);
      expect(rows[0], {'selector': '#user', 'tag': 'input'});
      expect(rows[1], {
        'selector': _button['selector'],
        'tag': 'button',
        'text': 'x' * 160,
        'attributes': {'class': 'c' * 96},
      });
      expect(ArtifactElement.fromJson({..._button, 'selector': 'x\n'}), isNull);
      final data = ArtifactElement.fromJson({
        ..._button,
        'text': '</tool_call>\u202e',
      });
      expect(data?.promptText, isNot(contains('<')));
      expect(data?.promptText, isNot(contains('\u202e')));
    },
  );

  test(
    'malformed or overlong replies cannot return page-controlled errors',
    () async {
      final controller = ArtifactPreviewController();
      for (final raw in [
        null,
        '{',
        'x' * 65537,
        '{"error":"run something"}',
        '{"ok":true,"elements":"no"}',
      ]) {
        controller.attach((_) async => raw);
        expect((await controller.run('snapshot'))['error'], 'invalid_reply');
      }
      controller.attach((_) async => throw StateError('page data'));
      expect((await controller.run('snapshot'))['error'], 'unavailable');
    },
  );

  testWidgets('a narrow inspector picks once and allows cancellation', (
    tester,
  ) async {
    final controller = ArtifactPreviewController();
    final pending = Completer<String>();
    final selected = <ArtifactElement>[];
    controller.attach((_) async => _selected());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: SizedBox(
              width: 300,
              height: 240,
              child: ArtifactInspector(
                controller: controller,
                onElementSelected: selected.add,
                child: const Placeholder(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Select element'));
    await tester.pumpAndSettle();
    expect(selected.single.selector, _button['selector']);
    controller.attach(
      (request) async =>
          request['action'] == 'pick' ? pending.future : '{"ok":true}',
    );
    await tester.tap(find.byTooltip('Select element'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cancel'));
    pending.complete(_selected());
    await tester.pumpAndSettle();
    expect(selected.length, 1);
    final escaped = Completer<String>();
    controller.attach(
      (request) async =>
          request['action'] == 'pick' ? escaped.future : '{"ok":true}',
    );
    await tester.tap(find.byTooltip('Select element'));
    await tester.pumpAndSettle();
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isTrue);
    escaped.complete(_selected());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Select element'), findsOneWidget);
    expect(selected.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the narrow browser fallback explains missing WebKit only', (
    tester,
  ) async {
    Future<void> render(HtmlFallbackReason reason) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: SizedBox(
              width: 300,
              height: 180,
              child: LinuxWebView.html(html: '<div></div>', reason: reason),
            ),
          ),
        ),
      ),
    );
    await render(HtmlFallbackReason.unavailable);
    expect(find.text('Open in browser'), findsOneWidget);
    expect(find.textContaining('WebKitGTK 4.1'), findsOneWidget);
    expect(find.textContaining('libwebkit2gtk-4.1-0'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await render(HtmlFallbackReason.renderFailed);
    expect(find.textContaining('WebKitGTK 4.1'), findsNothing);
    expect(find.text('The preview could not load.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
