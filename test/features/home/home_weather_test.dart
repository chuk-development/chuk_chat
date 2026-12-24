import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_page.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_page_html.dart';
import 'package:chuk_chat/features/home/render/home_weather_view.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';
import 'package:chuk_chat/features/home/services/home_weather.dart';
import 'package:chuk_chat/features/home/widgets/home_page.dart';
import 'package:chuk_chat/features/tools/handlers/home_tools.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

/// docs/HOME_HTML.md §9: the built-in weather widget.
void main() {
  final List<int> key = List<int>.generate(32, (i) => i);
  late HomeController c;
  late DateTime now;
  late List<String> calls;
  Map<String, dynamic>? answer;

  Map<String, dynamic> card({num temp = 8}) => {
    'location': 'Kiel',
    'current': {
      'time': '14:30',
      'temp': temp,
      'code': 61,
      'sunrise': '08:12',
      'sunset': '16:05',
    },
    'hourly': [
      for (int i = 0; i < 9; i++)
        {'time': '${(15 + i * 3) % 24}:00', 'temp': 5 + i, 'code': 3},
    ],
  };

  HomeWeatherRefresher refresher() => HomeWeatherRefresher(
    c,
    clock: () => now,
    fetch: (String place) async {
      calls.add(place);
      return answer;
    },
  );

  HomeController make() {
    final Map<String, String> kv = {};
    return HomeController(
      remote: MemoryHomeRemote(),
      cipher: HomeCipher(
        seal: (j) => sealChatPayload(json: j, keyBytes: key, keyVersion: 1),
        open: (s) => openEnvelopeText(s, key),
        ready: () async => true,
      ),
      userId: () => 'u1',
      readKv: (k) async => kv[k],
      writeKv: (k, v) async => kv[k] = v,
      flushDelay: Duration.zero,
    );
  }

  setUp(() {
    now = DateTime.utc(2026, 12, 24, 13, 30);
    calls = [];
    answer = card();
    c = make();
  });

  Future<(String, bool)> update(Map<String, dynamic> op) =>
      executeHomeUpdate({'op': 'set_widget', ...op}, controller: c);

  Future<void> addKiel({String size = 'half'}) async {
    final (String out, bool err) = await update({
      'id': 'weather',
      'builtin': 'weather',
      'location': 'Kiel, Germany',
      'size': size,
    });
    expect(err, isFalse, reason: out);
  }

  HomeWidget weather() => c.document.widget('weather')!;

  group('home_update', () {
    test('adds it with a place only; no markup is stored', () async {
      await addKiel();
      expect(weather().isWeather, isTrue);
      expect(weather().title, 'Kiel, Germany');
      expect(weather().state, {'location': 'Kiel, Germany'});
      expect(weather().html + weather().css + weather().js, isEmpty);
      // It survives the stored JSON.
      final HomeDocument back = HomeDocument.decode(c.document.encode());
      expect(back.widget('weather')!.isWeather, isTrue);
    });

    test('refuses no place, own markup and an unknown built-in', () async {
      var (String out, bool err) = await update({
        'id': 'weather',
        'builtin': 'weather',
      });
      expect(err, isTrue);
      expect(out, contains('location'));
      (out, err) = await update({
        'id': 'weather',
        'builtin': 'weather',
        'location': 'Kiel',
        'html': '<b>8</b>',
      });
      expect(err, isTrue);
      expect(out, contains('html'));
      (out, err) = await update({'id': 'x', 'builtin': 'stocks'});
      expect(err, isTrue);
      expect(c.document.widgets, isEmpty);
    });

    test('a new place drops the weather of the old one', () async {
      await addKiel();
      await refresher().refresh();
      expect(homeWeatherData(weather().state), isNotNull);
      await update({'id': 'weather', 'size': 'full'});
      expect(weather().size, HomeSize.full);
      expect(homeWeatherData(weather().state), isNotNull);
      await update({'id': 'weather', 'location': 'Oslo'});
      expect(homeWeatherData(weather().state), isNull);
      expect(homeWeatherIsStale(weather().state, now), isTrue);
    });
  });

  group('fresh data', () {
    test('stale from 60 minutes on, or without data', () {
      Map<String, dynamic> at(Duration age) => {
        'location': 'Kiel',
        'weather_for': 'Kiel',
        'weather': card(),
        'fetched_at': now.subtract(age).toIso8601String(),
      };
      expect(homeWeatherIsStale(at(const Duration(minutes: 59)), now), isFalse);
      expect(homeWeatherIsStale(at(const Duration(minutes: 60)), now), isTrue);
      // A device with a wrong clock wrote a time far ahead.
      expect(homeWeatherIsStale(at(const Duration(days: -2)), now), isTrue);
      expect(homeWeatherIsStale({'location': 'Kiel'}, now), isTrue);
      expect(homeWeatherIsStale({}, now), isFalse);
    });

    test('loads once, stores in place, then rests for an hour', () async {
      await addKiel();
      final int version = c.version;
      final HomeWeatherRefresher r = refresher();
      await r.refresh(opening: true);
      await r.refresh(opening: true);
      expect(calls, ['Kiel, Germany']);
      expect(weather().state['weather'], card());
      await c.flush();
      expect(c.version, version, reason: 'no new version for weather');
      expect(
        utf8.encode(jsonEncode(weather().state)).length,
        lessThan(kHomeMaxWidgetState),
      );

      now = now.add(const Duration(minutes: 61));
      answer = card(temp: 3);
      await r.refresh();
      expect(calls, hasLength(2));
      expect((weather().state['weather'] as Map)['current']['temp'], 3);
    });

    test('a failure keeps the old data; one try per opening or hour', () async {
      await addKiel();
      final HomeWeatherRefresher r = refresher();
      await r.refresh();
      now = now.add(const Duration(hours: 2));
      answer = null;
      await r.refresh();
      for (int i = 0; i < 5; i++) {
        await r.refresh();
      }
      expect(calls, hasLength(2));
      expect(homeWeatherData(weather().state), card());
      await r.refresh(opening: true);
      expect(calls, hasLength(3));
      now = now.add(const Duration(minutes: 60));
      await r.refresh();
      expect(calls, hasLength(4));
    });

    testWidgets('opening Home loads the weather, once', (tester) async {
      // The controller lives in the test's fake zone.
      c = make();
      bool added = false;
      update({
        'id': 'weather',
        'builtin': 'weather',
        'location': 'Kiel, Germany',
      }).then((_) => added = true);
      for (int i = 0; i < 50 && !added; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(added, isTrue);
      answer = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(
              controller: c,
              followHost: false,
              weather: refresher(),
            ),
          ),
        ),
      );
      for (int i = 0; i < 50 && calls.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(calls, ['Kiel, Germany']);
      await tester.pump(const Duration(minutes: 31));
      expect(calls, hasLength(1), reason: 'no retry loop');
    });
  });

  test('addWeatherToHome: once per place, free id', () async {
    await update({'id': 'weather', 'title': 'My own', 'html': '<b></b>'});
    final HomeWeatherRefresher r = refresher();
    expect(
      await addWeatherToHome('Kiel, Germany', controller: c, refresher: r),
      isTrue,
    );
    expect(
      await addWeatherToHome('kiel, germany', controller: c, refresher: r),
      isFalse,
    );
    expect(c.document.widgets.map((w) => w.id), ['weather', 'weather-2']);
    expect(c.document.widget('weather-2')!.size, HomeSize.full);
    await pumpEventQueue();
    expect(calls, ['Kiel, Germany']);
  });

  testWidgets('the weather page has the button, and says a failure', (
    tester,
  ) async {
    final List<String> added = [];
    Object? failure;
    Future<void> show(Future<bool> Function(String)? add) => tester.pumpWidget(
      MaterialApp(
        home: PixelWeatherPage(
          key: UniqueKey(),
          data: PixelWeatherData.parse(card()),
          addToHome: add,
        ),
      ),
    );
    final Finder button = find.byKey(
      const ValueKey<String>('pixel-weather-add-home'),
    );
    await show((String place) async {
      if (failure != null) throw failure;
      added.add(place);
      return true;
    });
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(added, ['Kiel']);
    expect(find.text('The weather is on Home.'), findsOneWidget);
    failure = const HomeRemoteError('The server is not reachable.');
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(
      find.textContaining('The weather was not added to Home.'),
      findsOneWidget,
    );
    await show(null);
    expect(button, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  group('the page', () {
    final AppLocalizations en = AppLocalizations(const Locale('en'));

    HomeWidget stored(HomeSize size) => HomeWidget(
      id: 'weather',
      title: 'Kiel',
      size: size,
      source: kHomeWeatherSource,
      state: {
        'location': 'Kiel, Germany',
        'weather_for': 'Kiel, Germany',
        'weather': card(),
        'fetched_at': '2026-12-24T13:30:00Z',
      },
    );

    testWidgets('24 hours with pictures; half has no chart', (tester) async {
      await tester.runAsync(() async {
        final Map<String, dynamic> full = await buildHomeWeatherView(
          stored(HomeSize.full),
          strings: en,
          h12: true,
        );
        expect(full['place'], 'Kiel');
        expect(full['bars'], isTrue);
        expect(full['rows'], 165);
        final List<Map<String, dynamic>> slots =
            full['slots'] as List<Map<String, dynamic>>;
        expect(slots, hasLength(24));
        expect(slots.first['temp'], '8°');
        expect(slots.first['condition'], 'Rain');
        expect(slots[1]['hour'], '3 pm');
        for (final Map<String, dynamic> s in slots) {
          expect(s['pic'], startsWith('data:image/png;base64,'));
          expect(s['temp_pic'], startsWith('data:image/png;base64,'));
        }
        // 14:30 at the place: slot 0 began half an hour before the load.
        expect(
          full['base'],
          DateTime.utc(2026, 12, 24, 13).millisecondsSinceEpoch,
        );
        // The page drops a message over 600000 characters.
        expect(jsonEncode(full).length, lessThan(500000));

        final Map<String, dynamic> half = await buildHomeWeatherView(
          stored(HomeSize.half),
          strings: en,
          h12: true,
          onlySlot: 0,
        );
        expect(half['bars'], isFalse);
        expect(half['rows'], 126);
        final List<Map<String, dynamic>> first =
            half['slots'] as List<Map<String, dynamic>>;
        expect(first.where((s) => s.containsKey('pic')), hasLength(1));
      });
    });

    test('the current hour moves on with the clock', () {
      final Map<String, dynamic> state = stored(HomeSize.full).state;
      int slot(int minutes) => homeWeatherNowSlot(
        state,
        DateTime.utc(2026, 12, 24, 13, 30).add(Duration(minutes: minutes)),
      );
      expect(slot(0), 0);
      expect(slot(29), 0);
      expect(slot(31), 1);
      expect(slot(60 * 48), 23);
    });

    test('built-in markup and script; the view instead of the state', () {
      final HomeWidget w = stored(HomeSize.half);
      final String page = buildHomePage(
        HomeDocument(widgets: [w]),
        theme: HomeTheme.light,
        device: 'phone',
        stateOf: (w) => homeWeatherPlaceholder(w, en),
      );
      expect(page, contains('data-builtin="weather"'));
      expect(page, contains('class="hw-chart"'));
      expect(page, contains('image-rendering:pixelated'));
      expect(page, contains('chuk._run("weather",function(w){'));
      expect(page, contains('No weather data yet'));
      expect(page, isNot(contains('fetched_at')));
      expect(
        buildHomePage(
          HomeDocument.empty,
          theme: HomeTheme.light,
          device: 'phone',
        ),
        isNot(contains('hw-stage')),
      );
    });
  });
}
