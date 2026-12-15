import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/core/database/supabase_service.dart';

/// Sending a GET from this device discloses its address to the site. Keep
/// consent local to the signed-in account. Models cannot change this setting.
abstract final class DeviceCrawlSetting {
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.linux);

  static String? get _account => SupabaseService.isInitialized
      ? SupabaseService.auth.currentUser?.id
      : null;

  static Future<bool> read() async {
    if (!supported) return false;
    final id = _account;
    if (id == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return id == _account && (prefs.getBool('device_crawl_$id') ?? false);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setEnabled(bool value) async {
    final id = _account;
    if (!supported || id == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return id == _account && await prefs.setBool('device_crawl_$id', value);
    } catch (_) {
      return false;
    }
  }
}
