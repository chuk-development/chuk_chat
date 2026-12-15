// CHAT-297: with a site open in the browser pane, "search hello in Google"
// must drive that tab, and the requested browser actions (type, Enter,
// click, scroll) must run without a confirmation.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/features/tools/services/tool_prompt_builder.dart';
import 'package:chuk_chat/features/tools/services/tool_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  PreviewTabs googleTabs() {
    final tabs = PreviewTabs(() {});
    final request = PreviewOpen(
      Uri.parse('https://www.google.com/'),
      title: 'google.com',
    );
    tabs.site(request: request);
    return tabs;
  }

  group('open tabs reach the model', () {
    test('the turn note lists each tab with its URL and marks the active '
        'one', () {
      final tabs = googleTabs();
      addTearDown(
        PreviewActions.bindTabSummary(
          (chat) => chat == 'chat-a' ? tabs.summary() : null,
        ),
      );
      final note = PreviewActions.openTabsNote('chat-a')!;
      expect(note, contains('[browser tabs]'));
      expect(note, contains('[active] tab-1 (site): "google.com"'));
      expect(note, contains('https://www.google.com/'));
      expect(note, contains('operate that tab'));
      expect(note, contains('Use web search only when no relevant tab'));
      expect(PreviewActions.openTabsNote('chat-b'), isNull);
      expect(PreviewActions.openTabsNote(null), isNull);
    });

    test('no note without open tabs', () {
      final empty = PreviewTabs(() {});
      addTearDown(PreviewActions.bindTabSummary((_) => empty.summary()));
      expect(PreviewActions.openTabsNote('chat-a'), isNull);
    });

    test('the tool loop puts the note on the turn', () {
      final tabs = googleTabs();
      addTearDown(
        PreviewActions.bindTabSummary(
          (chat) => chat == 'chat-a' ? tabs.summary() : null,
        ),
      );
      final handler = ToolCallHandler();
      final hasPreview = handler.toolExecutor.allTools.any(
        (t) => t.name == 'web_preview',
      );
      final session = handler.createSession(
        initialUserMessage: 'search hello in google',
        history: const [],
        accessToken: 'test-token',
        toolCallingEnabled: true,
        discoveryMode: false,
        nativeToolCalling: true,
        discoveryContextKey: 'chat-a',
      );
      final note = handler.browserTabsNote(session);
      if (hasPreview) {
        expect(note, contains('https://www.google.com/'));
      } else {
        expect(note, isNull);
      }
    });
  });

  group('browser actions run without a confirmation', () {
    test('type with submit types, then presses Enter, in one call', () async {
      final calls = <String>[];
      addTearDown(
        PreviewActions.bindPane('chat-a', (action, {selector, text}) async {
          calls.add('$action|$selector|$text');
          return {
            'ok': true,
            'element': {'selector': selector, 'tag': 'textarea'},
          };
        }),
      );
      final result = await PreviewActions.execute('chat-a', {
        'action': 'type',
        'selector': '#APjFqb',
        'text': 'hello',
        'submit': true,
      });
      expect(result['ok'], isTrue);
      expect(result['submitted'], isTrue);
      expect(calls, ['type|#APjFqb|hello', 'submit|#APjFqb|null']);
    });

    test('submit, click and scroll go straight to the page', () async {
      final calls = <String>[];
      addTearDown(
        PreviewActions.bindPane('chat-a', (action, {selector, text}) async {
          calls.add('$action|$selector|$text');
          return {'ok': true};
        }),
      );
      for (final args in [
        {'action': 'submit', 'selector': 'form'},
        {'action': 'click', 'selector': 'a.result'},
        {'action': 'scroll', 'selector': '#footer'},
        {'action': 'scroll', 'text': 'down'},
        {'action': 'scroll'},
      ]) {
        expect((await PreviewActions.execute('chat-a', args))['ok'], isTrue);
      }
      expect(calls, [
        'submit|form|null',
        'click|a.result|null',
        'scroll|#footer|null',
        'scroll|null|down',
        'scroll|null|down',
      ]);
      expect(
        (await PreviewActions.execute('chat-a', {
          'action': 'scroll',
          'text': 'sideways',
        }))['ok'],
        isFalse,
      );
    });
  });

  group('the prompt no longer asks for confirmation', () {
    test('web_preview describes direct actions, incl. submitting', () {
      final tool = builtinTools.firstWhere((t) => t.name == 'web_preview');
      expect(tool.description, isNot(contains('needs approval')));
      expect(tool.description, isNot(contains('with permission')));
      expect(tool.description, contains('including submitting'));
      expect(tool.description, contains('instead of a web search'));
      final action = (tool.parameters['properties'] as Map)['action'] as Map;
      expect(action['enum'], containsAll(['submit', 'scroll']));
      expect((tool.parameters['properties'] as Map)['submit'], isNotNull);
    });

    test('the system prompt tells the model to act directly', () {
      final prompt = ToolPromptBuilder().buildToolProtocolSection(
        tools: const [
          {'name': 'artifact_manager'},
          {'name': 'web_preview'},
        ],
        nativeToolCalling: true,
      );
      expect(prompt, contains('web_preview'));
      expect(prompt, contains('drive that tab instead of a web search'));
      expect(prompt, contains('they need no confirmation'));
      expect(prompt, isNot(contains('needs approval')));
      expect(prompt, isNot(contains('confirm before')));
    });
  });
}
