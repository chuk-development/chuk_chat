// CHAT-258: the debug panel and where it sits.
//
// `CHAT258_SHOTS=<dir> flutter test test/features/settings/diagnostics/debug_panel_test.dart`
// also writes PNGs of the panel with fake data into <dir>.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/core/diagnostics/renderer_info.dart';
import 'package:chuk_chat/features/settings/diagnostics/debug_panel.dart';
import 'package:chuk_chat/features/settings/diagnostics/debug_panel_host.dart';

ThemeData _theme(Brightness b) => buildAppTheme(
  accent: b == Brightness.dark ? kDefaultAccentColor : const Color(0xFF3B5BDB),
  iconFg: b == Brightness.dark ? kDefaultIconFgColor : const Color(0xFF1B1C1E),
  bg: b == Brightness.dark ? kDefaultBgColor : const Color(0xFFF7F7F8),
  brightness: b,
  uiFont: 'Inter',
);

/// Feeds a realistic turn: send, request, meta, reasoning, a tool round, a
/// second pass, done, saves, server timing, one error elsewhere.
Future<void> _fakeTurn(DebugTrace trace, String chatId) async {
  DebugTrace.instance = trace;
  DebugTrace.sendPressed();
  final StreamController<ChatStreamEvent> p1 =
      StreamController<ChatStreamEvent>();
  final Future<void> d1 = DebugTrace.traceRequest(
    p1.stream,
    chatId: chatId,
    route: 'hosted',
    modelId: 'deepseek/deepseek-v4.1-flash-1017',
    providerSlug: 'fireworks',
    pass: 1,
    clientRequestId: 'crid-1',
  ).drain<void>();
  await Future<void>.delayed(const Duration(milliseconds: 12));
  DebugTrace.mark(chatId, 'payload built');
  DebugTrace.transportBound('r1', 'crid-1');
  await Future<void>.delayed(const Duration(milliseconds: 3));
  DebugTrace.transportWrite('r1');
  await Future<void>.delayed(const Duration(milliseconds: 60));
  p1.add(
    const MetaEvent({
      'model': {'id': 'deepseek/deepseek-v4.1-flash-1017'},
      'provider': {'slug': 'fireworks'},
    }),
  );
  await Future<void>.delayed(const Duration(milliseconds: 180));
  p1.add(const ReasoningEvent('Looking at the question'));
  DebugTrace.serverTiming('r1', const {'phase': 'first_token', 'ttft_ms': 231});
  await Future<void>.delayed(const Duration(milliseconds: 40));
  p1.add(
    const ToolCallsEvent([
      NativeToolCall(id: 'c1', name: 'web_search', arguments: '{}'),
    ]),
  );
  p1.add(const DoneEvent());
  await p1.close();
  await d1;
  DebugTrace.toolStarted('c1', 'web_search', const {
    'query': 'weather in Kiel tomorrow',
    'token': 'abc',
  });
  await Future<void>.delayed(const Duration(milliseconds: 220));
  DebugTrace.toolFinished('c1', isError: false, result: '5 results');
  final StreamController<ChatStreamEvent> p2 =
      StreamController<ChatStreamEvent>();
  final Future<void> d2 = DebugTrace.traceRequest(
    p2.stream,
    chatId: chatId,
    route: 'hosted',
    modelId: 'deepseek/deepseek-v4.1-flash-1017',
    providerSlug: 'fireworks',
    pass: 2,
  ).drain<void>();
  await Future<void>.delayed(const Duration(milliseconds: 90));
  p2.add(const ContentEvent('Tomorrow in Kiel it will be '));
  await Future<void>.delayed(const Duration(milliseconds: 120));
  p2.add(
    const UsageEvent({
      'prompt_tokens': 5120,
      'completion_tokens': 212,
      'prompt_tokens_details': {'cached_tokens': 4864},
    }),
  );
  p2.add(const TpsEvent(88.4));
  DebugTrace.serverTiming('r1', const {
    'phase': 'complete',
    'preflight_ms': 14.2,
    'ttft_ms': 231.0,
    'generation_ms': 380.0,
    'server_total_ms': 640.0,
  });
  p2.add(const DoneEvent());
  await p2.close();
  await d2;
  DebugTrace.saved(chatId, cloud: false);
  await Future<void>.delayed(const Duration(milliseconds: 30));
  DebugTrace.saved(chatId, cloud: true);
  DebugTrace.connection('multiplex', 'ready');
  DebugTrace.error(chatId, 'idle timeout', 'no data for 60s', code: 'idle');
}

Future<void> _shoot(WidgetTester tester, Finder f, String name) async {
  final String? dir = Platform.environment['CHAT258_SHOTS'];
  if (dir == null) return;
  final RenderRepaintBoundary boundary =
      tester.renderObject(f) as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
  });
}

/// The app's bundled Inter and JetBrains Mono, so a PNG shows real glyphs.
Future<void> _loadFonts() async {
  for (final (String family, String file) in const [
    ('Inter', 'assets/fonts/Inter-wght.ttf'),
    ('JetBrains Mono', 'assets/fonts/JetBrainsMono-wght.ttf'),
  ]) {
    final File f = File(file);
    if (!f.existsSync()) continue;
    final FontLoader loader = FontLoader(family)
      ..addFont(
        Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())),
      );
    await loader.load();
  }
}

