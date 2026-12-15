import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/assistant/assistant_account.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('chuk/assistant/account');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'warm gesture shares recovery, then reads the latest launcher token',
    () async {
      final account = AssistantAccount(overlay: true);
      final recovery = Completer<String>();
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'token');
        if (++calls == 1) return recovery.future;
        return 'rotated';
      });
      final first = account.token();
      final upload = account.token();
      recovery.complete('ready');
      expect(await first, 'ready');
      expect(await upload, 'ready');
      expect(calls, 1);
      expect(await account.token(), 'rotated');
    },
  );

  test(
    'launcher error can recover, explicit sign-out stays signed out',
    () async {
      final account = AssistantAccount(overlay: true);
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (++calls == 1) throw PlatformException(code: 'offline');
        return '';
      });
      await expectLater(account.token(), throwsA(isA<PlatformException>()));
      expect(await account.token(), isNull);
      expect(calls, 2);
    },
  );
}
