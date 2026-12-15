// CHAT-294: on Linux without FEATURE_LINUX_KEYRING the secure key/value
// store must not touch the keyring (libsecret blocks the GTK thread), and
// must carry an old keyring value over once.
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  const FlutterSecureKeyValueStore store = FlutterSecureKeyValueStore();

  test('Linux uses the prefs backend', () {
    expect(FlutterSecureKeyValueStore.usesPrefsBackend, isTrue);
  });

  test('write and read go to prefs, not the keyring', () async {
    await store.write('k', 'v');
    expect(await store.read('k'), 'v');
    expect(await const FlutterSecureStorage().read(key: 'k'), isNull);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('secure_kv.k'), 'v');
  });

  test('an old keyring value is copied once', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{'k': 'old'});
    expect(await store.read('k'), 'old');
    // Gone from the keyring now: the copy in prefs still answers.
    await const FlutterSecureStorage().delete(key: 'k');
    expect(await store.read('k'), 'old');
  });

  test('delete does not bring back the keyring copy', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{'k': 'old'});
    await store.delete('k');
    expect(await store.read('k'), isNull);
  });

  test('other platforms keep the keyring', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(FlutterSecureKeyValueStore.usesPrefsBackend, isFalse);
    await store.write('k', 'v');
    expect(await const FlutterSecureStorage().read(key: 'k'), 'v');
  });
}
