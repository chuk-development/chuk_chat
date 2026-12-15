// lib/core/platform/local_time_zone_io.dart
//
// Native: `TZ`, then `/etc/timezone`, then the `/etc/localtime` link
// (Linux, macOS), then Android's `persist.sys.timezone` property.

import 'dart:io';

import 'package:chuk_chat/core/platform/local_time_zone.dart';

Future<String?> readLocalTimeZone() async {
  final fromEnv = validIanaZone(
    Platform.environment['TZ']?.replaceFirst(':', ''),
  );
  if (fromEnv != null) return fromEnv;
  if (Platform.isLinux || Platform.isMacOS) {
    final file = File('/etc/timezone');
    if (file.existsSync()) {
      final name = validIanaZone(file.readAsStringSync());
      if (name != null) return name;
    }
    final link = Link('/etc/localtime');
    if (link.existsSync()) {
      final name = zoneFromLocaltimePath(link.targetSync());
      if (name != null) return name;
    }
  }
  if (Platform.isAndroid) {
    final result = await Process.run('getprop', ['persist.sys.timezone']);
    if (result.exitCode == 0) return validIanaZone('${result.stdout}');
  }
  return null;
}
