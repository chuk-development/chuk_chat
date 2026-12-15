// CHAT-284: the sidebar list stays between its head and its foot.
//
// Both phone sidebars (Chats and Sidekicks) and both desktop ones float a
// head (with the navigation block joined under it) and an account line over
// one scrolling list. Two rules:
//
// 1. At the end of the list the last row is fully above the account line,
//    with the normal list gap between them, and no more than that.
// 2. A row that scrolls up is cut off at the bottom of the navigation
//    block. Nothing of it paints between the nav cards, beside the head or
//    up in the status bar.
//
// Set SIDEBAR_BOUNDS_PNG=1 to also write PNGs (real fonts, dark theme) into
// _scratch/chat284/.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/chat/models/stored_chat.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_desktop.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_mobile.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/features/agents/widgets/agent_roster_view.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_chrome.dart';

import '../platform_specific/mobile/mobile_support.dart';
import '../support/test_app.dart';

final bool _writePngs = Platform.environment['SIDEBAR_BOUNDS_PNG'] == '1';
final String _pngTag = Platform.environment['SIDEBAR_BOUNDS_TAG'] ?? 'after';

/// Pixel 7 Pro, in logical pixels.
const Size _phone = Size(412, 915);
const Size _desk = Size(300, 760);

final GlobalKey _boundary = GlobalKey();
const ValueKey<String> _half = ValueKey<String>('sidebar-half');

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
  for (int i = 0; i < 30; i++) {
    final DateTime at = now.subtract(Duration(days: i * 3));
    ChatStorageState.chatsById['c$i'] = StoredChat.forSidebar(
      id: 'c$i',
      createdAt: at,
      updatedAt: at,
      isStarred: i < 2,
      title: 'Chat number $i',
    );
  }
}

LocalAgentRosterSource _roster() => LocalAgentRosterSource(
  seed: <AgentsAgent>[
    for (int i = 0; i < 14; i++) agent(id: 'a$i', name: 'Sidekick $i'),
  ],
);

enum _Kind { chatsPhone, sidekicksPhone, chatsDesk, sidekicksDesk }

