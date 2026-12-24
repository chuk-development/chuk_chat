// Preview of the pixel weather card: renders one PNG per look, to put next
// to the reference frames in _scratch/pixel-weather/frames/.
//
// Opt-in, it only writes files:
//
//   PIXEL_WEATHER_SHOTS=1 flutter test test/manual/pixel_weather_preview_test.dart
//
// Output: _scratch/pixel-weather/out/<name>.png at 2x.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_card.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_page.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_model.dart';
import 'package:chuk_chat/features/dashboard/widgets/weather_tile.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';

const String _out = '_scratch/pixel-weather/out';
final bool _enabled = Platform.environment['PIXEL_WEATHER_SHOTS'] == '1';

Future<void> _loadFonts() async {
  final File f = File('assets/fonts/Inter-wght.ttf');
  if (!f.existsSync()) return;
  final FontLoader loader = FontLoader(
    'Inter',
  )..addFont(Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())));
  await loader.load();
}

ThemeData _theme() {
  final ThemePreset plane = kThemePresets.first;
  final ThemeVariant v = plane.dark;
  return buildAppTheme(
    accent: v.accent,
    iconFg: v.iconFg,
    bg: v.bg,
    brightness: Brightness.dark,
    contrast: v.contrast,
    palette: v.palette,
  ).copyWith(splashFactory: InkRipple.splashFactory);
}

/// The reference day: Glen Orrin, sunrise 7:41, sunset 8:02 pm, heavy rain
/// at 3 pm.
Map<String, dynamic> glenOrrin({int code = 0, List<int>? codes}) {
  const List<int> hours = <int>[0, 3, 6, 9, 12, 15, 18, 21];
  const List<int> temps = <int>[6, 5, 6, 10, 17, 14, 12, 8];
  final List<int> c = codes ?? <int>[0, 0, 0, 0, 0, 65, 1, 0];
  return <String, dynamic>{
    'location': 'Glen Orrin',
    'current': <String, dynamic>{
      'temp': 6,
      'feels_like': 4,
      'code': code,
      'humidity': 81,
      'wind_speed': 12,
      'wind_dir': 'SW',
      'precipitation': 0,
      'unit_temp': 'C',
      'time': '00:00',
      'sunrise': '07:41',
      'sunset': '20:02',
    },
    'hourly': <Map<String, dynamic>>[
      for (int i = 0; i < hours.length; i++)
        <String, dynamic>{
          'time': '${hours[i].toString().padLeft(2, '0')}:00',
          'temp': temps[i],
          'code': c[i],
          'precip_prob': c[i] >= 51 ? 90 : 5,
        },
    ],
    'daily': <Map<String, dynamic>>[
      for (int i = 0; i < 7; i++)
        <String, dynamic>{
          'date': '2026-12-${(23 + i).toString().padLeft(2, '0')}',
          'code': <int>[65, 2, 0, 3, 61, 73, 1][i],
          'temp_max': <int>[17, 15, 13, 12, 14, 6, 9][i],
          'temp_min': <int>[5, 7, 4, 6, 8, 0, 2][i],
          'precip_prob': <int>[90, 20, 0, 10, 70, 60, 10][i],
        },
    ],
  };
}

Future<void> _shoot(WidgetTester tester, String name) async {
  final RenderRepaintBoundary boundary = tester.renderObject(
    find.byKey(const ValueKey<String>('shot')),
  ) as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 2);
    final ByteData? bytes = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    if (bytes == null) return;
    Directory(_out).createSync(recursive: true);
    File('$_out/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
  });
}

Widget _host(Widget child, {double width = 460}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: _theme().copyWith(
    textTheme: _theme().textTheme.apply(fontFamily: 'Inter'),
  ),
  home: Scaffold(
    backgroundColor: const Color(0xFFE9E1C8),
    body: Center(
      child: RepaintBoundary(
        key: const ValueKey<String>('shot'),
        child: Container(
          color: const Color(0xFFE9E1C8),
          padding: const EdgeInsets.all(20),
          width: width + 40,
          child: child,
        ),
      ),
    ),
  ),
);

