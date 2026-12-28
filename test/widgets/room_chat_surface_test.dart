// CHAT-286: a group opens like a Sidekick chat. Same place, same header,
// same bubbles; @mentions are highlighted in messages and in the composer.
//
// CHAT286_PNG=1 writes PNGs into _scratch/chat286/ (real fonts), phone
// 412x915 and desktop 1440x900, for a look without a window.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/app/shell/messenger_shell.dart';
import 'package:chuk_chat/features/agents/widgets/sidekick_composer_pill.dart';
import 'package:chuk_chat/features/chat/screens/swipe_chat_pager.dart';
import 'package:chuk_chat/features/home/widgets/home_page.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/agents/rooms/room_source.dart';
import 'package:chuk_chat/app/shell/app_mode_service.dart';
import 'package:chuk_chat/core/notifications/notification_router.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';
import 'package:chuk_chat/shared/text/mention_text.dart';
import 'package:chuk_chat/features/chat/messages/message_bubble.dart';
import 'package:chuk_chat/features/agents/rooms/room_details_panel.dart';
import 'package:chuk_chat/features/agents/rooms/room_mention_picker.dart';
import 'package:chuk_chat/features/agents/rooms/room_thread_page.dart';
import 'package:chuk_chat/features/agents/rooms/room_thread_view.dart';

import '../platform_specific/mobile/mobile_support.dart';
import '../support/fake_relay_controller.dart';
import '../support/test_app.dart';

final bool _write = Platform.environment['CHAT286_PNG'] == '1';
final String _tag = Platform.environment['CHAT286_TAG'] ?? 'after';

class _MemoryStore implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};

  @override
  Future<String?> read(String key) async => map[key];

  @override
  Future<void> write(String key, String value) async => map[key] = value;

  @override
  Future<void> delete(String key) async => map.remove(key);
}

class _Session implements AccountSessionSource {
  const _Session();

  @override
  AccountSession? current() => const AccountSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );

  @override
  Future<AccountSession?> refresh() async => current();
}

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

