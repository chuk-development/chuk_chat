// CHAT-258: the debug panel's event bus.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_models.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/core/diagnostics/renderer_info.dart';

void main() {
  late DebugTrace saved;

  setUp(() {
    saved = DebugTrace.instance;
    DebugTrace.instance = DebugTrace.forTest();
  });

  tearDown(() {
    DebugTrace.instance.debugSetEnabled(false);
    DebugTrace.instance = saved;
  });

  Future<List<ChatStreamEvent>> drain(Stream<ChatStreamEvent> s) => s.toList();

  group('off', () {
    test('collects nothing and hands the stream back as it is', () async {
      final Stream<ChatStreamEvent> source =
          Stream<ChatStreamEvent>.fromIterable(const <ChatStreamEvent>[
            ContentEvent('hi'),
            DoneEvent(),
          ]);
      DebugTrace.sendPressed();
      final Stream<ChatStreamEvent> traced = DebugTrace.traceRequest(
        source,
        chatId: 'c1',
        route: 'hosted',
      );
      expect(identical(traced, source), isTrue);
      await drain(traced);
      DebugTrace.mark('c1', 'payload built');
      DebugTrace.toolStarted('t1', 'web_search', const {'q': 'x'});
      DebugTrace.toolFinished('t1', isError: false);
      DebugTrace.error('c1', 'idle timeout', '60s');
      DebugTrace.connection('multiplex', 'lost');
      DebugTrace.saved('c1', cloud: true);
      expect(DebugTrace.instance.turns(), isEmpty);
      expect(DebugTrace.instance.entries(), isEmpty);
      expect(DebugTrace.instance.errors(), isEmpty);
    });
  });

  group('on', () {
    setUp(() => DebugTrace.instance.debugSetEnabled(true));

    test('builds one turn with a waterfall from a stream', () async {
      DebugTrace.sendPressed();
      final StreamController<ChatStreamEvent> ctrl =
          StreamController<ChatStreamEvent>();
      final Future<List<ChatStreamEvent>> out = drain(
        DebugTrace.traceRequest(
          ctrl.stream,
          chatId: 'c1',
          route: 'hosted',
          modelId: 'm/x',
          providerSlug: 'p',
        ),
      );
      DebugTrace.mark('c1', 'payload built');
      ctrl
        ..add(
          const MetaEvent({
            'model': {'id': 'm/x', 'name': 'X'},
            'provider': {'slug': 'fireworks'},
          }),
        )
        ..add(const ReasoningEvent('hmm'))
        ..add(const ContentEvent('hello'))
        ..add(const UsageEvent({'prompt_tokens': 10, 'completion_tokens': 3}))
        ..add(const DoneEvent());
      await ctrl.close();
      final List<ChatStreamEvent> events = await out;
      expect(events, hasLength(5));

      DebugTrace.saved('c1', cloud: false);
      DebugTrace.saved('c1', cloud: true);

      final List<DebugTurn> turns = DebugTrace.instance.turns(chatId: 'c1');
      expect(turns, hasLength(1));
      final DebugTurn t = turns.single;
      expect(t.model, 'm/x');
      expect(t.provider, 'fireworks');
      expect(t.contentChars, 5);
      expect(t.state, DebugTurnState.saved);
      final List<String> labels = t.hops().map((h) => h.mark.label).toList();
      expect(
        labels,
        containsAllInOrder(<String>[
          'send pressed',
          'request',
          'payload built',
          'first frame',
          'first reasoning',
          'first content',
          'done',
          'saved (device)',
          'saved (cloud)',
        ]),
      );
      expect(t.hops().where((h) => h.slowest), hasLength(1));
    });

    test('a second pass joins the open turn, tools land on it', () async {
      await drain(
        DebugTrace.traceRequest(
          Stream<ChatStreamEvent>.fromIterable(const [DoneEvent()]),
          chatId: 'c2',
          route: 'hosted',
        ),
      );
      DebugTrace.toolStarted('call-1', 'web_search', const {
        'query': 'weather',
        'api_key': 'sk-supersecretvalue123456',
      });
      DebugTrace.toolFinished('call-1', isError: false, result: 'ok');
      await drain(
        DebugTrace.traceRequest(
          Stream<ChatStreamEvent>.fromIterable(const [DoneEvent()]),
          chatId: 'c2',
          route: 'hosted',
        ),
      );
      final DebugTurn t = DebugTrace.instance.turns(chatId: 'c2').single;
      expect(t.passes, 2);
      expect(t.tools.single.name, 'web_search');
      expect(t.tools.single.args, contains('api_key=***'));
      expect(t.tools.single.args, isNot(contains('supersecret')));
    });

    test('errors are kept apart and scrubbed', () async {
      await drain(
        DebugTrace.traceRequest(
          Stream<ChatStreamEvent>.fromIterable(const [
            ErrorEvent('auth failed Bearer abc.def.ghi', code: 'auth'),
            DoneEvent(),
          ]),
          chatId: 'c3',
          route: 'hosted',
        ),
      );
      final List<DebugEntry> errors = DebugTrace.instance.errors();
      expect(errors, hasLength(1));
      expect(errors.single.label, contains('[auth]'));
      expect(errors.single.detail, isNot(contains('abc.def')));
      expect(
        DebugTrace.instance.turns(chatId: 'c3').single.state,
        DebugTurnState.error,
      );
    });

    test('the log is a bounded ring', () {
      for (int i = 0; i < DebugTrace.maxEntries + 50; i++) {
        DebugTrace.connection('multiplex', i.isEven ? 'ready' : 'lost');
      }
      expect(DebugTrace.instance.entries(), hasLength(DebugTrace.maxEntries));
      expect(
        DebugTrace.instance.errors(),
        hasLength(lessThanOrEqualTo(DebugTrace.maxErrors)),
      );
    });

    test('turns are bounded too', () async {
      for (int i = 0; i < DebugTrace.maxTurns + 5; i++) {
        await drain(
          DebugTrace.traceRequest(
            const Stream<ChatStreamEvent>.empty(),
            chatId: 'chat-$i',
            route: 'hosted',
          ),
        );
      }
      expect(DebugTrace.instance.turns(), hasLength(DebugTrace.maxTurns));
    });

    test('server timing frames become server marks', () async {
      final StreamController<ChatStreamEvent> ctrl =
          StreamController<ChatStreamEvent>();
      final Future<void> done = drain(
        DebugTrace.traceRequest(
          ctrl.stream,
          chatId: 'c4',
          route: 'hosted',
          clientRequestId: 'crid-1',
        ),
      );
      DebugTrace.transportBound('req-1', 'crid-1');
      DebugTrace.transportWrite('req-1');
      DebugTrace.serverTiming('req-1', const {
        'phase': 'complete',
        'server_total_ms': 900.0,
        'ttft_ms': 400.0,
      });
      await ctrl.close();
      await done;
      final DebugTurn t = DebugTrace.instance.turns(chatId: 'c4').single;
      final List<String> labels = t.marks.map((m) => m.label).toList();
      expect(labels, contains('socket write'));
      expect(labels, contains('server total'));
      expect(
        t.marks.firstWhere((m) => m.label == 'server total').server,
        isTrue,
      );
    });

    test('turning it off drops everything', () async {
      DebugTrace.connection('multiplex', 'ready');
      DebugTrace.instance.debugSetEnabled(false);
      expect(DebugTrace.instance.entries(), isEmpty);
    });
  });

  group('helpers', () {
    test('preview cuts and scrubs', () {
      final String p = preview('a  b\nc ${'x' * 200}', 20);
      expect(p.length, 20);
      expect(p.startsWith('a b c'), isTrue);
      expect(
        scrub(
          'key sk-abcdefghijklmnopqrstu and eyJhbGciOiJI.eyJzdWIiOiIx.c2lnbmF0dXJl',
        ),
        'key *** and ***',
      );
    });

    test('ring drops the oldest', () {
      final DebugRing<int> ring = DebugRing<int>(3)
        ..add(1)
        ..add(2)
        ..add(3)
        ..add(4);
      expect(ring.toList(), <int>[2, 3, 4]);
      expect(ring.newestFirst(), <int>[4, 3, 2]);
    });

    test('renderer from maps', () {
      expect(
        rendererFromMaps('/usr/lib/x86_64-linux-gnu/libnvidia-eglcore.so.580')
            .software,
        isFalse,
      );
      expect(
        rendererFromMaps('/usr/lib/libgallium-25.2.so\n/usr/lib/libLLVM.so.20')
            .software,
        isTrue,
      );
      expect(
        rendererFromMaps(
          '/usr/lib/libgallium-25.2.so\n/usr/lib/libLLVM.so.20\n/dev/dri/renderD128',
        ).software,
        isFalse,
      );
      expect(isSoftwareRenderer('llvmpipe (LLVM 20.1, 256 bits)'), isTrue);
    });
  });
}
