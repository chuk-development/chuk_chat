// CHAT-287: the phone and the desktop draw one Agents run the same way.
//
// Owner report 2026-12-11 (phone, Sidekick "OSS Models"): the answer showed a
// "Skill · # Skills" row, and two notes the agent sent while it worked
// ("I am checking the prices", later "I am building the price check") stood
// in ONE bubble with the typing dots inside. The run on the box had sent two
// separate `message` frames and no skill call: the row was the host's skill
// list, re-sent because the agent's skills had changed.
//
// The same fake run is drawn in the phone list (messenger mode, 390 px) and
// in the desktop list (900 px), and both must show: no skill row, one bubble
// per note, the dots below the last one.
//
// `CHAT287_SHOTS=<dir>` writes a PNG of each layout.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/messages/chat_message_list_item.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/settings/services/mobile_chat_preferences.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/agents/activity/agents_live_status.dart';
import 'package:chuk_chat/features/agents/thread/agents_context_chip.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart'
    show agentsTranscriptFlags;
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';

import '../../support/fake_relay_controller.dart';
import '../../support/test_app.dart';

const String _key = 'chat287-agent';
const String _note1 = 'Ich prüfe gerade die Preise und die Benchmark-Artikel.';
const String _note2 =
    'Ich baue den Preis-Check in die Routine ein. Dauert ein paar Minuten.';

/// What one layout drew, in order, top to bottom.
class _Drawn {
  _Drawn({
    required this.bubbles,
    required this.chips,
    required this.textsInOwnBubble,
    required this.dotsBelowLast,
    required this.dotsInFirst,
  });
  final int bubbles;
  final List<String> chips;
  final bool textsInOwnBubble;
  final bool dotsBelowLast;
  final bool dotsInFirst;

  @override
  String toString() =>
      'bubbles=$bubbles chips=$chips own=$textsInOwnBubble '
      'dotsBelowLast=$dotsBelowLast dotsInFirst=$dotsInFirst';
}

