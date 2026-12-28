// The app's sheet, search field, picker row and logo tile (docs/DESIGN.md
// §2.3).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/components/components.dart';
import 'package:chuk_chat/shared/icons/remote_logo_tile.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/shared/widgets/searchable_picker.dart';

import '../../support/icon_finder.dart';
import '../../support/test_app.dart';

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

const Size _phone = Size(412, 915);
const Size _wide = Size(1200, 800);

Future<void> _open(
  WidgetTester tester,
  Size size,
  void Function(BuildContext) open,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _dark(),
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Scaffold(
        // The builder is the button's own, so an anchored panel opens at it.
        body: Center(
          child: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

List<PickerOption<int>> _options(int n, {int selected = -1}) =>
    <PickerOption<int>>[
      for (int i = 0; i < n; i++)
        PickerOption<int>(
          key: ValueKey<int>(i),
          value: i,
          label: 'Row $i',
          icon: Icons.bolt,
          selected: i == selected,
        ),
    ];

Finder _iconIn(Finder of, IconData icon) =>
    find.descendant(of: of, matching: findIcon(icon));

final Finder _close = find.byKey(const ValueKey<String>('app-sheet-close'));

void main() {
  testWidgets('a phone gets a sheet with a handle and no close chip', (
    tester,
  ) async {
    await _open(
      tester,
      _phone,
      (c) => showAppSheet<void>(
        c,
        title: 'Title',
        builder: (_) => const Text('Body'),
      ),
    );
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(MenuSheetHandle), findsOneWidget);
    expect(_close, findsNothing);
    final Material surface = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(surface.color, _dark().colorScheme.surfaceContainerLow);
    expect(
      surface.shape,
      const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(kMenuSheetRadius),
        ),
      ),
    );
  });

  testWidgets('a wide window gets a dialog that the chip closes', (
    tester,
  ) async {
    await _open(
      tester,
      _wide,
      (c) => showAppSheet<void>(
        c,
        title: 'Title',
        builder: (_) => const Text('Body'),
      ),
    );
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(MenuSheetHandle), findsNothing);
    expect(tester.getSize(find.byType(AppSheetFrame)).width, 480);
    await tester.tap(_close);
    await tester.pumpAndSettle();
    expect(find.text('Body'), findsNothing);
  });

  testWidgets('the sheet stays under 80 % and above the keyboard', (
    tester,
  ) async {
    await _open(
      tester,
      _phone,
      (c) => showSearchablePicker<int>(c, title: 'T', options: _options(40)),
    );
    expect(
      tester.getSize(find.byType(AppSheetFrame)).height,
      closeTo(_phone.height * kAppSheetHeightFactor, 0.5),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final Rect frame = tester.getRect(find.byType(AppSheetFrame));
    expect(frame.bottom, _phone.height - 300);
    expect(frame.top, greaterThanOrEqualTo(24));
    expect(tester.takeException(), isNull);
  });

  testWidgets('title, leading slot and field line up', (tester) async {
    await _open(
      tester,
      _phone,
      (c) => showSearchablePicker<int>(c, title: 'T', options: _options(9)),
    );
    expect(tester.getTopLeft(find.text('T')).dx, kAppSheetGutter);
    final Finder row = find.byKey(const ValueKey<int>(0));
    expect(
      tester.getCenter(_iconIn(row, Icons.bolt)).dx,
      tester
          .getCenter(_iconIn(find.byType(AppSearchField), Icons.search_rounded))
          .dx,
    );
    expect(
      tester.getTopLeft(find.text('Search')).dx,
      tester.getTopLeft(find.text('Row 0')).dx,
    );
    expect(tester.getSize(row).height, greaterThanOrEqualTo(52));
  });

  testWidgets('the search keeps the field where it is', (tester) async {
    await _open(
      tester,
      _phone,
      (c) => showSearchablePicker<int>(c, title: 'T', options: _options(9)),
    );
    final double before = tester.getTopLeft(find.byType(AppSearchField)).dy;
    await tester.enterText(find.byType(TextField), 'row 7');
    await tester.pumpAndSettle();
    expect(find.byType(AppPickerRow), findsOneWidget);
    expect(tester.getTopLeft(find.byType(AppSearchField)).dy, before);
  });

  testWidgets('a wide window anchors the picker as a panel', (tester) async {
    int? picked;
    await _open(tester, _wide, (c) async {
      picked = await showSearchablePicker<int>(c, options: _options(20));
    });
    expect(tester.takeException(), isNull);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('Row 1'));
    await tester.pumpAndSettle();
    expect(picked, 1);
  });

  testWidgets('the chosen row keeps the full text colour and has a check', (
    tester,
  ) async {
    await _open(
      tester,
      _phone,
      (c) => showSearchablePicker<int>(
        c,
        title: 'T',
        options: _options(3, selected: 1),
      ),
    );
    final ThemeData theme = _dark();
    expect(
      tester.widget<Text>(find.text('Row 1')).style?.color,
      theme.colorScheme.onSurface,
    );
    expect(
      _iconIn(find.byKey(const ValueKey<int>(1)), Icons.check),
      findsOneWidget,
    );
    expect(
      _iconIn(find.byKey(const ValueKey<int>(0)), Icons.check),
      findsNothing,
    );
  });

  test('the field is a visible step off every surface', () {
    for (final ThemePreset preset in kThemePresets) {
      for (final (ThemeVariant v, Brightness b) in <(ThemeVariant, Brightness)>[
        (preset.light, Brightness.light),
        (preset.dark, Brightness.dark),
      ]) {
        final ThemeData theme = buildAppTheme(
          accent: v.accent,
          iconFg: v.iconFg,
          bg: v.bg,
          brightness: b,
          contrast: v.contrast,
          palette: v.palette,
        );
        for (final Color surface in <Color>[
          theme.scaffoldBackgroundColor,
          theme.m3.surfaceContainerLow,
          theme.m3.surfaceContainer,
          theme.m3.surfaceContainerHigh,
          theme.m3.surfaceContainerHighest,
        ]) {
          expect(
            contrastRatio(searchFieldFill(theme, surface), surface),
            greaterThan(1.09),
            reason: '${preset.name} ${b.name} $surface',
          );
        }
      }
    }
  });

  group('readLogo', () {
    Uint8List picture(int side, int Function(int x, int y) rgba) {
      final Uint8List out = Uint8List(side * side * 4);
      for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
          ByteData.sublistView(out).setUint32((y * side + x) * 4, rgba(x, y));
        }
      }
      return out;
    }

    bool inMark(int x, int y) => x >= 4 && x < 12 && y >= 6 && y < 10;

    test('a black mark on nothing: trimmed, light tile', () {
      final LogoReading r = readLogo(
        picture(16, (x, y) => inMark(x, y) ? 0x000000FF : 0),
        16,
        16,
      )!;
      expect(r.ink, const Rect.fromLTRB(4, 6, 12, 10));
      expect(r.ownBackground, isFalse);
      expect(r.light, isFalse);
    });

    test('a white mark on nothing: dark tile', () {
      final LogoReading r = readLogo(
        picture(16, (x, y) => inMark(x, y) ? 0xFFFFFFFF : 0),
        16,
        16,
      )!;
      expect(r.light, isTrue);
      expect(r.ownBackground, isFalse);
    });

    test('an app icon keeps its own background', () {
      expect(
        readLogo(picture(16, (x, y) => 0x1E3A8AFF), 16, 16)!.ownBackground,
        isTrue,
      );
    });

    test('an empty picture is no logo', () {
      expect(readLogo(picture(4, (x, y) => 0), 4, 4), isNull);
    });
  });
}
