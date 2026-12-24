import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_page.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/weather_widget.dart';

Map<String, dynamic> _sample() => <String, dynamic>{
  'location': 'Glen Orrin, Scotland',
  'current': <String, dynamic>{
    'temp': 6,
    'feels_like': 4,
    'code': 0,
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
    for (final (int h, int t, int c) in const <(int, int, int)>[
      (0, 6, 0),
      (3, 5, 0),
      (6, 6, 0),
      (9, 10, 0),
      (12, 17, 0),
      (15, 14, 65),
      (18, 12, 1),
      (21, 8, 0),
    ])
      <String, dynamic>{
        'time': '${h.toString().padLeft(2, '0')}:00',
        'temp': t,
        'code': c,
        'precip_prob': c > 50 ? 90 : 0,
      },
  ],
  'daily': <Map<String, dynamic>>[
    for (int i = 0; i < 5; i++)
      <String, dynamic>{
        'date': '2026-12-${23 + i}',
        'code': <int>[65, 2, 0, 3, 73][i],
        'temp_max': 12 + i,
        'temp_min': 3 + i,
        'precip_prob': <int>[90, 10, 0, 20, 60][i],
      },
  ],
};

Future<void> _pump(WidgetTester tester, Map<String, dynamic> data) async {
  tester.view.physicalSize = const Size(500, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: WeatherBlockWidget(data: data)),
      ),
    ),
  );
  await tester.pump();
}

String _condition(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey<String>('pixel-weather-condition')))
    .data!;

String _temp(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey<String>('pixel-weather-temp')))
    .data!;

void main() {
  testWidgets('shows place, temperature and the scrubber', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _sample());
    expect(find.text('Glen Orrin'), findsOneWidget);
    expect(_temp(tester), '6°');
    expect(_condition(tester), 'Clear night');
    expect(find.text('Now'), findsOneWidget);
    expect(find.text('Noon'), findsOneWidget);
    expect(find.text('6 am'), findsOneWidget);
    final Size card = tester.getSize(find.byType(WeatherBlockWidget));
    expect(card.width, lessThanOrEqualTo(500));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dragging along the bars changes hour, look and temperature', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _sample());
    final Finder bars = find.byKey(
      const ValueKey<String>('pixel-weather-scrubber'),
    );
    final Rect r = tester.getRect(bars);
    final double u = r.width / 160;
    // Drag from 12 am to noon.
    final TestGesture g = await tester.startGesture(
      Offset(r.left + 13.5 * u, r.top + 20 * u),
    );
    for (int i = 1; i <= 12; i++) {
      await g.moveTo(Offset(r.left + (13.5 + i * 5.75) * u, r.top + 20 * u));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    expect(_temp(tester), '17°');
    expect(_condition(tester), 'Sunny');
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pixel-weather-hour')),
          )
          .data,
      'Noon',
    );

    // Tap 3 pm: heavy rain.
    await tester.tapAt(Offset(r.left + (13.5 + 15 * 5.75) * u, r.top + 20 * u));
    await tester.pump(const Duration(milliseconds: 600));
    expect(_condition(tester), 'Heavy rain');

    // Tap 7 pm: the sunset line.
    await tester.tapAt(Offset(r.left + (13.5 + 19 * 5.75) * u, r.top + 20 * u));
    await tester.pump(const Duration(milliseconds: 600));
    expect(_condition(tester), 'Sunset 8:02 pm');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping the scene opens the page with details and days', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _sample());
    await tester.tap(find.byKey(const ValueKey<String>('pixel-weather-open')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PixelWeatherPage), findsOneWidget);
    expect(find.text('Feels like'), findsOneWidget);
    expect(find.text('Humidity'), findsOneWidget);
    expect(find.text('12 km/h SW'), findsOneWidget);
    expect(find.text('Sunset'), findsOneWidget);
    expect(find.text('8:02 pm'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('survives an empty and a broken block', (
    WidgetTester tester,
  ) async {
    await _pump(tester, <String, dynamic>{});
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('pixel-weather-scrubber')),
      findsNothing,
    );
    await _pump(tester, <String, dynamic>{
      'location': 3,
      'current': <String, dynamic>{'temp': 'x', 'code': 95},
      'hourly': 'nope',
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('German locale prints 24 h labels', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(alwaysUse24HourFormat: true),
          child: Scaffold(
            body: SingleChildScrollView(
              child: WeatherBlockWidget(data: _sample()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('06:00'), findsOneWidget);
    expect(find.text('18:00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
