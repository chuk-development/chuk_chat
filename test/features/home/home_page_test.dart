import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';
import 'package:chuk_chat/features/home/widgets/home_page.dart';

/// docs/HOME_HTML.md §6: the Flutter side of Home. Under `flutter test`
/// there is no WebView, so the page shows its fallback list.
void main() {
  final List<int> key = List<int>.generate(32, (i) => i);

  HomeController controller() {
    final Map<String, String> kv = {};
    return HomeController(
      remote: MemoryHomeRemote(),
      cipher: HomeCipher(
        seal: (j) => sealChatPayload(json: j, keyBytes: key, keyVersion: 1),
        open: (s) => openEnvelopeText(s, key),
        ready: () async => true,
      ),
      userId: () => 'u1',
      readKv: (k) async => kv[k],
      writeKv: (k, v) async => kv[k] = v,
    );
  }

  testWidgets('empty Home, then a widget from a model write', (tester) async {
    final HomeController c = controller();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(controller: c, followHost: false, topChrome: 40),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('home-fallback')), findsOneWidget);
    expect(find.text('Your Home is empty'), findsOneWidget);
    // No ask pill and no composer on Home any more (CHAT-362).
    expect(find.byKey(const ValueKey<String>('dash-ask')), findsNothing);
    expect(find.byType(TextField), findsNothing);

    // The controller lives in the test's fake zone: drive the write there.
    bool saved = false;
    c
        .applyOps([
          {'op': 'set_widget', 'id': 'pushups', 'title': 'Push-ups'},
        ])
        .then((_) => saved = true);
    for (int i = 0; i < 50 && !saved; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(saved, isTrue);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('home-fallback-pushups')),
      findsOneWidget,
    );
    expect(find.text('Push-ups'), findsOneWidget);
  });

  testWidgets('the page starts under the top chrome', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(
            controller: controller(),
            followHost: false,
            topChrome: 64,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect view = tester.getRect(
      find.byKey(const ValueKey<String>('home-web-view')),
    );
    expect(view.top, 64);
  });
}