void main() {
  late DebugTrace saved;

  setUpAll(_loadFonts);

  setUp(() => saved = DebugTrace.instance);
  tearDown(() => DebugTrace.instance = saved);

  Future<DebugTrace> fedTrace(WidgetTester tester, String chatId) async {
    final DebugTrace trace = DebugTrace.forTest();
    trace.debugSetEnabled(true);
    await tester.runAsync(() => _fakeTurn(trace, chatId));
    return trace;
  }

  for (final Brightness b in Brightness.values) {
    testWidgets('panel shows the waterfall of a turn (${b.name})', (
      tester,
    ) async {
      final DebugTrace trace = await fedTrace(tester, 'chat-a');
      tester.view.physicalSize = const Size(420, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(b),
          home: RepaintBoundary(
            key: const ValueKey<String>('shot'),
            child: DebugPanel(
              trace: trace,
              chatId: 'chat-a',
              renderer: b == Brightness.dark
                  ? const RendererInfo(
                      renderer: 'llvmpipe (LLVM 20.1, 256 bits)',
                      software: true,
                      source: 'channel',
                    )
                  : const RendererInfo(
                      renderer: 'NVIDIA GeForce RTX 3060/PCIe/SSE2',
                      vendor: 'NVIDIA Corporation',
                      software: false,
                      source: 'channel',
                    ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Waterfall'), findsOneWidget);
      expect(find.textContaining('send pressed'), findsOneWidget);
      expect(find.textContaining('first content'), findsOneWidget);
      expect(find.textContaining('socket write'), findsOneWidget);
      expect(find.textContaining('server total'), findsOneWidget);
      expect(find.text('web_search'), findsOneWidget);
      expect(find.textContaining('fireworks'), findsWidgets);
      if (b == Brightness.dark) {
        expect(find.textContaining('SOFTWARE RENDERING'), findsOneWidget);
      }
      await _shoot(
        tester,
        find.byKey(const ValueKey('shot')),
        'panel_${b.name}',
      );
      trace.debugSetEnabled(false);
      await tester.pump(const Duration(milliseconds: 300));
    });
  }

  testWidgets('host: a wide window with a fake chat (shot)', (tester) async {
    final DebugTrace trace = await fedTrace(tester, 'chat-a');
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ThemeData theme = _theme(Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: RepaintBoundary(
          key: const ValueKey<String>('shot'),
          child: DebugPanelHost(
            trace: trace,
            child: Scaffold(
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          'Weather in Kiel tomorrow?',
                          style: TextStyle(color: theme.colorScheme.onPrimary),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Tomorrow in Kiel it will be …'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebugPanel), findsOneWidget);
    await _shoot(tester, find.byKey(const ValueKey('shot')), 'host_wide');
    trace.debugSetEnabled(false);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('host: off = the child alone, nothing else', (tester) async {
    final DebugTrace trace = DebugTrace.forTest();
    await tester.pumpWidget(
      MaterialApp(
        home: DebugPanelHost(trace: trace, child: const Text('shell')),
      ),
    );
    expect(find.text('shell'), findsOneWidget);
    expect(find.byType(DebugPanel), findsNothing);
    expect(find.byKey(const ValueKey('debug-panel-edge-tab')), findsNothing);
  });

  testWidgets('host docks the panel from the breakpoint on', (tester) async {
    final DebugTrace trace = DebugTrace.forTest()..debugSetEnabled(true);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late double shellWidth;
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(Brightness.dark),
        home: DebugPanelHost(
          trace: trace,
          child: Builder(
            builder: (context) {
              shellWidth = MediaQuery.sizeOf(context).width;
              return const Scaffold(body: Text('shell'));
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebugPanel), findsOneWidget);
    expect(tester.getSize(find.byType(DebugPanel)).width, 420);
    expect(shellWidth, 1600 - 420 - 1);
    expect(tester.getTopLeft(find.byType(DebugPanel)).dx, 1600 - 420);

    // Narrow: no docked panel, the edge tab opens it as an overlay.
    tester.view.physicalSize = const Size(1000, 900);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebugPanel), findsNothing);
    expect(find.text('shell'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('debug-panel-edge-tab')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebugPanel), findsOneWidget);
    trace.debugSetEnabled(false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebugPanel), findsNothing);
  });

  testWidgets('the shell keeps its state when the panel turns on', (
    tester,
  ) async {
    final DebugTrace trace = DebugTrace.forTest();
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(Brightness.dark),
        home: DebugPanelHost(trace: trace, child: const _Counter()),
      ),
    );
    await tester.tap(find.text('0'));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    trace.debugSetEnabled(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebugPanel), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    trace.debugSetEnabled(false);
    await tester.pump(const Duration(milliseconds: 300));
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: GestureDetector(onTap: () => setState(() => n++), child: Text('$n')),
  );
}
