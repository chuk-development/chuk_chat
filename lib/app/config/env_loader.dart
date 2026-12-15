// lib/app/config/env_loader.dart
// Runtime .env file loader for desktop platforms
//
// This allows running `flutter run` directly without --dart-define flags
// during local development. The .env file is read from the workspace root.

import 'package:chuk_chat/core/platform/io_helper.dart';

import 'package:flutter/foundation.dart';

/// Loads environment variables from .env file at runtime.
/// Only works on desktop platforms (Linux, macOS, Windows).
class EnvLoader {
  static final Map<String, String> _values = {};
  static bool _loaded = false;

  /// Load .env file from the current directory or workspace root.
  /// Safe to call multiple times - only loads once.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;

    // Only attempt file loading on desktop platforms
    if (!_isDesktop) {
      if (kDebugMode) {
        debugPrint(
          'EnvLoader: Not a desktop platform, skipping .env file loading',
        );
      }
      return;
    }

    try {
      // Try multiple possible locations for the .env file
      final possiblePaths = [
        '.env', // Current directory (when running from workspace root)
        '../../../.env', // When running from build directory
        '${Platform.environment['HOME']}/git/chuk_chat/.env', // Absolute fallback
      ];

      File? envFile;
      for (final path in possiblePaths) {
        final file = File(path);
        if (await file.exists()) {
          envFile = file;
          if (kDebugMode) {
            debugPrint('EnvLoader: Found .env at: $path');
          }
          break;
        }
      }

      if (envFile == null) {
        if (kDebugMode) {
          debugPrint(
            'EnvLoader: No .env file found, using compile-time values',
          );
        }
        return;
      }

      final contents = await envFile.readAsString();
      _parseEnvFile(contents);
      if (kDebugMode) {
        debugPrint('EnvLoader: Loaded ${_values.length} environment variables');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('EnvLoader: Failed to load .env file: $e');
      }
    }
  }

  /// Synchronous version for cases where async is not possible.
  /// Call load() first if you need guaranteed loading.
  static void loadSync() {
    if (_loaded) return;
    _loaded = true;

    if (!_isDesktop) return;

    try {
      final possiblePaths = [
        '.env',
        '../../../.env',
        '${Platform.environment['HOME']}/git/chuk_chat/.env',
      ];

      File? envFile;
      for (final path in possiblePaths) {
        final file = File(path);
        if (file.existsSync()) {
          envFile = file;
          if (kDebugMode) {
            debugPrint('EnvLoader: Found .env at: $path');
          }
          break;
        }
      }

      if (envFile == null) {
        if (kDebugMode) {
          debugPrint(
            'EnvLoader: No .env file found, using compile-time values',
          );
        }
        return;
      }

      final contents = envFile.readAsStringSync();
      _parseEnvFile(contents);
      if (kDebugMode) {
        debugPrint('EnvLoader: Loaded ${_values.length} environment variables');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('EnvLoader: Failed to load .env file: $e');
      }
    }
  }

  /// Marks the loader as done without reading any file.
  ///
  /// The test harness calls this once (`test/flutter_test_config.dart`). The
  /// loader otherwise reads the developer's `.env` (also the fallback under
  /// `~/git/chuk_chat`), so a local `flutter test` sees configured Supabase
  /// credentials while CI, which has no `.env`, does not. The two then render
  /// different screens (the login page shows the "not configured" notice only
  /// on CI). With this call every run sees the CI state.
  @visibleForTesting
  static void skipFileForTests() {
    _values.clear();
    _loaded = true;
  }

  static void _parseEnvFile(String contents) {
    final lines = contents.split('\n');
    for (final line in lines) {
      final trimmed = line.trim();

      // Skip empty lines and comments
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

      final equalsIndex = trimmed.indexOf('=');
      if (equalsIndex == -1) continue;

      final key = trimmed.substring(0, equalsIndex).trim();
      var value = trimmed.substring(equalsIndex + 1).trim();

      // Remove quotes if present
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        value = value.substring(1, value.length - 1);
      }

      _values[key] = value;
    }
  }

  /// Get a value from the .env file, or null if not found.
  static String? get(String key) => _values[key];

  /// Check if a key exists in the loaded .env file.
  static bool has(String key) => _values.containsKey(key);

  static bool get _isDesktop {
    if (kIsWeb) return false;
    return Platform.isLinux || Platform.isMacOS || Platform.isWindows;
  }
}