Future<void> _loadFonts() async {
  for (final (String family, String file) in const [
    ('Inter', 'assets/fonts/Inter-wght.ttf'),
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

Future<void> _shoot(WidgetTester tester, String name) async {
  final String? dir = Platform.environment['CHAT287_SHOTS'];
  if (dir == null) return;
  final RenderRepaintBoundary boundary = tester.renderObject(
    find.byKey(const ValueKey<String>('shot')),
  ) as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
  });
}

void main() {
  final AgentsRunLedger ledger = AgentsRunLedger.instance;
  final AgentsRelayLink link = AgentsRelayLink.instance;

  setUpAll(_loadFonts);

  setUp(() async {
    // The owner's phone: "Show activity" on (one tap on a "Worked" line
    // turns it on for good), the debug view off.
    SharedPreferences.setMockInitialValues(<String, Object>{
      MobileChatPreferences.activityKey: true,
    });
    await MobileChatPreferences.instance.setActivity(true);
    await VerboseService.instance.setEnabled(false);
    debugAgentsChatCoreOverride = true;
    ChatOrigin.claimAgentsThread(_key);
    ledger.reset();
    link.reset();
    final FakeRelayController controller = FakeRelayController();
    controller.set(
      const AgentsRelayState(
        phase: AgentsRelayPhase.paired,
        peerDeviceId: 'host',
      ),
    );
    link.bind(controller);
  });

  tearDown(() async {
    ledger.reset();
    link.reset();
    ChatOrigin.reset();
    debugAgentsChatCoreOverride = null;
    await MobileChatPreferences.instance.setActivity(false);
    await VerboseService.instance.setEnabled(false);
  });

  /// The run of the report: the host's skill list, note 1, a tool, note 2,
  /// still working. The transport records each note in the ledger exactly
  /// as it writes it into the stream.
  String fakeRun() {
    ledger.begin(_key);
    ledger.context(
      _key,
      const AgentsRelayContext(
        source: 'skill',
        text: '<skill_catalog hash="3e8e">\n# Skills\n- automations',
      ),
    );
    ledger.said(_key, '$_note1\n\n');
    ledger.openTool(_key, 'list_automations');
    ledger.said(_key, '$_note2\n\n');
    return '$_note1\n\n$_note2\n\n'.trimRight();
  }

  Future<_Drawn> draw(
    WidgetTester tester, {
    required bool phone,
    required String shot,
  }) async {
    final String text = fakeRun();
    final double width = phone ? 390 : 900;
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The thread view hands both layouts the same flags.
    final flags = agentsTranscriptFlags(
      verbose: VerboseService.instance.enabled,
      preferences: MobileChatPreferences.instance,
    );
    final messages = <Map<String, String>>[
      <String, String>{'sender': 'user', 'text': 'Bau einen Preis-Check ein'},
      <String, String>{'sender': 'ai', 'text': text},
    ];
    final ThemeData theme = buildAppTheme(
      accent: const Color(0xFF5B9BD5),
      iconFg: Colors.white,
      bg: const Color(0xFF151515),
      brightness: Brightness.dark,
      uiFont: 'Inter',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: RepaintBoundary(
            key: const ValueKey<String>('shot'),
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: ChatMessageListItem(
                  messages: messages,
                  index: 1,
                  data: MessageRenderData(
                    sender: 'ai',
                    displayText: text,
                    reasoning: '',
                    isReasoningStreaming: false,
                    isStreamingMessage: true,
                    turnStartedAt: DateTime.now().subtract(
                      const Duration(seconds: 1),
                    ),
                  ),
                  uuid: const Uuid(),
                  maxWidth: width - 24,
                  activeChatId: _key,
                  flyInKey: null,
                  messengerMode: phone,
                  showToolCalls: flags.showToolCalls,
                  showReasoningTokens: flags.showThinking,
                  showModelInfo: false,
                  showTps: false,
                  isEditing: false,
                  actions: const <MessageBubbleAction>[],
                  userMessageActions: const <MessageBubbleAction>[],
                  onSwitchVariant: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await _shoot(tester, shot);

    final Finder t1 = find.textContaining('Preise', findRichText: true);
    final Finder t2 = find.textContaining('Routine', findRichText: true);
    expect(t1, findsOneWidget);
    expect(t2, findsOneWidget);
    final Finder b1 = find.ancestor(
      of: t1,
      matching: find.byType(MessageBubble),
    );
    final Finder b2 = find.ancestor(
      of: t2,
      matching: find.byType(MessageBubble),
    );
    final Finder dots = find.byKey(const ValueKey<String>('agents-live-below'));
    final bool dotsBelowLast =
        dots.evaluate().length == 1 &&
        find.descendant(of: b2.first, matching: dots).evaluate().isNotEmpty &&
        tester.getTopLeft(dots).dy >= tester.getBottomLeft(t2).dy;
    return _Drawn(
      bubbles: find.byType(MessageBubble).evaluate().length,
      chips: tester
          .widgetList<AgentsContextChip>(find.byType(AgentsContextChip))
          .map((AgentsContextChip c) => c.source)
          .toList(),
      textsInOwnBubble:
          b1.evaluate().isNotEmpty &&
          b2.evaluate().isNotEmpty &&
          b1.evaluate().first != b2.evaluate().first,
      dotsBelowLast: dotsBelowLast,
      dotsInFirst: find
          .descendant(of: b1.first, matching: dots)
          .evaluate()
          .isNotEmpty,
    );
  }

  testWidgets('phone and desktop draw the run the same', (tester) async {
    final _Drawn phone = await draw(tester, phone: true, shot: 'phone');
    final _Drawn desktop = await draw(tester, phone: false, shot: 'desktop');

    for (final _Drawn d in <_Drawn>[phone, desktop]) {
      // (1) The skill list is the agent's machinery: no row, even with
      // "Show activity" on.
      expect(d.chips, isNot(contains('skill')), reason: '$d');
      // (2) Two notes are two bubbles.
      expect(d.bubbles, 2, reason: '$d');
      expect(d.textsInOwnBubble, isTrue, reason: '$d');
      // (3) The dots stand below the last note, never inside the first.
      expect(d.dotsBelowLast, isTrue, reason: '$d');
      expect(d.dotsInFirst, isFalse, reason: '$d');
    }
    expect(phone.toString(), desktop.toString());
  });

  testWidgets('the debug view shows the skill row on both', (tester) async {
    await VerboseService.instance.setEnabled(true);
    final _Drawn phone = await draw(tester, phone: true, shot: 'phone_debug');
    final _Drawn desktop = await draw(
      tester,
      phone: false,
      shot: 'desktop_debug',
    );
    expect(phone.chips, contains('skill'));
    expect(desktop.chips, phone.chips);
  });

  test('both layouts take the same flags', () {
    final MobileChatPreferences prefs = MobileChatPreferences()
      ..showActivity = true
      ..showThinking = false;
    final a = agentsTranscriptFlags(verbose: false, preferences: prefs);
    expect(a.showToolCalls, isTrue);
    expect(a.showThinking, isFalse);
    final b = agentsTranscriptFlags(
      verbose: true,
      preferences: MobileChatPreferences(),
    );
    expect(b.showToolCalls, isTrue);
    expect(b.showThinking, isTrue);
  });

  group('agentsSplitLiveText', () {
    test('two notes are two parts', () {
      expect(
        agentsSplitLiveText('a\n\nb', <String>['a\n\n', 'b\n\n']),
        <String>['a', 'b'],
      );
    });
    test('one message stays whole', () {
      expect(agentsSplitLiveText('a', <String>['a']), isNull);
    });
    test('a text the ledger does not add up to stays whole', () {
      expect(agentsSplitLiveText('x\n\nb', <String>['a\n\n', 'b']), isNull);
    });
  });
}
