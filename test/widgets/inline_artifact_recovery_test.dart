import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/agents/thread/agents_tool_call_handler.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_tag_processor.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';

import '../support/test_app.dart';

const _html = '<button>Hallo</button><script>window.count = 0</script>';
const _tag =
    '<artifact id="test-page" type="html" title="Page">$_html</artifact>';

ToolCall _call({bool saved = false, String content = _html}) => ToolCall(
  name: 'artifact_manager',
  arguments: {
    'action': 'create',
    'artifact_id': 'test-page',
    'title': 'Page',
    'type': 'html',
    'content': content,
  },
  status: saved ? ToolCallStatus.completed : ToolCallStatus.error,
  result: saved
      ? 'created (type: html, version: 1)'
      : 'Error: PostgrestException 23503',
);

Widget _bubble({
  required List<ToolCall> calls,
  List<ContentBlock>? blocks,
  ValueChanged<String>? open,
  bool showTools = true,
}) {
  final child = MessageBubble(
    message: '',
    isUser: false,
    toolCalls: calls,
    contentBlocks: blocks,
    showToolCalls: showTools,
    showModelInfo: false,
    showReasoningTokens: false,
  );
  return testApp(
    ExpressiveScreen(
      builder: (_) => Center(
        child: SingleChildScrollView(
          child: SizedBox(
            width: 300,
            child: open == null
                ? child
                : WebPreviewScope(openHtml: open, child: child),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final handler = ToolCallHandler();
  ToolLoopSession session() => handler.createSession(
    initialUserMessage: 'Build a test page',
    history: const [],
    accessToken: 'test',
    nativeToolCalling: true,
    discoveryMode: false,
  );

  test(
    'a tag-only answer after a failed tool survives without an empty retry',
    () async {
      final turn = session()..toolCalls.add(_call());
      final result = await handler.processAssistantResponse(
        session: turn,
        content: _tag,
        reasoning: '',
      );
      expect(result.shouldContinue, isFalse);
      expect(result.finalContent, isEmpty);
      expect(result.inlineArtifacts.single.content, _html);
      expect(turn.emptyFinalRecoveryAttempts, 0);
    },
  );

  test('tools off delivers optional source previews without a write', () async {
    for (final prefix in ['', 'Here is the page.\n']) {
      final turn = handler.createSession(
        initialUserMessage: 'Show HTML',
        history: const [],
        accessToken: 'test',
        toolCallingEnabled: false,
      );
      final result = await handler.processAssistantResponse(
        session: turn,
        content: '$prefix$_tag',
        reasoning: '',
      );
      expect(result.shouldContinue, isFalse);
      expect(result.toolCalls, isEmpty);
      expect(result.inlineArtifacts, isEmpty);
      expect(result.finalContent, contains('```html\n$_html\n```'));
      expect(result.finalContent, isNot(contains('<artifact')));
      expect(
        await ArtifactTagProcessor.processTags(
          inlineArtifacts: result.inlineArtifacts,
          chatId: 'test',
        ),
        isEmpty,
      );
    }
  });

  test('a Sidekick can show HTML without a client artifact write', () async {
    final host = AgentsToolCallHandler.instance;
    final turn = host.createSession(
      initialUserMessage: 'Build a page',
      history: const [],
      accessToken: 'test',
      discoveryContextKey: 'inline-artifact-test',
    );
    final result = await host.processAssistantResponse(
      session: turn,
      content: _tag,
      reasoning: '',
    );
    expect(result.finalContent, '```html\n$_html\n```');
    expect(result.inlineArtifacts, isEmpty);
    expect(result.toolCalls, isEmpty);
  });

  test('verified prose retains its artifact separately and never writes an echo twice', () async {
    final turn = session()
      ..toolCalls.add(
        ToolCall(
          name: 'web_search',
          status: ToolCallStatus.completed,
          result: 'ok',
        ),
      );
    final first = await handler.processAssistantResponse(
      session: turn,
      content: 'Before $_tag after',
      reasoning: '',
    );
    expect(first.shouldContinue, isTrue);
    expect(first.inlineArtifacts, isEmpty);
    final finalAnswer = await handler.processAssistantResponse(
      session: turn,
      content: '[OK]',
      reasoning: '',
    );
    expect(finalAnswer.finalContent, 'Before  after');
    expect(finalAnswer.inlineArtifacts.single.content, _html);
    expect(
      await ArtifactTagProcessor.processTags(
        inlineArtifacts: finalAnswer.inlineArtifacts,
        priorCalls: [_call(saved: true)],
        chatId: 'test',
      ),
      isEmpty,
    );
  });

  test(
    'quoted examples and echoed tool results never produce page writes',
    () async {
      for (final example in [
        '```xml\n$_tag\n```',
        '`$_tag`',
        '<previous_tool_results>$_tag</previous_tool_results>',
      ]) {
        final result = await handler.processAssistantResponse(
          session: session(),
          content: 'A sample\n$example',
          reasoning: '',
        );
        expect(result.inlineArtifacts, isEmpty);
      }
    },
  );

  testWidgets(
    'a stored failed call offers its exact page in the pane only after a click',
    (tester) async {
      final pages = <String>[];
      final call = ToolCall.fromJson(_call().toJson());
      await tester.pumpWidget(_bubble(calls: [call], open: pages.add));
      await tester.pumpAndSettle();
      expect(pages, isEmpty);
      expect(find.byType(HtmlArtifactView), findsNothing);
      expect(find.textContaining('PostgrestException'), findsNothing);
      expect(find.text('Copy code'), findsOneWidget);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(pages, [_html]);
    },
  );

  testWidgets(
    'a later inline error replaces a failed native attempt, even with activity hidden',
    (tester) async {
      final original = _call(content: '<h1>Old</h1>');
      final replacement = _call();
      await tester.pumpWidget(
        _bubble(
          calls: [original, replacement],
          blocks: [
            ContentBlock.toolCalls([original]),
            const ContentBlock.text('Inline fallback'),
          ],
          showTools: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Page not saved'), findsOneWidget);
      expect(find.byType(HtmlArtifactView), findsNothing);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HtmlArtifactView>(find.byType(HtmlArtifactView)).html,
        _html,
      );
    },
  );

  testWidgets(
    'successful inline retry hides the earlier failure across rounds',
    (tester) async {
      final original = _call();
      await tester.pumpWidget(
        _bubble(
          calls: [original, _call(saved: true)],
          blocks: [
            ContentBlock.toolCalls([original]),
            const ContentBlock.text('Ready'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Page not saved'), findsNothing);
      expect(find.text('Preview'), findsNothing);
    },
  );
}
