import 'package:flutter_test/flutter_test.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/services/tool_call_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  ToolLoopSession newSession(ToolCallHandler handler) => handler.createSession(
    initialUserMessage: 'build me a paper',
    history: const [],
    accessToken: 'test-token',
    toolCallingEnabled: true,
    discoveryMode: false,
  );

  ToolCall completed(
    String name, [
    Map<String, dynamic> args = const {},
    String result = 'ok',
  ]) => ToolCall(
    id: 'tc-$name-${args.hashCode}-${result.hashCode}',
    name: name,
    arguments: args,
    status: ToolCallStatus.completed,
    result: result,
  );

  // A successful typst_compile result always carries a persisted "version: N";
  // a failed compile does not. The safety-limit message must only report a PDF
  // for the former.
  const typstOk =
      'Typst artifact "paper" created (version: 1, stored end-to-end '
      'encrypted in Supabase).';

  // Push the session's enforcer right up to its per-turn ceiling so the next
  // enforce() call (inside processAssistantResponse) trips the safety limit.
  void exhaustIterations(ToolLoopSession session) {
    // enforce() increments then checks `> max`, so kMaxToolRoundsPerTurn
    // empty passes leave the counter at the cap and the next (the real call)
    // trips.
    for (var i = 0; i < kMaxToolRoundsPerTurn; i++) {
      session.enforcer.enforce(const []);
    }
  }

  // The limit no longer ends the turn: it forces final passes without tools.
  // Only a model that keeps asking for tools through all of them gets the
  // fallback text, which is what these tests check.
  Future<String> tripLimit(
    ToolCallHandler handler,
    ToolLoopSession session,
  ) async {
    exhaustIterations(session);
    const call =
        '<tool_call>{"name":"generate_image","arguments":{}}</tool_call>';
    var result = await handler.processAssistantResponse(
      session: session,
      content: call,
      reasoning: '',
    );
    while (result.shouldContinue) {
      expect(result.nextStep!.message, kForcedFinalAnswerNote);
      result = await handler.processAssistantResponse(
        session: session,
        content: call,
        reasoning: '',
      );
    }
    return result.finalContent ?? '';
  }

  group('tool-limit fallback message', () {
    test('reports the compiled PDF when typst_compile completed', () async {
      final handler = ToolCallHandler();
      final session = newSession(handler)
        ..toolCalls.add(completed('typst_compile', const {}, typstOk));

      final msg = await tripLimit(handler, session);
      expect(msg, contains('PDF'));
      expect(msg, contains('ready above'));
      expect(msg, isNot(contains('simpler prompt')));
    });

    test('reports the artifact for artifact_manager create/rewrite', () async {
      final handler = ToolCallHandler();
      final session = newSession(handler)
        ..toolCalls.add(completed('artifact_manager', {'action': 'create'}));

      final msg = await tripLimit(handler, session);
      expect(msg, contains('artifact'));
      expect(msg, isNot(contains('simpler prompt')));
    });

    test('names multiple deliverables together', () async {
      final handler = ToolCallHandler();
      final session = newSession(handler)
        ..toolCalls.add(completed('typst_compile', const {}, typstOk))
        ..toolCalls.add(completed('generate_image'));

      final msg = await tripLimit(handler, session);
      expect(msg, contains('PDF'));
      expect(msg, contains('image'));
    });

    test('falls back to the summary offer when nothing was produced', () async {
      final handler = ToolCallHandler();
      final session = newSession(handler)
        ..toolCalls.add(completed('web_search'));

      final msg = await tripLimit(handler, session);
      expect(msg, contains('sum them up'));
    });

    test(
      'a typst_compile that failed to compile is not a delivered PDF',
      () async {
        final handler = ToolCallHandler();
        // Completed status, but the compile failed so no version was persisted
        // and no artifact card was shown — must not be reported as a ready PDF.
        final session = newSession(handler)
          ..toolCalls.add(
            completed(
              'typst_compile',
              const {},
              'Typst compile failed. The source was NOT saved.',
            ),
          );

        final msg = await tripLimit(handler, session);
        expect(msg, contains('sum them up'));
        expect(msg, isNot(contains('PDF')));
      },
    );

    test('an errored deliverable does not count as delivered', () async {
      final handler = ToolCallHandler();
      final session = newSession(handler)
        ..toolCalls.add(
          ToolCall(
            id: 'tc-err',
            name: 'typst_compile',
            arguments: const {},
            status: ToolCallStatus.error,
            result: 'Error: HTTP 502 — bad gateway',
          ),
        );

      final msg = await tripLimit(handler, session);
      expect(msg, contains('sum them up'));
    });
  });
}
