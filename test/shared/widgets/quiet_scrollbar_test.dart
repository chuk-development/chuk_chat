// CHAT-445: the bar of a wide table was a thick white line across the text of
// its last row. It now has its own strip under the rows, is quiet, and shows
// on touch only while the table pans.
//
// The golden is the owner's table at his phone's size. Look at it after
//   flutter test test/shared/widgets/quiet_scrollbar_test.dart --update-goldens

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/markdown/chuk_table_classic.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/shared/widgets/quiet_scrollbar.dart';

import '../../widgets/charts/chart_test_support.dart';

const String _sites =
    '| Site | Unterkategorie | Adresse |\n|---|---|---|\n'
    '| [AnyDecentMusic](https://anydecentmusic.com/) | Curated Recommendations | anydecentmusic.com/chart |\n'
    '| [Bandcamp Daily](https://daily.bandcamp.com/) | Curated Recommendations | daily.bandcamp.com |\n'
    '| [Last.fm Stats](https://lastfmstats.com/) | Last.fm Tools | lastfmstats.com |\n'
    '| [EveryNoise](https://everynoise.com/) | Music Discovery | everynoise.com |\n';

ThemeData _dark(TargetPlatform platform) => ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Roboto',
  platform: platform,
);

Future<void> _pump(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.android,
  int tables = 1,
}) async {
  tester.view.devicePixelRatio = 2.625;
  tester.view.physicalSize = const Size(412, 915) * 2.625;
  // The phone's gesture bar: what pushed the old bar into the last row.
  tester.view.padding = const FakeViewPadding(bottom: 24 * 2.625);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _dark(platform),
      home: Scaffold(
        backgroundColor: const Color(0xFF141414),
        body: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF222325),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (int i = 0; i < tables; i++)
                  MarkdownMessage(
                    text: _sites,
                    textColor: const Color(0xFFE4E5E7),
                    backgroundColor: const Color(0xFF222325),
                    fontFamily: 'Roboto',
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _table(int i) => find.byType(ChukTableClassic).at(i);
Finder _bar(int i) =>
    find.descendant(of: _table(i), matching: find.byType(RawScrollbar));

ScrollPosition _position(WidgetTester tester, int i) =>
    tester.widget<RawScrollbar>(_bar(i)).controller!.position;

/// Where the thumb is painted (global), or null while it is hidden.
Rect? _thumb(WidgetTester tester, int i) {
  final Finder paint = find.descendant(
    of: _bar(i),
    matching: find.byWidgetPredicate(
      (Widget w) => w is CustomPaint && w.foregroundPainter is ScrollbarPainter,
    ),
  );
  final RenderBox box = tester.renderObject<RenderBox>(paint);
  final Rect all = box.localToGlobal(Offset.zero) & box.size;
  Rect? found;
  for (double y = all.height - 0.25; y > 0; y -= 0.5) {
    // Inside the bar's own strip only the painter answers.
    if (_paintedAt(tester, paint, y)) {
      final Rect line = Rect.fromLTWH(all.left, all.top + y, all.width, 0.5);
      found = found == null ? line : found.expandToInclude(line);
    }
  }
  return found;
}

bool _paintedAt(WidgetTester tester, Finder paint, double y) {
  final ScrollbarPainter painter =
      tester.widget<CustomPaint>(paint).foregroundPainter! as ScrollbarPainter;
  if (painter.fadeoutOpacityAnimation.value == 0) return false;
  final _Rects canvas = _Rects();
  painter.paint(canvas, tester.getSize(paint));
  return canvas.rects.any((Rect r) => r.top <= y && y <= r.bottom);
}

class _Rects extends Fake implements Canvas {
  final List<Rect> rects = <Rect>[];
  @override
  void drawPath(Path path, Paint paint) => rects.add(path.getBounds());
  @override
  void drawRect(Rect rect, Paint paint) {
    if (paint.color.a > 0) rects.add(rect);
  }

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {}
}

void main() {
  setUpAll(loadChartFonts);

  testWidgets('touch: hidden at rest, under the last row while panning', (
    tester,
  ) async {
    await _pump(tester);
    expect(_thumb(tester, 0), isNull);

    final TestGesture g = await tester.startGesture(
      tester.getCenter(find.text('Curated Recommendations').first),
    );
    await g.moveBy(const Offset(-30, 0));
    await g.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_position(tester, 0).pixels, greaterThan(20));

    final Rect thumb = _thumb(tester, 0)!;
    final Rect lastRow = tester.getRect(find.text('Music Discovery'));
    expect(thumb.top, greaterThan(lastRow.bottom));
    expect(thumb.bottom, lessThan(tester.getRect(_bar(0)).bottom));
    expect(thumb.height, lessThanOrEqualTo(3.1));

    await g.up();
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(_thumb(tester, 0), isNull);
  });

  testWidgets('mouse: shows on hover, and the thumb is never white', (
    tester,
  ) async {
    await _pump(tester, platform: TargetPlatform.linux);
    expect(_thumb(tester, 0), isNull);
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(_bar(0)));
    await tester.pumpAndSettle();
    expect(_thumb(tester, 0), isNotNull);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(_thumb(tester, 0), isNull);

    final ColorScheme scheme = _dark(TargetPlatform.linux).colorScheme;
    final Color thumb = tester.widget<RawScrollbar>(_bar(0)).thumbColor!;
    expect(thumb, scheme.onSurfaceVariant.withValues(alpha: 0.4));
  });

  testWidgets('the right edge fades only while there is more', (tester) async {
    await _pump(tester);
    final RenderQuietEdgeFade fade = tester.renderObject<RenderQuietEdgeFade>(
      find.byKey(const ValueKey<String>('chuk-table-fade')),
    );
    expect(fade.strength, 1);
    final ScrollPosition position = _position(tester, 0);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(fade.strength, 0);
    expect(fade.alwaysNeedsCompositing, isFalse);
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    expect(fade.strength, greaterThan(0));
  });

  testWidgets('golden: at rest, while panning, at the end', (tester) async {
    await _pump(tester, tables: 3);
    final ScrollPosition end = _position(tester, 2);
    end.jumpTo(end.maxScrollExtent);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final TestGesture g = await tester.startGesture(
      tester.getCenter(find.text('Last.fm Tools').at(1)),
    );
    await g.moveBy(const Offset(-30, 0));
    await g.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/quiet_scrollbar_phone_dark.png'),
    );
    await g.up();
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });
}
