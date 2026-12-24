import 'dart:convert';

import 'package:chuk_chat/features/tools/handlers/weather_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('executeWeather (Brave rich callback)', () {
    test('returns error when no location or lat/lon given', () async {
      final result = await executeWeather(
        serverHttpUrl: 'https://api.example.com',
        serverHeaders: const {},
        args: const {},
      );
      expect(result, contains('Error'));
      expect(result, contains('location'));
    });

    test('returns error when server base URL missing', () async {
      final result = await executeWeather(
        serverHttpUrl: null,
        serverHeaders: const {},
        args: const {'location': 'Kiel'},
      );
      expect(result, contains('Not connected to server'));
    });

    test('maps 404 to no-rich-result message', () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/v1/tools/brave/rich');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['query'], contains('Kiel'));
        return http.Response('{"error":"no_rich_result"}', 404);
      });

      final result = await executeWeather(
        serverHttpUrl: 'https://api.example.com',
        serverHeaders: const {},
        args: const {'location': 'Kiel'},
        client: client,
      );
      expect(result, contains('No weather data from Brave'));
    });

    test('formats rich payload fields when available', () async {
      final payload = {
        'vertical': 'weather',
        'query': 'weather Kiel',
        'data': {
          'location': 'Kiel, Germany',
          'current': {
            'temperature': '9 °C',
            'feels_like': '6 °C',
            'condition': 'Partly cloudy',
            'humidity': '72%',
            'wind_speed': '14 km/h',
            'wind_direction': 'W',
            'precipitation': '0 mm',
            'pressure': '1012 hPa',
            'uv_index': '2',
          },
        },
      };

      final client = MockClient((request) async {
        return http.Response(jsonEncode(payload), 200);
      });

      final result = await executeWeather(
        serverHttpUrl: 'https://api.example.com',
        serverHeaders: const {},
        args: const {'location': 'Kiel'},
        client: client,
      );

      expect(result, contains('Weather — Kiel, Germany'));
      expect(result, contains('Condition: Partly cloudy'));
      expect(result, contains('Temperature: 9 °C (feels 6 °C)'));
      expect(result, contains('Humidity: 72%'));
      expect(result, contains('Wind: 14 km/h W'));
    });

    test('formats forecast payload with daily entries', () async {
      final payload = {
        'vertical': 'weather',
        'query': '3 day weather forecast Berlin',
        'data': {
          'location': 'Berlin',
          'current': {'temperature': '12', 'condition': 'Sunny'},
          'forecast': [
            {
              'date': '2026-04-25',
              'condition': 'Sunny',
              'high': '15',
              'low': '5',
              'precip': '0 mm',
            },
            {
              'date': '2026-04-26',
              'condition': 'Rain',
              'high': '13',
              'low': '7',
              'precip': '4 mm',
            },
          ],
        },
      };

      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['query'], contains('3 day weather forecast'));
        return http.Response(jsonEncode(payload), 200);
      });

      final result = await executeWeather(
        serverHttpUrl: 'https://api.example.com',
        serverHeaders: const {},
        args: const {'location': 'Berlin', 'action': 'forecast', 'days': 3},
        client: client,
      );

      expect(result, contains('Weather — Berlin'));
      expect(result, contains('Forecast:'));
      expect(result, contains('2026-04-25'));
      expect(result, contains('Sunny'));
      expect(result, contains('2026-04-26'));
      expect(result, contains('Rain'));
    });

    // The shape Brave really returns (keys taken from the owner's chat cache,
    // 2026-09-23; values made up). The generic reader never matched it, so
    // every call dumped ~16 kB of raw JSON, the same for current, forecast
    // and hourly, and the model called `weather` again and again.
    // 2026-09-23 12:00 UTC; Kiel is UTC+2 in September.
    const noon = 1790164800;
    // 05:12 and 17:20 UTC = 07:12 and 19:20 in Kiel.
    const sunriseShift = -24480;
    const sunsetShift = 19200;

    Map<String, dynamic> braveRichPayload({
      bool sun = false,
      Object? coords = const {'lat': 54.32, 'lon': 10.13},
    }) {
      Map<String, dynamic> day(int ts, int id, String description) => {
        'ts': ts,
        if (sun) 'sunrise': ts + sunriseShift,
        if (sun) 'sunset': ts + sunsetShift,
        'date_i18n': 'Mittwoch, Sept. 23',
        'temperature': {'day': 17.53, 'min': 9.28, 'max': 17.91},
        'feels_like': {'day': 17.4},
        'humidity': 79,
        'wind': {'speed': 4.6, 'deg': 200, 'gust': 8.18},
        'pop': 1.0,
        'rain': 3.4,
        'weather': {'id': id, 'main': 'rain', 'description': description},
      };
      Map<String, dynamic> slot(int ts) => {
        'ts': ts,
        'temperature': {'temp': 14.76, 'feels_like': 14.51},
        'weather': {'id': 501, 'main': 'rain', 'description': 'moderate rain'},
        'wind': {'speed': 4.6, 'deg': 200},
        'pop': 0.35,
        'rain': 3.74,
      };
      return {
        'vertical': 'weather',
        'data': {
          'type': 'rich',
          'results': [
            {
              'type': 'rich',
              'subtype': 'weather',
              'provider': {'name': 'OpenWeatherMap'},
              'weather': {
                'location': {
                  'name': 'Kiel',
                  'country': 'DE',
                  'tzoffset': 7200,
                  'coords': ?coords,
                },
                'current_time_iso': '2026-09-23T20:53:42',
                'current_weather': {
                  'ts': noon,
                  // A numeric string must work as well as a number.
                  if (sun) 'sunrise': '${noon + sunriseShift}',
                  if (sun) 'sunset': noon + sunsetShift,
                  'temp': 15.11,
                  'feels_like': 14.82,
                  'humidity': 82,
                  'uvi': 0.0,
                  'clouds': 38,
                  'wind': {'speed': 2.06, 'deg': 190},
                  'weather': {
                    'id': 802,
                    'main': 'clouds',
                    'description': 'scattered clouds',
                  },
                },
                'daily': [
                  for (var i = 0; i < 8; i++)
                    day(noon + i * 86400, 501, 'moderate rain'),
                ],
                'hours3': [for (var i = 0; i < 40; i++) slot(noon + i * 10800)],
                'alerts': [
                  {
                    'sender': 'Deutscher Wetterdienst',
                    'event': 'Wind gusts',
                    'start_relative_i18n': 'in 5 Stunden',
                    'description': 'long text',
                  },
                ],
              },
            },
          ],
          'response_callback_info': {'callback_key': 'abc'},
        },
      };
    }

    Future<String> runWeather(
      Map<String, dynamic> args, {
      Map<String, dynamic>? payload,
    }) => executeWeather(
      serverHttpUrl: 'https://api.example.com',
      serverHeaders: const {},
      args: args,
      client: MockClient(
        (request) async =>
            http.Response(jsonEncode(payload ?? braveRichPayload()), 200),
      ),
    );

    test('reads the real Brave rich payload instead of dumping it', () async {
      final result = await runWeather(const {
        'location': 'Kiel',
        'action': 'current',
      });

      expect(result, isNot(contains('Raw payload')));
      expect(result, contains('Weather — Kiel, DE'));
      expect(result, contains(kWeatherCompleteNote));
      expect(result, contains('Local time: 2026-09-23 20:53'));
      expect(result, contains('scattered clouds (WMO 2)'));
      expect(result, contains('15.1 °C (feels 14.8 °C)'));
      expect(result, contains('humidity 82%'));
      expect(result, contains('wind 7 km/h S'));
      expect(result, contains('Wind gusts (Deutscher Wetterdienst)'));
      // Local ISO dates, precipitation probability and WMO codes: the fields
      // the weather card asks for.
      expect(result, contains('- 2026-09-23: moderate rain (WMO 63)'));
      expect(result, contains('max 17.9 / min 9.3 °C'));
      expect(result, contains('precip prob 100%'));
      expect(result, contains('- 2026-09-23 14:00: 14.8 °C'));
      expect(result, contains('precip prob 35%'));
      // A short result, not the 16 kB dump.
      expect(result.length, lessThan(3000));
    });

    test('action, days and hours now change the result', () async {
      final current = await runWeather(const {'location': 'Kiel'});
      final forecast = await runWeather(const {
        'location': 'Kiel',
        'action': 'forecast',
        'days': 7,
      });
      final hourly = await runWeather(const {
        'location': 'Kiel',
        'action': 'hourly',
        'hours': 48,
      });

      int dailyLines(String s) => RegExp(
        r'^- \d{4}-\d{2}-\d{2}: ',
        multiLine: true,
      ).allMatches(s).length;
      int hourlyLines(String s) => RegExp(
        r'^- \d{4}-\d{2}-\d{2} \d{2}:\d{2}: ',
        multiLine: true,
      ).allMatches(s).length;

      expect(dailyLines(current), 3);
      expect(dailyLines(forecast), 7);
      expect(hourlyLines(current), 8);
      expect(hourlyLines(hourly), 16);
    });

    test('prints Brave sunrise and sunset in local time', () async {
      final result = await runWeather(const {
        'location': 'Kiel',
      }, payload: braveRichPayload(sun: true));

      expect(result, contains('Sun today: sunrise 07:12 · sunset 19:20'));
      expect(
        result,
        contains(
          RegExp(
            r'^- 2026-09-24: .*· sunrise 07:12 · sunset 19:20$',
            multiLine: true,
          ),
        ),
      );
      // "Local time" stays: the card reads the current hour from it.
      expect(result, contains('Local time: 2026-09-23 20:53'));
    });

    test('fetchWeatherCard gives the same data as a card map', () async {
      Future<Map<String, dynamic>?> fetch(http.Response answer) =>
          fetchWeatherCard(
            serverHttpUrl: 'https://api.example.com',
            serverHeaders: const {'Authorization': 'Bearer t'},
            location: 'Kiel, Germany',
            client: MockClient((request) async {
              expect(request.headers['Authorization'], 'Bearer t');
              expect(
                jsonDecode(request.body)['query'],
                'weather Kiel, Germany',
              );
              return answer;
            }),
          );

      final card = (await fetch(
        http.Response(jsonEncode(braveRichPayload(sun: true)), 200),
      ))!;
      expect(card['location'], 'Kiel');
      final current = card['current'] as Map;
      expect(current['time'], '20:53');
      expect(current['temp'], 15.1);
      expect(current['code'], 2);
      expect(current['humidity'], 82);
      expect(current['wind_speed'], 7);
      expect(current['wind_dir'], 'S');
      expect(current['sunrise'], '07:12');
      expect(current['sunset'], '19:20');
      expect(current.containsKey('condition'), isFalse);
      final daily = card['daily'] as List;
      expect(daily, hasLength(7));
      expect(daily.first, containsPair('date', '2026-09-23'));
      expect(daily.first, containsPair('temp_max', 17.9));
      expect(daily.first, containsPair('precip_prob', 100));
      final hourly = card['hourly'] as List;
      expect(hourly, hasLength(10));
      expect(hourly.first, {
        'time': '2026-09-23 14:00',
        'code': isA<int>(),
        'temp': 14.8,
        'precip_prob': 35,
      });

      // Computed sun times, as in the text output.
      final computed = (await fetch(
        http.Response(jsonEncode(braveRichPayload()), 200),
      ))!;
      expect((computed['current'] as Map)['sunrise'], '07:07');

      expect(await fetch(http.Response('nope', 500)), isNull);
      expect(await fetch(http.Response('{"data":{}}', 200)), isNull);
    });

    test('computes sun times from coordinates when Brave has none', () async {
      final result = await runWeather(const {'location': 'Kiel'});

      // Kiel (54.32 N, 10.13 E), 2026-09-23: 07:07 and 19:16 CEST. Each
      // following day sunrise is later and sunset earlier.
      expect(result, contains('Sun today: sunrise 07:07 · sunset 19:16'));
      expect(
        result,
        contains(
          RegExp(
            r'^- 2026-09-25: .*· sunrise 07:10 · sunset 19:11$',
            multiLine: true,
          ),
        ),
      );
    });

    test('accepts coordinates as a [lat, lon] list', () async {
      final result = await runWeather(const {
        'location': 'Kiel',
      }, payload: braveRichPayload(coords: [54.32, 10.13]));
      expect(result, contains('Sun today: sunrise 07:07 · sunset 19:16'));
    });

    test('prints no sun times without Brave data or coordinates', () async {
      final payload = braveRichPayload(coords: null);
      final weather =
          ((payload['data'] as Map)['results'] as List).first['weather']
              as Map<String, dynamic>;
      // Values that are not unix seconds are ignored.
      (weather['current_weather'] as Map)['sunrise'] = '07:12';
      (weather['current_weather'] as Map)['sunset'] = {'ts': 1};

      final result = await runWeather(const {
        'location': 'Kiel',
      }, payload: payload);
      expect(result, isNot(contains('Sun today')));
      expect(result, isNot(contains('sunrise')));
      expect(result, isNot(contains('sunset')));
    });

    group('sunTimesUtc (NOAA)', () {
      void expectNear(DateTime actual, DateTime expected) {
        expect(
          actual.difference(expected).inSeconds.abs(),
          lessThanOrEqualTo(120),
          reason: '$actual vs $expected',
        );
      }

      test('Berlin, winter solstice', () {
        // 08:15 and 15:54 CET.
        final sun = sunTimesUtc(DateTime.utc(2026, 12, 21), 52.52, 13.405)!;
        expectNear(sun.sunrise, DateTime.utc(2026, 12, 21, 7, 15));
        expectNear(sun.sunset, DateTime.utc(2026, 12, 21, 14, 54));
      });

      test('London, summer solstice', () {
        // 04:43 and 21:21 BST.
        final sun = sunTimesUtc(DateTime.utc(2026, 6, 21), 51.5074, -0.1278)!;
        expectNear(sun.sunrise, DateTime.utc(2026, 6, 21, 3, 43));
        expectNear(sun.sunset, DateTime.utc(2026, 6, 21, 20, 21));
      });

      test('Sydney: local sunrise falls on the previous UTC day', () {
        // 05:41 and 20:05 AEDT (UTC+11).
        final sun = sunTimesUtc(
          DateTime.utc(2026, 12, 21),
          -33.8688,
          151.2093,
        )!;
        expectNear(sun.sunrise, DateTime.utc(2026, 12, 20, 18, 41));
        expectNear(sun.sunset, DateTime.utc(2026, 12, 21, 9, 5));
      });

      test('polar night and polar day give null', () {
        expect(sunTimesUtc(DateTime.utc(2026, 12, 21), 69.65, 18.96), isNull);
        expect(sunTimesUtc(DateTime.utc(2026, 6, 21), 69.65, 18.96), isNull);
      });
    });

    test('maps OpenWeatherMap ids to WMO codes', () {
      expect(owmToWmoCode(800), 0);
      expect(owmToWmoCode(801), 1);
      expect(owmToWmoCode(802), 2);
      expect(owmToWmoCode(804), 3);
      expect(owmToWmoCode(500), 61);
      expect(owmToWmoCode(501), 63);
      expect(owmToWmoCode(502), 65);
      expect(owmToWmoCode(521), 81);
      expect(owmToWmoCode(601), 73);
      expect(owmToWmoCode(741), 45);
      expect(owmToWmoCode(211), 95);
      expect(owmToWmoCode(300), 51);
    });

    test('gives an eight-point compass direction', () {
      expect(compassPoint(0), 'N');
      expect(compassPoint(190), 'S');
      expect(compassPoint(225), 'SW');
      expect(compassPoint(200), 'S');
      expect(compassPoint(350), 'N');
      expect(compassPoint(90), 'E');
      expect(compassPoint(315), 'NW');
    });

    test('forwards server auth headers', () async {
      String? capturedAuth;
      final client = MockClient((request) async {
        capturedAuth = request.headers['Authorization'];
        return http.Response('{"vertical":"weather","data":{}}', 200);
      });

      await executeWeather(
        serverHttpUrl: 'https://api.example.com',
        serverHeaders: const {'Authorization': 'Bearer xyz'},
        args: const {'location': 'Kiel'},
        client: client,
      );

      expect(capturedAuth, 'Bearer xyz');
    });
  });
}