class _Selected extends StatelessWidget {
  const _Selected({required this.data, required this.slot});

  final Map<String, dynamic> data;
  final int slot;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(kRadiusXl),
    child: PixelWeatherPanel(
      data: PixelWeatherData.parse(data),
      selected: slot,
      onSelect: (_) {},
      frame: 5,
    ),
  );
}

void main() {
  setUpAll(_loadFonts);

  final List<(String, Map<String, dynamic>, int)> looks =
      <(String, Map<String, dynamic>, int)>[
        ('01_7am_mist', glenOrrin(), 7),
        ('02_9am_sunny', glenOrrin(), 9),
        ('03_noon_sunny', glenOrrin(), 12),
        ('04_3pm_heavy_rain', glenOrrin(), 15),
        ('05_5pm_bright_spells', glenOrrin(), 17),
        ('06_7pm_sunset', glenOrrin(), 19),
        ('07_10pm_clear_night', glenOrrin(), 22),
        ('08_11am_snow', glenOrrin(codes: List<int>.filled(8, 73)), 11),
        ('09_9am_fog', glenOrrin(codes: List<int>.filled(8, 45)), 9),
        ('10_4pm_thunder', glenOrrin(codes: List<int>.filled(8, 95)), 16),
        ('11_2pm_overcast', glenOrrin(codes: List<int>.filled(8, 3)), 14),
        ('12_11am_partly', glenOrrin(codes: List<int>.filled(8, 2)), 11),
        ('13_9pm_dusk', glenOrrin(), 21),
        ('14_1am_rain_night', glenOrrin(codes: List<int>.filled(8, 63)), 1),
      ];

  for (final (String name, Map<String, dynamic> data, int slot) in looks) {
    testWidgets('preview $name', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(600, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(_Selected(data: data, slot: slot)));
      await tester.pump(const Duration(milliseconds: 600));
      await _shoot(tester, name);
    }, skip: !_enabled);
  }

  testWidgets('preview page', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme().copyWith(
          textTheme: _theme().textTheme.apply(fontFamily: 'Inter'),
        ),
        home: RepaintBoundary(
          key: const ValueKey<String>('shot'),
          child: PixelWeatherPage(
            data: PixelWeatherData.parse(glenOrrin()),
            initialSlot: 12,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await _shoot(tester, '20_page');
  }, skip: !_enabled);

  for (final (String size, int hour, int code) in <(String, int, int)>[
    ('full', 13, 2),
    ('half', 21, 0),
  ]) {
    testWidgets('preview dashboard tile $size', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final DashboardDocument doc = DashboardDocument.fromJson(
        <String, dynamic>{
          'version': 1,
          'widgets': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'kiel',
              'type': 'weather',
              'title': 'Kiel',
              'size': size,
              'by': 'Chuk',
              'place': 'Kiel',
              'unit': 'C',
              'current': <String, dynamic>{
                'temp': 8,
                'condition': 'Partly cloudy',
                'code': code,
              },
              'daily': <Map<String, dynamic>>[
                for (int i = 0; i < 7; i++)
                  <String, dynamic>{
                    'date': '2026-11-0${2 + i}',
                    'code': <int>[2, 61, 3, 0, 80, 3, 2][i],
                    'max': 9 + i % 3,
                    'min': 3 + i % 2,
                  },
              ],
            },
          ],
        },
      );
      await tester.pumpWidget(
        _host(
          WeatherTile(
            weather: doc.widgets.first as WeatherWidget,
            now: DateTime(2026, 11, 2, hour, 10),
          ),
          width: size == 'full' ? 420 : 200,
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await _shoot(tester, '30_tile_$size');
    }, skip: !_enabled);
  }
}
