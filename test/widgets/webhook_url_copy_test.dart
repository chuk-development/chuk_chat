// CHAT-199: this device keeps a sealed copy of each webhook URL, shows it
// again from the webhook list, and drops it on delete and at sign-out. The
// Automations page intro is localised and names webhooks.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/automations/screens/automations_page.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/services/agents_webhook_url_store.dart';
import 'package:chuk_chat/features/agents/services/agents_webhooks_service.dart';
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/features/automations/services/automations_source.dart';
import 'package:chuk_chat/features/agents/widgets/webhooks_section.dart';

import '../features/automations/services/automations_source_test.dart'
    show FakeAutomationController;

const String _hookId = '2a6b0c1e-1111-4222-8333-444455556666';
const String _url = 'https://api.chuk.chat/v1/hooks/wh_secretsecret';

/// A stand-in for the chat key: reversible, and never the plain text.
Future<String> _seal(String plain) async =>
    'sealed:${base64Encode(utf8.encode(plain.split('').reversed.join()))}';

Future<String> _open(String sealed) async => utf8
    .decode(base64Decode(sealed.substring('sealed:'.length)))
    .split('')
    .reversed
    .join();

AgentsWebhookUrlStore _store({String? user = 'user-1'}) =>
    AgentsWebhookUrlStore(user: () => user, seal: _seal, open: _open);

Map<String, dynamic> _hookRow() => <String, dynamic>{
  'id': _hookId,
  'secret_prefix': 'wh_secr',
  'device_id': 'dev-1',
  'agent_id': 'thread-1',
  'enabled': true,
  'created_at': '2026-11-05T09:00:00Z',
};

