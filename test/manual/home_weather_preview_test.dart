// Preview of the built-in weather widget on the real Home page HTML
// (docs/HOME_HTML.md §9). Opt-in, it only writes files:
//
//   HOME_WEATHER_SHOTS=1 flutter test test/manual/home_weather_preview_test.dart
//
// It writes the pages to _scratch/pixel-weather/home/*.html and shoots them
// with headless Chrome to _scratch/pixel-weather/out/home_*.png.
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_page_html.dart';
import 'package:chuk_chat/features/home/render/home_templates.dart';
import 'package:chuk_chat/features/home/render/home_weather_view.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

const HomeTheme _dark = HomeTheme(
  dark: true,
  bg: '#141312',
  surface: '#201f1d',
  surface2: '#33312e',
  text: '#eae6e1',
  muted: '#a29d96',
  accent: '#a9c0ff',
  onAccent: '#10131c',
  outline: '#45423e',
  good: '#69db7c',
  warn: '#ffc078',
  bad: '#ff8787',
);

HomeWidget _weather(
  String id,
  HomeSize size,
  int hour, {
  String place = 'Kiel, Germany',
  List<int> codes = const <int>[2, 2, 63, 65, 3, 1, 0, 0, 0],
  int temp = 8,
}) => HomeWidget(
  id: id,
  title: place,
  size: size,
  source: kHomeWeatherSource,
  state: <String, dynamic>{
    'location': place,
    'weather_for': place,
    'fetched_at': DateTime.now().toUtc().toIso8601String(),
    'weather': <String, dynamic>{
      'location': place,
      'current': <String, dynamic>{
        'time': '${'$hour'.padLeft(2, '0')}:00',
        'temp': temp,
        'code': codes.first,
        'sunrise': '08:12',
        'sunset': '16:05',
      },
      'hourly': <Map<String, dynamic>>[
        for (int i = 0; i < 9; i++)
          <String, dynamic>{
            'time': '${'${(hour + i * 3) % 24}'.padLeft(2, '0')}:00',
            'temp': temp + const <int>[0, 2, 3, 1, -2, -4, -5, -3, 1][i],
            'code': codes[i],
            'precip_prob': codes[i] > 50 ? 90 : 5,
          },
      ],
    },
  },
);

void main() {
  test(
    'Home weather previews',
    () async {
      final AppLocalizations en = AppLocalizations(const Locale('en'));
      final Directory pages = Directory('_scratch/pixel-weather/home')
        ..createSync(recursive: true);
      final HomeWidget tracker = homeTemplate(
        kind: 'tracker',
        id: 'pushups',
        title: 'Push-ups',
        size: HomeSize.half,
        state: const <String, dynamic>{
          'goal': 100,
          'steps': <int>[10, 25],
          'entries': <Object>[],
        },
      );
      Future<void> shoot(
        String name,
        List<HomeWidget> widgets, {
        int width = 412,
        int height = 760,
        HomeTheme theme = _dark,
        String script = '',
      }) async {
        final Stopwatch clock = Stopwatch()..start();
        final Map<String, Map<String, dynamic>> views =
            <String, Map<String, dynamic>>{
              for (final HomeWidget w in widgets)
                if (w.isWeather)
                  w.id: await buildHomeWeatherView(w, strings: en, h12: true),
            };
        final int ms = clock.elapsedMilliseconds;
        final String page = homeFramePage(
          buildHomePage(
            HomeDocument(widgets: widgets),
            theme: theme,
            device: width < 600 ? 'phone' : 'desktop',
            stateOf: (HomeWidget w) => views[w.id] ?? w.state,
          ),
          libBase: 'http://127.0.0.1:1/lib/',
        );
        final File file = File('${pages.path}/$name.html')
          ..writeAsStringSync(
            script.isEmpty
                ? page
                : page.replaceFirst(
                    '</body>',
                    '<script>$script</script></body>',
                  ),
          );
        // Headless Chrome is at least 500 px wide: the page sits in a frame.
        final File outer = File('${pages.path}/${name}_frame.html')
          ..writeAsStringSync(
            '<body style="margin:0"><iframe src="$name.html" style="border:0;'
            'width:${width}px;height:${height}px"></iframe>',
          );
        final String png = '_scratch/pixel-weather/out/$name.png';
        final ProcessResult r = await Process.run('google-chrome', <String>[
          '--headless=new',
          '--hide-scrollbars',
          '--force-device-scale-factor=2',
          '--virtual-time-budget=2000',
          '--user-data-dir=${pages.absolute.path}/chrome',
          '--window-size=${width < 500 ? 500 : width},$height',
          '--screenshot=${File(png).absolute.path}',
          outer.absolute.uri.toString(),
        ]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
        // ignore: avoid_print
        print('$name: ${ms}ms, page ${file.lengthSync() ~/ 1024} kB');
      }

      await shoot('home_half', <HomeWidget>[
        _weather('weather', HomeSize.half, 10),
        tracker,
        _weather(
          'weather-2',
          HomeSize.half,
          22,
          place: 'Reykjavik',
          temp: -12,
          codes: const <int>[73, 73, 73, 3, 3, 2, 2, 0, 0],
        ),
        _weather(
          'weather-3',
          HomeSize.half,
          14,
          place: 'Llanfairpwllgwyngyll',
          temp: 17,
          codes: const <int>[63, 73, 73, 3, 3, 2, 2, 0, 0],
        ),
      ]);
      await shoot('home_full', <HomeWidget>[
        _weather('weather', HomeSize.full, 10),
        tracker,
      ]);
      await shoot(
        'home_full_scrubbed',
        <HomeWidget>[_weather('weather', HomeSize.full, 10), tracker],
        script:
            "const c=document.querySelector('.hw-chart'),r=c.getBoundingClientRect();"
            "for(const [t,f] of [['pointerdown',.1],['pointermove',.3],['pointermove',.42],['pointerup',.42]])"
            "c.dispatchEvent(new PointerEvent(t,{clientX:r.left+r.width*f,clientY:r.top+20,pointerId:1,bubbles:true}));",
      );
      await shoot(
        'home_desktop',
        <HomeWidget>[
          _weather('weather', HomeSize.full, 15),
          _weather('weather-2', HomeSize.half, 12),
          tracker,
          const HomeWidget(
            id: 'weather-3',
            title: 'Kiel',
            source: kHomeWeatherSource,
            state: <String, dynamic>{'location': 'Kiel'},
          ),
        ],
        width: 1000,
        height: 700,
        theme: HomeTheme.light,
      );
    },
    skip: Platform.environment['HOME_WEATHER_SHOTS'] != '1',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
