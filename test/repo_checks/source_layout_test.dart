import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Dart sources live in the app, core, shared UI, features or l10n', () {
    const roots = {'app', 'core', 'features', 'shared', 'l10n'};
    final misplaced = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/').substring(4);
      if (path == 'main.dart') continue;
      final parts = path.split('/');
      if (!roots.contains(parts.first) ||
          (parts.first == 'features' && parts.length < 3)) {
        misplaced.add(path);
      }
    }
    expect(misplaced, isEmpty, reason: 'Choose the owner in docs/FILE_MAP.md');
  });
}
