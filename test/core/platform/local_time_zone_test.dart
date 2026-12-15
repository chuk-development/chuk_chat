import 'package:chuk_chat/core/platform/local_time_zone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('zone from the /etc/localtime link', () {
    expect(
      zoneFromLocaltimePath('/usr/share/zoneinfo/Europe/Berlin'),
      'Europe/Berlin',
    );
    expect(
      zoneFromLocaltimePath('../usr/share/zoneinfo/posix/America/New_York'),
      'America/New_York',
    );
    expect(zoneFromLocaltimePath('/etc/foo'), isNull);
  });

  test('only zone-shaped names pass', () {
    expect(validIanaZone(' UTC\n'), 'UTC');
    expect(
      validIanaZone('America/Argentina/Buenos_Aires'),
      'America/Argentina/Buenos_Aires',
    );
    expect(validIanaZone('../etc/passwd'), isNull);
    expect(validIanaZone(''), isNull);
  });

  test('offset in minutes', () {
    expect(localUtcOffsetMinutes(DateTime.utc(2026)), 0);
  });
}
