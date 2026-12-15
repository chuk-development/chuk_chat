// lib/core/platform/local_time_zone.dart
//
// The device's IANA time zone (`Europe/Berlin`), sent with each chat
// request in `x_chuk` (idea #99 of
// docs/research/DEEPSEEK_HARNESS_DIFF_2026-12.md). The server and an Agents
// host often run in UTC; the phone knows the real zone, so "tomorrow at 9"
// means the user's 9. Best effort: null when the platform does not say. The
// offset ([localUtcOffsetMinutes]) is always known.

import 'package:chuk_chat/core/platform/local_time_zone_stub.dart'
    if (dart.library.io) 'package:chuk_chat/core/platform/local_time_zone_io.dart'
    as impl;

String? _cached;
var _resolved = false;

/// The device's IANA zone, or null when it cannot be read. Read once.
Future<String?> localTimeZoneName() async {
  if (_resolved) return _cached;
  try {
    _cached = await impl.readLocalTimeZone();
  } catch (_) {
    _cached = null;
  }
  _resolved = true;
  return _cached;
}

/// The zone read by an earlier [localTimeZoneName] call, without waiting.
String? get cachedLocalTimeZoneName => _cached;

/// The device's offset from UTC now, in minutes.
int localUtcOffsetMinutes([DateTime? now]) =>
    (now ?? DateTime.now()).timeZoneOffset.inMinutes;

final RegExp _ianaName = RegExp(
  r'^[A-Za-z][A-Za-z0-9_+\-]*(/[A-Za-z0-9_+\-]+){0,2}$',
);

/// [raw] when it looks like an IANA zone name, else null.
String? validIanaZone(String? raw) {
  final name = raw?.trim() ?? '';
  if (name.isEmpty || name.length > 64) return null;
  return _ianaName.hasMatch(name) ? name : null;
}

/// The zone name in a `/etc/localtime` link target
/// (`/usr/share/zoneinfo/Europe/Berlin` gives `Europe/Berlin`).
String? zoneFromLocaltimePath(String target) {
  const marker = 'zoneinfo/';
  final at = target.indexOf(marker);
  if (at < 0) return null;
  var name = target.substring(at + marker.length);
  // Some systems link into the posix/ or right/ copies.
  for (final prefix in const ['posix/', 'right/']) {
    if (name.startsWith(prefix)) name = name.substring(prefix.length);
  }
  return validIanaZone(name);
}

void debugResetLocalTimeZone() {
  _cached = null;
  _resolved = false;
}