Widget _sidebar(_Kind kind) {
  switch (kind) {
    case _Kind.chatsPhone:
      return SidebarMobile(
        onChatSelected: (_) {},
        onSettingsTapped: () {},
        onWorkspacesTapped: () {},
        onMediaTapped: () {},
        onNewChatTapped: () {},
        onCollapseTapped: () {},
        selectedChatId: null,
        isCompactMode: false,
      );
    case _Kind.sidekicksPhone:
    case _Kind.sidekicksDesk:
      return AgentRosterView(
        phone: kind == _Kind.sidekicksPhone,
        source: _roster(),
        onSelect: (_, _) {},
        onAddAgent: () {},
        onCreateRoom: () {},
        onToggleCollapsed: () {},
        onOpenSettings: () {},
        accountLabel: 'Chuk Finley',
        mainAgentSection: true,
      );
    case _Kind.chatsDesk:
      return SidebarDesktop(
        onChatSelected: (_) {},
        onSettingsTapped: () {},
        onWorkspacesTapped: () {},
        onMediaTapped: () {},
        onNewChatTapped: () {},
        selectedChatId: null,
        isCompactMode: false,
        showWorkspacesButton: false,
      );
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Kind kind, {
  required Size size,
  double top = 0,
  double bottom = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final EdgeInsets inset = EdgeInsets.only(top: top, bottom: bottom);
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
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(size: size, padding: inset, viewPadding: inset),
            child: Scaffold(
              backgroundColor: Colors.black,
              body: SizedBox(key: _half, child: _sidebar(kind)),
            ),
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
    final File out = File('_scratch/chat284/${_pngTag}_$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// Jumps to [offset] (null: the very end) and lets any layout that follows
/// settle, then jumps again in case the end moved.
Future<void> _scrollTo(WidgetTester tester, double? offset) async {
  for (int i = 0; i < 3; i++) {
    final ScrollPosition p = _position(tester);
    p.jumpTo(offset ?? p.maxScrollExtent);
    await tester.pumpAndSettle();
  }
}

/// The cards of the scrolling list (not the floating chrome).
List<Rect> _listCards(WidgetTester tester) => <Rect>[
  for (final Element e
      in find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(SbCard),
          )
          .evaluate())
    tester.getRect(find.byWidget(e.widget)),
];

/// The lowest y at which anything of [box] can still be painted: the top
/// of the tightest clip among its ancestors.
double _clipTop(RenderObject box) {
  double top = double.negativeInfinity;
  RenderObject? node = box.parent;
  while (node != null) {
    if (node is RenderClipRect) {
      final Rect clip =
          node.clipper?.getClip(node.size) ?? (Offset.zero & node.size);
      top = math.max(top, node.localToGlobal(clip.topLeft).dy);
    } else if (node is RenderViewportBase && node.clipBehavior != Clip.none) {
      top = math.max(top, node.localToGlobal(Offset.zero).dy);
    }
    node = node.parent;
  }
  return top;
}

/// Bottom of the navigation block that is joined under the head.
double _navBottom(WidgetTester tester) {
  double bottom = 0;
  for (final Element e in find.byType(SbNavCard).evaluate()) {
    final Rect r = tester.getRect(find.byWidget(e.widget));
    bottom = math.max(bottom, r.bottom);
  }
  return bottom;
}

Future<void> _checkBounds(
  WidgetTester tester,
  String name, {
  required double statusBar,
}) async {
  await _png(tester, '${name}_rest');

  // 1. The end of the list: the last row clears the account line by the
  //    list gap, and the list cannot be pulled further than that.
  await _scrollTo(tester, null);
  await _png(tester, '${name}_end');
  final Rect foot = tester.getRect(find.byType(SbAccountLine));
  final double lastBottom = _listCards(tester)
      .map((Rect r) => r.bottom)
      .reduce(math.max);
  expect(
    lastBottom,
    lessThanOrEqualTo(foot.top - kSbListEndGap + 0.01),
    reason:
        'last row ($lastBottom) must end a gap above the foot '
        '(${foot.top})',
  );
  expect(
    lastBottom,
    greaterThanOrEqualTo(foot.top - 2 * kSbListEndGap - 0.01),
    reason: 'no more than the normal padding under the last row',
  );

  // 2. Half way: rows under the head are cut at the navigation block.
  final ScrollPosition p = _position(tester);
  await _scrollTo(tester, p.maxScrollExtent / 2);
  await _png(tester, '${name}_mid');
  final double navBottom = _navBottom(tester);
  expect(navBottom, greaterThan(statusBar));
  int under = 0;
  for (final Element e
      in find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(SbCard),
          )
          .evaluate()) {
    final RenderBox box = e.renderObject! as RenderBox;
    final double top = box.localToGlobal(Offset.zero).dy;
    final double bottom = top + box.size.height;
    if (top >= navBottom) continue;
    under++;
    final double visibleTop = math.max(top, _clipTop(box));
    // Either cut away entirely, or painted only from the nav block down.
    expect(
      visibleTop >= bottom - 0.01 || visibleTop >= navBottom - 0.01,
      isTrue,
      reason:
          'a row paints from $visibleTop, above the nav block '
          '($navBottom)',
    );
  }
  expect(under, greaterThan(0), reason: 'the test must scroll rows under');

  // The update check's timer must not outlive the test.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUpAll(loadRealFonts);

  setUp(() {
    _seedChats();
    RosterPins.instance.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });
  tearDown(ChatStorageState.chatsById.clear);

  const List<(double, double)> insets = <(double, double)>[
    (24, 0),
    (24, 24),
    (48, 48),
  ];
  for (final (double top, double bottom) in insets) {
    for (final _Kind kind in <_Kind>[_Kind.chatsPhone, _Kind.sidekicksPhone]) {
      testWidgets('${kind.name}: status bar ${top.toInt()}, gesture bar '
          '${bottom.toInt()}', (WidgetTester tester) async {
        await _pump(tester, kind, size: _phone, top: top, bottom: bottom);
        await _checkBounds(
          tester,
          '${kind.name}_t${top.toInt()}_b${bottom.toInt()}',
          statusBar: top,
        );
      });
    }
  }

  for (final _Kind kind in <_Kind>[_Kind.chatsDesk, _Kind.sidekicksDesk]) {
    testWidgets('${kind.name}: desktop panel', (WidgetTester tester) async {
      await _pump(tester, kind, size: _desk);
      await _checkBounds(tester, kind.name, statusBar: 0);
    });
  }
}
