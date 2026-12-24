import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_view.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_model.dart';
import 'package:chuk_chat/features/dashboard/widgets/weather_tile.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

WeatherWidget _weather({String size = 'full', int code = 2}) =>
    DashboardDocument.fromJson(<String, dynamic>{
          'version': 1,
          'widgets': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'kiel',
              'type': 'weather',
              'title': 'Kiel',
              'size': size,
              'by': 'Chuk',
              'place': 'Kiel, Germany',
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
        }).widgets.first
        as WeatherWidget;

Future<void> _pump(WidgetTester tester, Widget child, double width) async {
  tester.view.physicalSize = const Size(600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Center(
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('full tile: pixel scene, temperature, place and the days', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      WeatherTile(weather: _weather(), now: DateTime(2026, 11, 2, 13, 5)),
      420,
    );
    expect(find.byType(PixelScene), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('weather-temp-kiel')))
          .data,
      '8°',
    );
    expect(find.text('Kiel'), findsOneWidget);
    expect(find.text('Partly cloudy'), findsOneWidget);
    // Seven forecast rows.
    expect(find.text('Mon'), findsWidgets);
    expect(find.textContaining('Chuk'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('half tile at night draws without the days', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      WeatherTile(
        weather: _weather(size: 'half', code: 0),
        now: DateTime(2026, 11, 2, 23),
      ),
      190,
    );
    expect(find.byType(PixelScene), findsOneWidget);
    expect(find.text('Mon'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('weatherGlyph keeps its mapping', () {
    expect(weatherGlyph(0), HugeIcons.sun01);
    expect(weatherGlyph(63), HugeIcons.cloudAngledRain);
    expect(weatherGlyph(95), HugeIcons.cloudAngledZap);
  });
}