Future<void> _png(WidgetTester tester, String name) async {
  if (!_write) return;
  final RenderRepaintBoundary rb = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey<String>('shot')),
  );
  await tester.runAsync(() async {
    final ui.Image image = await rb.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final File out = File('_scratch/chat286/${_tag}_$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

/// A few frames: the shell keeps animations running, so no settle.
Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (int i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _Shell {
  _Shell(this.controller, this.roster, this.rooms, this.room);
  final FakeRelayController controller;
  final LocalAgentRosterSource roster;
  final LocalRoomSource rooms;
  final AgentsRoom room;
}

Future<_Shell> _pumpShell(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final roster = LocalAgentRosterSource();
  final plover = roster.addAgent(name: 'cerulean-plover');
  final wahl = roster.addAgent(name: 'Wahlradar');
  final rooms = LocalRoomSource();
  final room = rooms.addRoom(
    AgentsRoomDraft(
      name: 'Test-Gruppe',
      members: <AgentsRoomMember>[
        AgentsRoomMember(agentId: plover.id, handle: 'cerulean-plover'),
        AgentsRoomMember(agentId: wahl.id, handle: 'wahlradar'),
      ],
    ),
  );
  final controller = FakeRelayController();
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey<String>('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _dark(),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessengerShell(
          appMode: AppModeService(initial: AppMode.agents)
            ..show(AppMode.agents),
          relayControllerBuilder: () async => controller,
          sessionSource: const _Session(),
          pairingStore: AgentsPairingStore(backend: _MemoryStore()),
          rosterSource: roster,
          roomSource: rooms,
          onSignOut: () {},
        ),
      ),
    ),
  );
  await _frames(tester);
  controller.set(
    const AgentsRelayState(
      phase: AgentsRelayPhase.paired,
      peerDeviceId: 'cowork-host',
    ),
  );
  await _frames(tester);
  return _Shell(controller, roster, rooms, room);
}

AgentsRelayRoomHistory _history(_Shell s) {
  final AgentsRoomMember plover = s.room.members[0];
  final AgentsRoomMember wahl = s.room.members[1];
  return AgentsRelayRoomHistory(
    roomId: s.room.id,
    turns: <AgentsRelayRoomTurn>[
      AgentsRelayRoomTurn(
        roomId: s.room.id,
        round: 1,
        agentId: '',
        handle: '',
        kind: 'user',
        text: '@all Stellt euch bitte in einem Satz vor.',
      ),
      AgentsRelayRoomTurn(
        roomId: s.room.id,
        round: 1,
        agentId: plover.agentId,
        handle: plover.handle,
        text:
            'Hallo, ich bin @cerulean-plover – ich erledige Aufgaben direkt '
            'auf deinem Rechner: recherchieren, Dateien schreiben, Befehle '
            'ausführen und am Ende das fertige Ergebnis liefern.',
      ),
      AgentsRelayRoomTurn(
        roomId: s.room.id,
        round: 1,
        agentId: wahl.agentId,
        handle: wahl.handle,
        text:
            'Hallo, ich bin @wahlradar – ich behalte Themen und Entwicklungen '
            'im Blick und liefere dir ein fertiges, kurzes Ergebnis.',
      ),
      AgentsRelayRoomTurn(
        roomId: s.room.id,
        round: 2,
        agentId: '',
        handle: '',
        kind: 'user',
        text: '@wahlradar kennst du dich mit Wahlumfragen aus?',
      ),
      AgentsRelayRoomTurn(
        roomId: s.room.id,
        round: 2,
        agentId: wahl.agentId,
        handle: wahl.handle,
        text: 'Ja. Ich lese die großen Institute und zeige dir den Trend.',
      ),
      AgentsRelayRoomTurn(
        roomId: s.room.id,
        round: 2,
        agentId: wahl.agentId,
        handle: wahl.handle,
        text: 'Soll ich @cerulean-plover die Tabelle bauen lassen?',
      ),
    ],
  );
}

/// Swipes the phone to the next place until the group is in view.
Future<void> _openGroupOnPhone(WidgetTester tester) async {
  for (int i = 0; i < 4; i++) {
    if (find.byType(RoomThreadView).evaluate().isNotEmpty) return;
    await tester.fling(
      find.byType(SwipeChatPager),
      const Offset(-300, 0),
      1000,
    );
    await _frames(tester, 12);
  }
}

/// Every span of the rich texts under [of] whose text is [text].
List<TextSpan> _spans(WidgetTester tester, Finder of, String text) {
  final List<TextSpan> out = <TextSpan>[];
  for (final RichText r in tester.widgetList<RichText>(
    find.descendant(of: of, matching: find.byType(RichText)),
  )) {
    r.text.visitChildren((InlineSpan span) {
      if (span is TextSpan && span.text == text) out.add(span);
      return true;
    });
  }
  return out;
}

void main() {
  setUpAll(() async {
    if (!_write) return;
    await loadRealFonts();
    // The PNG is taken outside fake time, where the chat screen's plugins
    // really answer: quiet them.
    for (final String name in <String>[
      'com.llfbandit.record/messages',
      'plugins.flutter.io/path_provider',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
  });
  tearDown(() {
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    NotificationRouter.instance.reset();
  });

  testWidgets('render: phone group', (tester) async {
    final _Shell s = await _pumpShell(tester, const Size(412, 915));
    await _png(tester, 'phone_sidekick');
    await tester.tap(find.byType(SidekickComposerPill));
    await _frames(tester);
    await _png(tester, 'phone_sidekick_panel');
    await tester.tapAt(const Offset(200, 300));
    await _frames(tester);
    await tester.tap(find.bySemanticsIdentifier('composer_add'));
    await _frames(tester);
    await _png(tester, 'phone_attach_panel');
    await tester.tapAt(const Offset(200, 300));
    await _frames(tester);
    // The group is a place of the swipe, after the Sidekicks.
    await _openGroupOnPhone(tester);
    expect(find.byType(RoomThreadView), findsOneWidget);
    s.controller.emit(_history(s));
    await _frames(tester);
    await _png(tester, 'phone_group');
    // Typing a mention: highlighted, the picker offers the members.
    await tester.enterText(find.byType(TextField).last, 'Frage an @wa');
    await _frames(tester, 4);
    await _png(tester, 'phone_group_typing');
  }, skip: !_write);

  testWidgets('render: desktop group', (tester) async {
    final _Shell s = await _pumpShell(tester, const Size(1440, 900));
    await _png(tester, 'desktop_sidekick');
    await tester.tap(find.text('Test-Gruppe').first);
    await _frames(tester);
    expect(find.byType(RoomThreadView), findsOneWidget);
    s.controller.emit(_history(s));
    await _frames(tester);
    await _png(tester, 'desktop_group');
    await tester.enterText(find.byType(TextField).last, 'Frage an @');
    await _frames(tester, 4);
    await _png(tester, 'desktop_group_typing');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  }, skip: !_write);

  group('a group opens like a Sidekick chat', () {
    testWidgets('phone: in the body under the row, no route of its own; '
        'its composer pill opens its details; back goes to Home', (
      tester,
    ) async {
      final _Shell s = await _pumpShell(tester, const Size(412, 915));
      await _openGroupOnPhone(tester);
      expect(find.byType(RoomThreadView), findsOneWidget);
      // The same route as the Sidekick thread: nothing to go back from.
      final ModalRoute<Object?> route = ModalRoute.of(
        tester.element(find.byType(RoomThreadView)),
      )!;
      expect(route.isFirst, isTrue);
      expect(
        route,
        same(
          ModalRoute.of(
            tester.element(find.byType(AgentsThreadView, skipOffstage: false)),
          ),
        ),
      );
      // The composer names the group, as it names a Sidekick.
      expect(
        tester
            .widget<SidekickComposerPill>(find.byType(SidekickComposerPill))
            .place
            .id,
        s.room.id,
      );
      expect(find.byType(AgentsThreadView), findsNothing, reason: 'off stage');

      // A tap on the name: the group's details, as a Sidekick's settings.
      await tester.tap(find.byType(SidekickComposerPill));
      await _frames(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('sidekick_panel_settings')),
      );
      await _frames(tester);
      expect(find.byType(RoomDetailsPanel), findsOneWidget);
      Navigator.of(tester.element(find.byType(RoomDetailsPanel))).pop();
      await _frames(tester);
      expect(find.byType(RoomThreadView), findsOneWidget);

      // Android back: Home, as from a Sidekick.
      await tester.binding.handlePopRoute();
      await _frames(tester);
      expect(find.byType(HomePage), findsOneWidget);
    });

    testWidgets('desktop: in the centre pane under a Sidekick header, no '
        'close chip; the details chip opens the details pane', (tester) async {
      await _pumpShell(tester, const Size(1440, 900));
      await tester.tap(find.text('Test-Gruppe').first);
      await _frames(tester);
      expect(find.byType(RoomThreadView), findsOneWidget);
      expect(
        ModalRoute.of(tester.element(find.byType(RoomThreadView)))!.isFirst,
        isTrue,
      );
      expect(
        find.byKey(const ValueKey<String>('room-header-pill')),
        findsOneWidget,
      );
      expect(find.byTooltip('Close room (Esc)'), findsNothing);
      expect(find.byType(BackButton), findsNothing);
      // The thread keeps its socket behind the group.
      expect(
        find.byType(AgentsThreadView, skipOffstage: false),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('room-header-details')),
      );
      await _frames(tester);
      expect(find.byType(RoomDetailsPanel), findsOneWidget);
    });
  });

  group('the thread', () {
    Future<void> pumpView(WidgetTester tester, List<AgentsRoomTurn> turns) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RoomThreadView(
                roomName: 'launch',
                roomId: 'room-1',
                turns: turns,
                members: const <AgentsRoomMember>[
                  AgentsRoomMember(agentId: 'a', handle: 'amber'),
                  AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
                ],
              ),
            ),
          ),
        );

    testWidgets('a small sender row over the first answer of each run; the '
        "answers are the Sidekick's bubbles", (tester) async {
      await pumpView(tester, const <AgentsRoomTurn>[
        AgentsRoomTurn(round: 1, agentId: 'a', handle: 'amber', text: 'one'),
        AgentsRoomTurn(round: 1, agentId: 'a', handle: 'amber', text: 'two'),
        AgentsRoomTurn(round: 1, agentId: 'b', handle: 'cobalt', text: 'x'),
      ]);
      await tester.pump();
      final Finder rows = find.byKey(const ValueKey<String>('room-sender'));
      expect(rows, findsNWidgets(2));
      final Text name = tester.widget<Text>(
        find.descendant(of: rows.first, matching: find.text('@amber')),
      );
      final ThemeData theme = Theme.of(tester.element(rows.first));
      // The label voice, not a coloured headline.
      expect(name.style?.fontSize, theme.textTheme.labelMedium?.fontSize);
      expect(name.style?.color, theme.colorScheme.onSurfaceVariant);
      final List<MessageBubble> bubbles = tester
          .widgetList<MessageBubble>(find.byType(MessageBubble))
          .toList();
      expect(
        bubbles.every((MessageBubble b) => b.uniformAnswerBubbles),
        isTrue,
      );
    });

    testWidgets('@mentions of members and @all are marked in sent and '
        'received messages; other @words are not', (tester) async {
      await pumpView(tester, const <AgentsRoomTurn>[
        AgentsRoomTurn.user('@all hi, and @amber first'),
        AgentsRoomTurn(
          round: 1,
          agentId: 'b',
          handle: 'cobalt',
          text: 'ask @amber, not @zed or mail@amber.dev',
        ),
      ]);
      await tester.pump();
      final Finder mine = find.byWidgetPredicate(
        (Widget w) => w is MessageBubble && w.isUser,
      );
      final Finder theirs = find.byWidgetPredicate(
        (Widget w) => w is MessageBubble && !w.isUser,
      );
      for (final (Finder f, String t) in <(Finder, String)>[
        (mine, '@all'),
        (mine, '@amber'),
        (theirs, '@amber'),
      ]) {
        final List<TextSpan> hits = _spans(tester, f, t);
        expect(hits, isNotEmpty, reason: t);
        expect(hits.first.style?.backgroundColor, isNotNull, reason: t);
        expect(hits.first.style?.fontWeight, FontWeight.w700, reason: t);
        // A mark, not a link.
        expect(hits.first.style?.decoration, isNot(TextDecoration.underline));
      }
      expect(_spans(tester, theirs, '@zed'), isEmpty);
    });

    test('splitMentions: only members, only where a mention may stand', () {
      final Set<String> h = roomMentionHandles(const <AgentsRoomMember>[
        AgentsRoomMember(agentId: 'a', handle: 'amber'),
      ]);
      List<String> marked(String t) => <String>[
        for (final MentionPart p in splitMentions(t, h))
          if (p.mention) p.text,
      ];
      expect(marked('@amber.'), <String>['@amber']);
      expect(marked('(@amber) @AMBER @all @everyone'), <String>[
        '@amber',
        '@AMBER',
        '@all',
        '@everyone',
      ]);
      expect(marked('mail@amber.dev @amberx @zed'), isEmpty);
      expect(marked('@amber-'), <String>['@amber']);
    });
  });

  group('the composer', () {
    Future<StreamController<AgentsRelayInbound>> pumpPage(
      WidgetTester tester,
      List<String> sent,
    ) async {
      final StreamController<AgentsRelayInbound> ctrl =
          StreamController<AgentsRelayInbound>.broadcast();
      addTearDown(ctrl.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoomThreadPage(
              roomId: 'r1',
              roomName: 'launch',
              inbound: ctrl.stream,
              onSend: sent.add,
              members: const <AgentsRoomMember>[
                AgentsRoomMember(agentId: 'a', handle: 'amber'),
                AgentsRoomMember(agentId: 'b', handle: 'cobalt'),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      return ctrl;
    }

    TextEditingController field(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!;

    List<String> markedInField(WidgetTester tester) {
      final TextSpan span = field(tester).buildTextSpan(
        context: tester.element(find.byType(TextField)),
        style: const TextStyle(),
        withComposing: false,
      );
      final List<String> out = <String>[];
      span.visitChildren((InlineSpan s) {
        if (s is TextSpan && s.style?.backgroundColor != null) {
          out.add(s.text ?? '');
        }
        return true;
      });
      return out;
    }

    testWidgets('typing @ opens the members; Enter inserts the highlighted '
        'handle, which is marked in the field', (tester) async {
      await pumpPage(tester, <String>[]);
      await tester.enterText(find.byType(TextField), 'hi @co');
      await tester.pump();
      expect(find.byType(RoomMentionPicker), findsOneWidget);
      // Marked while it is typed.
      expect(markedInField(tester), <String>['@co']);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(field(tester).text, 'hi @cobalt ');
      expect(find.byType(RoomMentionPicker), findsNothing);
      expect(markedInField(tester), <String>['@cobalt']);
    });

    testWidgets('arrow keys move through the list; a tap inserts too', (
      tester,
    ) async {
      await pumpPage(tester, <String>[]);
      await tester.enterText(find.byType(TextField), '@');
      await tester.pump();
      // @all first, then the members.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(field(tester).text, '@amber ');

      await tester.enterText(find.byType(TextField), '@amber and @');
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(RoomMentionPicker),
          matching: find.text('@cobalt'),
        ),
      );
      await tester.pump();
      expect(field(tester).text, '@amber and @cobalt ');
      expect(markedInField(tester), <String>['@amber', '@cobalt']);
    });
  });
}