void main() {
  late List<http.Request> requests;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    requests = <http.Request>[];
  });

  AgentsWebhooksService api(AgentsWebhookUrlStore store) =>
      AgentsWebhooksService(
        baseUrl: 'https://api.test',
        token: () async => 'tok',
        urlCopies: store,
        client: MockClient((http.Request r) async {
          requests.add(r);
          switch (r.method) {
            case 'POST':
              return http.Response(
                jsonEncode(<String, dynamic>{..._hookRow(), 'url': _url}),
                201,
              );
            case 'GET':
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'webhooks': <Object?>[_hookRow()],
                }),
                200,
              );
            default:
              return http.Response(
                jsonEncode(<String, dynamic>{'ok': true}),
                200,
              );
          }
        }),
      );

  group('AgentsWebhookUrlStore', () {
    test('keeps the URL sealed and gives it back', () async {
      final AgentsWebhookUrlStore store = _store();
      expect(await store.save(_hookId.toUpperCase(), _url), isTrue);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String raw = prefs.getString('agents_webhook_urls_user-1') ?? '';
      expect(raw, isNotEmpty);
      // Never the plain URL, not even the secret part of it.
      expect(raw.contains('wh_secretsecret'), isFalse);
      expect(await store.read(_hookId), _url);
      expect(await store.ids(), <String>{_hookId});
    });

    test('no user, no copy', () async {
      final AgentsWebhookUrlStore store = _store(user: null);
      expect(await store.save(_hookId, _url), isFalse);
      expect(await store.read(_hookId), isNull);
    });

    test('a seal that fails writes nothing', () async {
      final AgentsWebhookUrlStore store = AgentsWebhookUrlStore(
        user: () => 'user-1',
        seal: (_) async => throw StateError('no key'),
        open: _open,
      );
      expect(await store.save(_hookId, _url), isFalse);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('agents_webhook_urls_user-1'), isNull);
    });

    test('another user never reads it; sign-out wipes it', () async {
      await _store().save(_hookId, _url);
      expect(await _store(user: 'user-2').read(_hookId), isNull);
      await AgentsWebhookUrlStore.wipeUser('user-1');
      expect(await _store().read(_hookId), isNull);
    });

    test('a created webhook is kept, a deleted one goes', () async {
      final AgentsWebhookUrlStore store = _store();
      final AgentsWebhooksService service = api(store);
      final AgentsAutomation saved = AgentsAutomation.fromPayload(
        <String, dynamic>{
          'id': 'a1',
          'session_key': 'thread-1',
          'kind': 'webhook',
          'name': 'GitHub pushes',
          'state': 'active',
          'spec': <String, dynamic>{'webhook_id': _hookId},
          'prompt': 'look',
        },
      )!;
      final WebhookCreateResult result = await createWebhookAutomation(
        sessionKey: 'thread-1',
        prompt: 'look',
        service: service,
        deviceId: () async => 'dev-1',
        rollback: WebhookRollbackQueue(prefsKey: 'test_rollback_url'),
        createAutomation: ({
          required String sessionKey,
          required String kind,
          required Object spec,
          required String prompt,
          String? name,
          bool notifyOnChange = false,
          bool allowChaining = false,
          Object? catchUp,
        }) async => AutomationSaveResult.saved(saved),
      );
      expect(result.ok, isTrue);
      expect(await store.read(_hookId), _url);

      await service.delete(_hookId);
      expect(await store.read(_hookId), isNull);
    });
  });

  Widget app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
    locale: locale,
    localizationsDelegates: const <LocalizationsDelegate<Object>>[
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );

  for (final double width in <double>[360, 1280]) {
    testWidgets('"Show URL" opens the kept copy, delete drops it '
        '($width px)', (WidgetTester tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final AgentsWebhookUrlStore store = _store();
      await tester.runAsync(() => store.save(_hookId, _url));
      final AutomationsSource source = AutomationsSource.instance..reset();
      addTearDown(source.reset);
      await tester.pumpWidget(
        app(
          ListView(
            children: <Widget>[
              WebhooksSection(
                service: api(store),
                source: source,
                rollback: WebhookRollbackQueue(prefsKey: 'test_rollback_ui'),
              ),
            ],
          ),
        ),
      );
      await tester.runAsync(() async {
        for (int i = 0; i < 5; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      final Finder show = find.byKey(
        const ValueKey<String>('webhook-show-url-$_hookId'),
      );
      expect(show, findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(show);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(find.text(_url), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('webhook-done')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('webhook-delete-$_hookId')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('webhook-delete-confirm')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(requests.last.method, 'DELETE');
      expect(show, findsNothing);
      expect(await tester.runAsync(() => store.read(_hookId)), isNull);
    });
  }

  testWidgets('no copy on this device: no "Show URL"', (
    WidgetTester tester,
  ) async {
    final AutomationsSource source = AutomationsSource.instance..reset();
    addTearDown(source.reset);
    await tester.pumpWidget(
      app(
        ListView(
          children: <Widget>[
            WebhooksSection(
              service: api(_store()),
              source: source,
              rollback: WebhookRollbackQueue(prefsKey: 'test_rollback_none'),
            ),
          ],
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('webhook-row-$_hookId')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('webhook-show-url-$_hookId')),
      findsNothing,
    );
  });

  group('Automations page intro', () {
    setUp(() {
      AutomationsSource.instance.reset();
      AgentsRelayLink.instance.reset();
      AgentsRelayLink.instance.bind(FakeAutomationController());
    });
    tearDown(() {
      AutomationsSource.instance.reset();
      AgentsRelayLink.instance.reset();
    });

    for (final (Locale locale, String word) in <(Locale, String)>[
      (const Locale('en'), 'webhook'),
      (const Locale('de'), 'Webhook'),
    ]) {
      testWidgets('is localised and names webhooks (${locale.languageCode})', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          app(AutomationsPage(webhooks: api(_store())), locale: locale),
        );
        await tester.pump();
        final AppLocalizations l = AppLocalizations(locale);
        final Finder intro = find.byKey(
          const ValueKey<String>('automations-intro'),
        );
        expect(intro, findsOneWidget);
        expect(find.text(l.automationsIntroAll), findsOneWidget);
        expect(l.automationsIntroAll, contains(word));
        expect(
          l.automationsIntroChat('Mia'),
          allOf(contains('Mia'), contains(word)),
        );
        if (locale.languageCode == 'de') {
          expect(
            l.automationsIntroAll,
            isNot(AppLocalizations(const Locale('en')).automationsIntroAll),
          );
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  });
}
