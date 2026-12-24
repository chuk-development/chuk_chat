import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';

void main() {
  group('parseStamp', () {
    test('reads HH:MM, date + time and ISO', () {
      expect(parseStamp('07:41')!.hours, closeTo(7.683, 0.01));
      final WeatherStamp a = parseStamp('2026-12-23 14:00')!;
      expect(a.hour, 14);
      expect(a.date, DateTime.utc(2026, 12, 23));
      final WeatherStamp b = parseStamp('2026-12-24T03:30:00+01:00')!;
      expect(b.hours, 3.5);
      expect(b.date, DateTime.utc(2026, 12, 24));
    });

    test('rejects junk without throwing', () {
      expect(parseStamp(null), isNull);
      expect(parseStamp(42), isNull);
      expect(parseStamp('soon'), isNull);
      expect(parseStamp('99:99'), isNull);
      expect(parseStamp(<String>['x']), isNull);
    });
  });

  group('PixelWeatherData.parse', () {
    test('never throws on wrong types', () {
      final List<Map<String, dynamic>> junk = <Map<String, dynamic>>[
        <String, dynamic>{},
        <String, dynamic>{'current': 'x', 'daily': 3, 'hourly': 'y'},
        <String, dynamic>{
          'location': 5,
          'current': <String, dynamic>{
            'temp': 'warm',
            'code': <int>[1],
            'time': 7,
            'sunrise': true,
          },
          'hourly': <Object?>[
            null,
            1,
            <String, dynamic>{'time': null, 'temp': 'x'},
            <String, dynamic>{'time': '13:00', 'temp': '12.5', 'code': '61'},
          ],
          'daily': <Object?>[
            'x',
            <String, dynamic>{'temp_max': 'NaN', 'date': 'tomorrow'},
          ],
        },
      ];
      for (final Map<String, dynamic> j in junk) {
        final PixelWeatherData d = PixelWeatherData.parse(
          j,
          now: DateTime(2026, 12, 23, 9),
        );
        expect(d.slots, hasLength(24));
      }
    });

    test('defaults sunrise and sunset', () {
      final PixelWeatherData d = PixelWeatherData.parse(<String, dynamic>{});
      expect(d.sunrise, kDefaultSunrise);
      expect(d.sunset, kDefaultSunset);
      expect(d.hasSunTimes, isFalse);
    });

    test('takes sun times from current, else from the first day', () {
      final PixelWeatherData a = PixelWeatherData.parse(<String, dynamic>{
        'current': <String, dynamic>{'sunrise': '07:41', 'sunset': '20:02'},
      });
      expect(a.sunset, closeTo(20.033, 0.01));
      expect(a.hasSunTimes, isTrue);
      final PixelWeatherData b = PixelWeatherData.parse(<String, dynamic>{
        'daily': <Map<String, dynamic>>[
          <String, dynamic>{'sunrise': '2026-12-23T08:30', 'sunset': '16:05'},
        ],
      });
      expect(b.sunrise, 8.5);
      expect(b.sunset, closeTo(16.083, 0.01));
    });
  });

  group('slots', () {
    test('start at current.time and interpolate the 3 h steps', () {
      final PixelWeatherData d = PixelWeatherData.parse(<String, dynamic>{
        'current': <String, dynamic>{'temp': 10, 'code': 1, 'time': '14:20'},
        'hourly': <Map<String, dynamic>>[
          <String, dynamic>{'time': '15:00', 'temp': 12, 'code': 3},
          <String, dynamic>{'time': '18:00', 'temp': 9, 'code': 61},
          <String, dynamic>{'time': '21:00', 'temp': 6, 'code': 0},
          <String, dynamic>{'time': '00:00', 'temp': 3, 'code': 0},
        ],
      });
      expect(d.slots.first.hour, 14);
      expect(d.slots.first.temp, 10);
      expect(d.slots.first.code, 1);
      // 18:00 is slot 4, 19:00 is between 9 and 6.
      expect(d.slots[4].hour, 18);
      expect(d.slots[4].temp, closeTo(9, 0.001));
      expect(d.slots[5].temp, closeTo(8, 0.001));
      expect(d.slots[4].code, 61);
      // 00:00 rolls over to the next day: slot 10.
      expect(d.slots[10].hour, 0);
      expect(d.slots[10].temp, closeTo(3, 0.001));
      // Past the last point the value stays flat.
      expect(d.slots[23].temp, closeTo(3, 0.001));
      expect(d.slots[23].hour, 13);
      expect(d.hasBars, isTrue);
    });

    test('dated hourly entries keep their day', () {
      final PixelWeatherData d = PixelWeatherData.parse(<String, dynamic>{
        'hourly': <Map<String, dynamic>>[
          <String, dynamic>{'time': '2026-12-23 21:00', 'temp': 4},
          <String, dynamic>{'time': '2026-12-24 06:00', 'temp': -2},
        ],
      });
      expect(d.slots.first.hour, 21);
      expect(d.slots[9].hour, 6);
      expect(d.slots[9].temp, closeTo(-2, 0.001));
      expect(d.slots[3].temp, closeTo(2, 0.001));
    });

    test('without hourly data the bars follow the daily min and max', () {
      final PixelWeatherData d = PixelWeatherData.parse(<String, dynamic>{
        'current': <String, dynamic>{'time': '03:00', 'code': 2},
        'daily': <Map<String, dynamic>>[
          <String, dynamic>{'temp_min': 2, 'temp_max': 12, 'code': 61},
          <String, dynamic>{'temp_min': 4, 'temp_max': 14, 'code': 0},
        ],
      });
      expect(d.slots.first.temp, closeTo(2, 0.001));
      expect(d.slots[12].hour, 15);
      expect(d.slots[12].temp, closeTo(12, 0.001));
      expect(d.slots.first.code, 2);
      expect(d.slots[5].code, 61);
      // 03:00 + 22 h = 01:00 tomorrow.
      expect(d.slots[22].code, 0);
      expect(d.hasBars, isTrue);
    });

    test('nothing to draw hides the bars', () {
      final PixelWeatherData d = PixelWeatherData.parse(<String, dynamic>{
        'current': <String, dynamic>{'temp': 5},
      }, now: DateTime(2026, 1, 1, 9));
      expect(d.slots.first.hour, 9);
      expect(d.slots.first.temp, 5);
      expect(d.hasBars, isFalse);
    });

    test('the first hourly entry sets the start without current.time', () {
      final PixelWeatherData d = PixelWeatherData.parse(<String, dynamic>{
        'hourly': <Map<String, dynamic>>[
          <String, dynamic>{'time': '2026-12-23T11:00', 'temp': 7},
          <String, dynamic>{'time': '2026-12-23T14:00', 'temp': 10},
        ],
      });
      expect(d.slots.first.hour, 11);
      expect(d.slots[3].temp, closeTo(10, 0.001));
    });
  });

  group('phase and kind', () {
    const double sr = 7 + 41 / 60;
    const double ss = 20 + 2 / 60;

    test('phases of the reference day', () {
      expect(phaseFor(3, sr, ss), DayPhase.night);
      expect(phaseFor(7, sr, ss), DayPhase.dawn);
      expect(phaseFor(9, sr, ss), DayPhase.morning);
      expect(phaseFor(12, sr, ss), DayPhase.midday);
      expect(phaseFor(15, sr, ss), DayPhase.midday);
      expect(phaseFor(16, sr, ss), DayPhase.afternoon);
      expect(phaseFor(17, sr, ss), DayPhase.golden);
      expect(phaseFor(19, sr, ss), DayPhase.sunset);
      expect(phaseFor(21, sr, ss), DayPhase.dusk);
      expect(phaseFor(22, sr, ss), DayPhase.night);
      expect(sunsetHour(ss), 19);
      expect(sunriseHour(sr), 8);
    });

    test('broken sun times fall back to the defaults', () {
      expect(phaseFor(12, 20, 6), DayPhase.midday);
      expect(phaseFor(2, 20, 6), DayPhase.night);
    });

    test('WMO codes map to kinds', () {
      expect(kindForCode(0), WeatherKind.clear);
      expect(kindForCode(2), WeatherKind.partlyCloudy);
      expect(kindForCode(3), WeatherKind.overcast);
      expect(kindForCode(48), WeatherKind.fog);
      expect(kindForCode(53), WeatherKind.drizzle);
      expect(kindForCode(61), WeatherKind.rain);
      expect(kindForCode(65), WeatherKind.heavyRain);
      expect(kindForCode(75), WeatherKind.snow);
      expect(kindForCode(86), WeatherKind.snow);
      expect(kindForCode(96), WeatherKind.thunder);
      expect(kindForCode(-4), WeatherKind.clear);
      expect(kindForCode(1234), WeatherKind.partlyCloudy);
    });

    test('every phase and kind has a full palette', () {
      for (final DayPhase p in DayPhase.values) {
        for (final WeatherKind k in WeatherKind.values) {
          final Mood m = moodFor(p, k);
          expect(m.sky, hasLength(6));
          expect(m.land, hasLength(6));
        }
      }
    });
  });

  test('diurnal curve: low at 3, high at 15', () {
    expect(diurnal(2, 12, 3), closeTo(2, 0.001));
    expect(diurnal(2, 12, 15), closeTo(12, 0.001));
    expect(diurnal(12, 2, 9), closeTo(7, 0.001));
  });
}
