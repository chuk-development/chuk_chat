import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/shared/expressive/expressive_screen.dart';
import 'package:chuk_chat/shared/browser/browser_view_page.dart';
import 'package:chuk_chat/features/agents/browser/vnc_webview_controls.dart';
import 'package:flutter_rfb/flutter_rfb.dart';

import '../../support/fake_relay_controller.dart';

/// Counts the view start/stop the page sends the executor.
class _CountingRelay extends FakeRelayController {
  int starts = 0;
  int stops = 0;

  @override
  Future<void> startBrowserView({String? sessionKey}) async {
    starts++;
    lastSessionKey = sessionKey;
  }

  String? lastSessionKey;

  @override
  Future<void> stopBrowserView() async => stops++;
}

void main() {
  late _CountingRelay controller;

  setUp(() => controller = _CountingRelay());
  tearDown(() async => controller.dispose());

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: BrowserViewPage(controller: controller)),
    );
    await tester.pump();
  }

  testWidgets(
    'asks the executor for the stream and waits for its started event',
    (tester) async {
      await pumpPage(tester);
      expect(controller.starts, 1);
      expect(find.byType(ExpressiveScreen), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byKey(const Key('browser_view_exit_fullscreen')));
      await tester.pump();
      expect(find.text('connecting…'), findsOneWidget);

      controller.emit(
        const AgentsRelayBrowserView(
          status: 'started',
          message: 'no page open yet — ask the agent to open a browser',
        ),
      );
      await tester.pump();
      expect(find.textContaining('no page open yet'), findsOneWidget);

      controller.emit(
        const AgentsRelayBrowserView(
          status: 'error',
          message: 'vnc bridge failed',
        ),
      );
      await tester.pump();
      expect(find.text('vnc bridge failed'), findsOneWidget);
    },
  );

  testWidgets(
    'full screen hides the chrome and a floating button brings it back',
    (tester) async {
      await pumpPage(tester);
      expect(find.byType(ExpressiveScreen), findsNothing);
      expect(find.text('Agent browser'), findsNothing);
      expect(find.text('connecting…'), findsNothing);
      expect(
        find.byKey(const Key('browser_view_exit_fullscreen')),
        findsOneWidget,
      );

      // An error still surfaces in full screen: never a silent black screen.
      controller.emit(
        const AgentsRelayBrowserView(status: 'error', message: 'stream died'),
      );
      await tester.pump();
      expect(find.text('stream died'), findsOneWidget);

      await tester.tap(find.byKey(const Key('browser_view_exit_fullscreen')));
      await tester.pump();
      expect(find.byType(ExpressiveScreen), findsOneWidget);
      expect(find.text('Agent browser'), findsOneWidget);
      expect(find.text('stream died'), findsOneWidget);
    },
  );

  testWidgets('the full-screen controls start below the status-bar inset', (
    tester,
  ) async {
    // A Pixel-class window with a real status bar and a gesture bar.
    const double statusInset = 48;
    const Size window = Size(412, 892);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: statusInset, bottom: 24);
    addTearDown(tester.view.reset);

    await pumpPage(tester);

    for (final Key key in <Key>[
      const Key('browser_view_close'),
      const Key('browser_view_exit_fullscreen'),
    ]) {
      final Finder target = find.byKey(key);
      expect(target, findsOneWidget, reason: '$key is on screen');
      final Rect box = tester.getRect(target);
      // Below the status bar, never under it.
      expect(
        box.top,
        greaterThanOrEqualTo(statusInset),
        reason: '$key starts below the status inset',
      );
      // And big enough to hit.
      expect(box.height, greaterThanOrEqualTo(MobileLayout.minTouchTarget));
      expect(box.width, greaterThanOrEqualTo(MobileLayout.minTouchTarget));
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(window.width));
    }

    // The error banner keeps clear of the row instead of sitting behind it.
    controller.emit(
      const AgentsRelayBrowserView(status: 'error', message: 'stream died'),
    );
    await tester.pump();
    expect(
      tester.getTopLeft(find.text('stream died')).dy,
      greaterThanOrEqualTo(statusInset + MobileLayout.controlHeight),
    );
  });

  testWidgets('the full-screen toggle keeps the live stream alive', (
    tester,
  ) async {
    await pumpPage(tester);
    controller.emit(const AgentsRelayBrowserView(status: 'started'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final Finder stream = find.byType(RemoteFrameBufferWidget);
    expect(stream, findsOneWidget);
    // The element, not the widget: it owns the RFB isolate and the loopback
    // socket. Rebuilding it used to kill the isolate, close the bridge and
    // latch it shut, so one tap on "full screen" killed the view for good.
    final Element before = tester.element(stream);

    await tester.tap(find.byKey(const Key('browser_view_exit_fullscreen')));
    await tester.pump();
    expect(find.byType(ExpressiveScreen), findsOneWidget);
    expect(identical(tester.element(stream), before), isTrue);

    await tester.tap(find.byKey(const Key('browser_view_enter_fullscreen')));
    await tester.pump();
    expect(find.byType(ExpressiveScreen), findsNothing);
    expect(identical(tester.element(stream), before), isTrue);
  });

  testWidgets(
    'open() pushes a full-screen dialog route; leaving stops the stream',
    (tester) async {
      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              hostContext = context;
              return const Scaffold(body: Text('home'));
            },
          ),
        ),
      );
      BrowserViewPage.open(hostContext, controller);
      // Not pumpAndSettle: the page shows an indeterminate spinner until the
      // executor's `started` event, and that animation never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BrowserViewPage), findsOneWidget);
      final route = ModalRoute.of(tester.element(find.byType(BrowserViewPage)));
      expect((route as MaterialPageRoute).fullscreenDialog, isTrue);
      expect(controller.starts, 1);

      // A full-screen dialog closes with an X, not a back arrow.
      await tester.tap(find.byKey(const Key('browser_view_close')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BrowserViewPage), findsNothing);
      expect(controller.stops, 1);
    },
  );

  testWidgets('the view asks for the stream of its own thread only', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserViewPage(controller: controller, sessionKey: 'mail-1'),
      ),
    );
    await tester.pump();
    expect(controller.lastSessionKey, 'mail-1');
  });

  testWidgets(
    'no browser of its own shows an empty state, never an error banner',
    (tester) async {
      await pumpPage(tester);
      controller.emit(
        const AgentsRelayBrowserView(
          status: 'error',
          message: 'no browser open: no sandbox browser is running to watch',
          reason: 'no_display',
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('browser_view_empty')), findsOneWidget);
      expect(find.text('No browser open'), findsOneWidget);
      expect(find.textContaining('no sandbox browser'), findsNothing);
      expect(find.byType(VncLoadingSteps), findsNothing);
      // The way out stays.
      expect(find.byKey(const Key('browser_view_close')), findsOneWidget);
    },
  );

  for (final Brightness brightness in Brightness.values) {
    testWidgets('the loading steps and chips contrast in $brightness', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: BrowserViewPage(controller: controller),
        ),
      );
      await tester.pump();
      final ColorScheme cs = Theme.of(
        tester.element(find.byType(BrowserViewPage)),
      ).colorScheme;
      final Text label = tester.widget<Text>(find.text('Getting a machine'));
      final Color fg = label.style!.color!;
      final Color bg = VncOverlayColors.chip(cs);
      expect(bg.a, 1.0, reason: 'the chip is solid, not a see-through scrim');
      expect(
        _contrast(fg, bg),
        greaterThanOrEqualTo(4.5),
        reason: 'WCAG AA for the step text',
      );
      // The waiting step, which is dimmed, still reads.
      final Text next = tester.widget<Text>(find.text('Opening its screen'));
      expect(
        _contrast(Color.alphaBlend(next.style!.color!, bg), bg),
        greaterThanOrEqualTo(4.5),
      );
    });
  }
}

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final double la = _luminance(a);
  final double lb = _luminance(b);
  final double hi = la > lb ? la : lb;
  final double lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}
