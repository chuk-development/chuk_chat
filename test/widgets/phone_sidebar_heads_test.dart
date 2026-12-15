// CHAT-271: on a phone, the sidebar of Chats and the sidebar of Sidekicks
// have one head. Same height, same place under the status bar, the
// navigation rows under it on the same lines, and nothing drawn under the
// status bar.
//
// Set PHONE_SIDEBAR_PNG=1 to also write a PNG of both sidebars side by side
// (Pixel 7 Pro size, real fonts, dark theme) into _scratch/chat271/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_mobile.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/features/agents/widgets/agent_roster_view.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';

import '../platform_specific/mobile/mobile_support.dart';
import '../support/test_app.dart';

final bool _writePngs = Platform.environment['PHONE_SIDEBAR_PNG'] == '1';

/// Pixel 7 Pro, in logical pixels.
const Size _phone = Size(412, 915);
const double _gap = 16;

final GlobalKey _boundary = GlobalKey();
const ValueKey<String> _chatsKey = ValueKey<String>('chats-half');
const ValueKey<String> _sidekicksKey = ValueKey<String>('sidekicks-half');

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

void _seedChats() {
  ChatStorageState.chatsById.clear();
  final DateTime now = DateTime.now();
  for (int i = 0; i < 6; i++) {
    final DateTime at = now.subtract(Duration(days: i));
    ChatStorageState.chatsById['c$i'] = StoredChat.forSidebar(
      id: 'c$i',
      createdAt: at,
      updatedAt: at,
      isStarred: i < 2,
      title: 'Chat number $i',
    );
  }
}

/// One phone screen with a status bar of [top] and a home indicator of
/// [bottom], as the device reports them.
Widget _screen(Key key, double top, double bottom, Widget child) {
  return Builder(
    builder: (BuildContext context) {
      final MediaQueryData media = MediaQuery.of(context);
      final EdgeInsets inset = EdgeInsets.only(top: top, bottom: bottom);
      return SizedBox(
        key: key,
        width: _phone.width,
        height: _phone.height,
        child: MediaQuery(
          data: media.copyWith(
            size: _phone,
            padding: inset,
            viewPadding: inset,
          ),
          child: child,
        ),
      );
    },
  );
}

Future<void> _pumpBoth(WidgetTester tester, double top) async {
  tester.view.physicalSize = Size(_phone.width * 2 + _gap, _phone.height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final LocalAgentRosterSource roster = LocalAgentRosterSource(
    seed: <AgentsAgent>[
      for (final String name in <String>['Fireworks Lora', 'Wahlradar', 'Mail'])
        agent(id: name.toLowerCase(), name: name),
    ],
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        theme: _dark(),
        darkTheme: _dark(),
        themeMode: ThemeMode.dark,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _screen(
                _chatsKey,
                top,
                24,
                SidebarMobile(
                  onChatSelected: (_) {},
                  onSettingsTapped: () {},
                  onWorkspacesTapped: () {},
                  onMediaTapped: () {},
                  onNewChatTapped: () {},
                  onCollapseTapped: () {},
                  selectedChatId: null,
                  isCompactMode: false,
                ),
              ),
              const SizedBox(width: _gap),
              _screen(
                _sidekicksKey,
                top,
                24,
                AgentRosterView(
                  phone: true,
                  source: roster,
                  onSelect: (_, _) {},
                  onAddAgent: () {},
                  onCreateRoom: () {},
                  onToggleCollapsed: () {},
                  onOpenSettings: () {},
                  accountLabel: 'Chuk Finley',
                  mainAgentSection: true,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _png(WidgetTester tester, String name) async {
  if (!_writePngs) return;
  final RenderRepaintBoundary rb = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final ui.Image image = await rb.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final File out = File('_scratch/chat271/$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

/// [finder] inside one half, in that half's own coordinates.
Rect _rectIn(WidgetTester tester, Key half, Finder finder) {
  final Finder inHalf = find.descendant(of: find.byKey(half), matching: finder);
  expect(inHalf, findsOneWidget);
  final Offset origin = tester.getTopLeft(find.byKey(half));
  return tester.getRect(inHalf).shift(-origin);
}

void main() {
  setUpAll(loadRealFonts);

  setUp(() {
    _seedChats();
    RosterPins.instance.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });
  tearDown(ChatStorageState.chatsById.clear);

  for (final double top in <double>[24, 48]) {
    testWidgets('one head, under a status bar of ${top.toInt()} px', (
      tester,
    ) async {
      await _pumpBoth(tester, top);
      await _png(tester, 'both_top${top.toInt()}');

      final Rect chatsHead = _rectIn(
        tester,
        _chatsKey,
        find.byType(SbPhoneHead),
      );
      final Rect kicksHead = _rectIn(
        tester,
        _sidekicksKey,
        find.byType(SbPhoneHead),
      );
      // Below the status bar, never under it.
      expect(chatsHead.top, greaterThanOrEqualTo(top));
      expect(kicksHead.top, greaterThanOrEqualTo(top));
      // One head: same box in both halves.
      expect(kicksHead, chatsHead);

      // The first navigation row starts on the same line in both halves.
      final Rect chatsSearch = _rectIn(
        tester,
        _chatsKey,
        find.widgetWithText(SbNavCard, 'Search'),
      );
      final Rect kicksSearch = _rectIn(
        tester,
        _sidekicksKey,
        find.widgetWithText(SbNavCard, 'Search'),
      );
      expect(kicksSearch, chatsSearch);

      // Nothing of either sidebar but its background reaches into the
      // status bar: the first card of each block starts below it.
      for (final Key half in <Key>[_chatsKey, _sidekicksKey]) {
        for (final Element e
            in find
                .descendant(
                  of: find.byKey(half),
                  matching: find.byType(SbNavCard),
                )
                .evaluate()) {
          final RenderBox box = e.renderObject! as RenderBox;
          final double y =
              box.localToGlobal(Offset.zero).dy -
              tester.getTopLeft(find.byKey(half)).dy;
          expect(y, greaterThanOrEqualTo(chatsHead.bottom));
        }
      }

      // Same account line at the foot, above the home indicator.
      final Rect chatsFoot = _rectIn(
        tester,
        _chatsKey,
        find.byType(SbAccountLine),
      );
      final Rect kicksFoot = _rectIn(
        tester,
        _sidekicksKey,
        find.byType(SbAccountLine),
      );
      expect(kicksFoot, chatsFoot);
      expect(chatsFoot.bottom, lessThanOrEqualTo(_phone.height - 24));

      // The update check's timer must not outlive the test.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
