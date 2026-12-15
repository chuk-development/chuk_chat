// The in-chat call dock (CHAT-299): the orb's state line follows the call,
// the controls drive the controller, and the slot shows only for its chat.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/voice/voice_call_controller.dart';
import 'package:chuk_chat/features/voice/voice_call_models.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_dock.dart';
import 'package:chuk_chat/features/voice/widgets/voice_call_fullscreen_page.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

String _status(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey<String>('voice-dock-status')))
    .data!;

void main() {
  testWidgets(
    'live controls show the meter without a timer or expanded route',
    (tester) async {
      final c = VoiceCallController.forTesting();
      c.debugSetState(phase: VoiceCallPhase.connecting, chatId: 'a');
      await tester.pumpWidget(_host(VoiceCallDock(controller: c)));
      expect(_status(tester), 'Connecting…');
      c.debugSetState(phase: VoiceCallPhase.live, chatId: 'a');
      await tester.pump();
      final meter = find.byKey(
        const ValueKey<String>('voice-dock-visualization'),
      );
      expect(meter, findsOneWidget);
      expect(find.byType(Text), findsNothing);
      expect(find.byTooltip('Full screen'), findsNothing);
      await tester.tap(meter);
      await tester.pump();
      expect(find.byType(VoiceCallFullscreenPage), findsNothing);
      c.debugSetState(phase: VoiceCallPhase.ending, chatId: 'a');
      await tester.pump();
      expect(_status(tester), 'Ending call…');
    },
  );

  testWidgets('mute toggles the controller microphone', (tester) async {
    final c = VoiceCallController.forTesting();
    c.debugSetState(phase: VoiceCallPhase.live, chatId: 'a');
    await tester.pumpWidget(_host(VoiceCallDock(controller: c)));

    await tester.tap(find.byTooltip('Mute'));
    await tester.pump();
    expect(c.micMuted, isTrue);
    expect(find.byTooltip('Unmute'), findsOneWidget);

    await tester.tap(find.byTooltip('Unmute'));
    await tester.pump();
    expect(c.micMuted, isFalse);
  });

  testWidgets('end call hangs up', (tester) async {
    final c = VoiceCallController.forTesting();
    c.debugSetState(phase: VoiceCallPhase.live, chatId: 'a');
    await tester.pumpWidget(_host(VoiceCallDock(controller: c)));

    await tester.tap(find.byTooltip('End call'));
    // The teardown runs on real async work (sounds, the store).
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(c.isActive, isFalse);
  });

  testWidgets(
    'the pill moves within the chat and passes outside taps through',
    (tester) async {
      final c = VoiceCallController.forTesting();
      c.debugSetState(phase: VoiceCallPhase.live, chatId: 'a');
      var taps = 0;
      await tester.pumpWidget(
        _host(
          Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
              ),
              VoiceCallDockSlot(chatId: 'a', controller: c),
            ],
          ),
        ),
      );
      final dock = find.byKey(const ValueKey<String>('voice-call-dock'));
      expect(tester.getBottomLeft(dock).dy, 600);
      await tester.tapAt(const Offset(15, 570));
      expect(taps, 1);
      await tester.drag(dock, const Offset(-900, -900));
      await tester.pump();
      expect(tester.getTopLeft(dock), Offset.zero);
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      expect(c.micMuted, isTrue);
      expect(tester.getTopLeft(dock), Offset.zero);
      c.resetDock();
      await tester.pump();
      expect(tester.getBottomLeft(dock).dy, 600);
      expect(tester.getCenter(dock).dx, 400);
    },
  );

  testWidgets('a failed call shows why and closes', (tester) async {
    final c = VoiceCallController.forTesting();
    c.debugSetState(
      phase: VoiceCallPhase.failed,
      chatId: 'a',
      error: 'No microphone',
    );
    await tester.pumpWidget(_host(VoiceCallDock(controller: c)));
    expect(_status(tester), 'No microphone');
    expect(find.byTooltip('Mute'), findsNothing);
    expect(find.byTooltip('Full screen'), findsNothing);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(c.phase, VoiceCallPhase.idle);
  });

  testWidgets('the slot shows the dock only for its own chat', (tester) async {
    final c = VoiceCallController.forTesting();
    c.debugSetState(phase: VoiceCallPhase.live, chatId: 'other');
    await tester.pumpWidget(
      _host(VoiceCallDockSlot(chatId: 'a', controller: c)),
    );
    expect(find.byKey(const ValueKey<String>('voice-call-dock')), findsNothing);

    c.debugSetState(phase: VoiceCallPhase.live, chatId: 'a');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(
      find.byKey(const ValueKey<String>('voice-call-dock')),
      findsOneWidget,
    );

    c.debugSetState(phase: VoiceCallPhase.ended, chatId: 'a');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey<String>('voice-call-dock')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('presence calls back only when the dock comes or goes', () {
    final c = VoiceCallController.forTesting();
    var changes = 0;
    final presence = VoiceCallDockPresence(
      chatId: () => 'a',
      onChanged: () => changes++,
      controller: c,
    );
    expect(presence.shown, isFalse);
    c.debugSetState(phase: VoiceCallPhase.connecting, chatId: 'a');
    expect(presence.shown, isTrue);
    expect(changes, 1);
    c.debugSetState(
      phase: VoiceCallPhase.live,
      chatId: 'a',
      agentSpeaking: true,
    );
    c.debugSetState(
      phase: VoiceCallPhase.live,
      chatId: 'a',
      agentThinking: true,
    );
    expect(changes, 1);
    c.debugSetState(phase: VoiceCallPhase.ended, chatId: 'a');
    expect(changes, 2);
    presence.dispose();
    c.debugSetState(phase: VoiceCallPhase.live, chatId: 'a');
    expect(changes, 2);
  });
}
