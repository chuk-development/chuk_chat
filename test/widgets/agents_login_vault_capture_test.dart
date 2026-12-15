// CHAT-197: "Save this login?" after a login takeover, and the 2FA key from
// a QR code or a pasted otpauth:// link (docs/WIRE_CONTRACT.md, "Login vault
// for the browser", app work 3 and 8).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/screens/agents_login_vault_page.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/files/agent_file_saver.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/features/agents/services/agents_login_vault.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/settings/services/verbose_service.dart';
import 'package:chuk_chat/features/agents/approvals/agents_save_login_offer.dart';
import 'package:chuk_chat/features/agents/thread/agents_thread_view.dart';

import '../support/fake_relay_controller.dart';

class _NoopSaver implements AgentFileSaver {
  @override
  Future<String> save(AgentsRelayFile file) async => '/dev/null/${file.name}';
}

class _FakeSessionSource implements AccountSessionSource {
  const _FakeSessionSource();

  @override
  AccountSession? current() => const AccountSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );

  @override
  Future<AccountSession?> refresh() async => current();
}

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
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

AgentsRelayApprovalRequest _takeover({
  String id = 'tk-1',
  String? kind = 'login',
  String? site = 'github.com',
  String? url = 'https://github.com/login?return_to=%2F',
  String? decision,
  String? decisionReason,
}) => AgentsRelayApprovalRequest(
  approvalId: id,
  action: AgentsRelayApprovalRequest.takeoverAction,
  path: '',
  name: '',
  fileCount: 0,
  totalBytes: 0,
  baseUrl: '',
  public: false,
  takeoverKind: kind,
  site: site,
  decision: decision,
  decisionReason: decisionReason,
  sessionKey: 'thread-1',
  url: url,
);

void main() {
  group('parseOtpauthUri', () {
    test('reads key, issuer and account of a default URI', () {
      final OtpauthKey? key = parseOtpauthUri(
        'otpauth://totp/GitHub:octo%40example.com'
        '?secret=jbsw y3dp ehpk 3pxp&issuer=GitHub',
      );
      expect(key, isNotNull);
      expect(key?.secret, 'JBSWY3DPEHPK3PXP');
      expect(key?.issuer, 'GitHub');
      expect(key?.account, 'octo@example.com');
      expect(key?.isDefault, isTrue);
      // The field gets the bare key.
      expect(key?.fieldValue, 'JBSWY3DPEHPK3PXP');
      expect(key?.displayName, 'GitHub (octo@example.com)');
    });

    test('the issuer parameter wins over the label', () {
      final OtpauthKey? key = parseOtpauthUri(
        'otpauth://totp/Old:me?secret=JBSWY3DPEHPK3PXP&issuer=New',
      );
      expect(key?.issuer, 'New');
      expect(key?.account, 'me');
    });

    test('a label without issuer is the account', () {
      final OtpauthKey? key = parseOtpauthUri(
        'OTPAUTH://totp/me?secret=JBSWY3DPEHPK3PXP====',
      );
      expect(key?.issuer, isNull);
      expect(key?.account, 'me');
      expect(key?.secret, 'JBSWY3DPEHPK3PXP');
    });

    test('other digits, period or algorithm keep the whole URI', () {
      const String uri =
          'otpauth://totp/X:me?secret=JBSWY3DPEHPK3PXP&digits=8'
          '&period=60&algorithm=SHA256';
      final OtpauthKey? key = parseOtpauthUri(uri);
      expect(key?.digits, 8);
      expect(key?.period, 60);
      expect(key?.algorithm, 'sha256');
      expect(key?.isDefault, isFalse);
      expect(key?.fieldValue, uri);
    });

    test('refuses what the host refuses', () {
      for (final String bad in <String>[
        'https://example.com/?secret=JBSWY3DPEHPK3PXP',
        'otpauth://hotp/X:me?secret=JBSWY3DPEHPK3PXP&counter=1',
        'otpauth://totp/X:me',
        'otpauth://totp/X:me?secret=not-base32!',
        'otpauth://totp/X:me?secret=JBSWY3DPEHPK3PXP&digits=5',
        'otpauth://totp/X:me?secret=JBSWY3DPEHPK3PXP&digits=11',
        'otpauth://totp/X:me?secret=JBSWY3DPEHPK3PXP&period=0',
        'otpauth://totp/X:me?secret=JBSWY3DPEHPK3PXP&algorithm=MD5',
        '',
      ]) {
        expect(parseOtpauthUri(bad), isNull, reason: bad);
      }
    });

    test('normalizeTotpKey takes a bare key the way the host does', () {
      expect(normalizeTotpKey('jbsw-y3dp ehpk 3pxp'), 'JBSWY3DPEHPK3PXP');
      expect(normalizeTotpKey('JBSWY3DPEHPK3PXP=='), 'JBSWY3DPEHPK3PXP');
      expect(normalizeTotpKey('hello1'), isNull);
      expect(normalizeTotpKey('  '), isNull);
    });
  });

  group('saveLoginOriginFor', () {
    test('a login takeover offers the origin of its page', () {
      expect(saveLoginOriginFor(_takeover()), 'https://github.com');
    });

    test('without a page URL the site is used', () {
      expect(
        saveLoginOriginFor(_takeover(url: null, site: 'Accounts.Google.com')),
        'https://accounts.google.com',
      );
    });

    test('nothing for other kinds, or without an https origin', () {
      expect(saveLoginOriginFor(_takeover(kind: 'captcha')), isNull);
      expect(saveLoginOriginFor(_takeover(kind: 'two_factor')), isNull);
      expect(
        saveLoginOriginFor(
          _takeover(url: 'http://example.com/login', site: null),
        ),
        isNull,
      );
      expect(saveLoginOriginFor(_takeover(url: null, site: null)), isNull);
    });
  });

  group('the 2FA field', () {
    late List<Map<String, dynamic>> sent;

    AgentsLoginVault vault() {
      sent = <Map<String, dynamic>>[];
      return AgentsLoginVault(
        send: (Map<String, dynamic> frame) async => sent.add(frame),
        timeout: const Duration(milliseconds: 50),
      );
    }

    Future<void> pumpForm(
      WidgetTester tester, {
      required double width,
      TotpQrScanner? scan,
      bool canScan = true,
      String? initialOrigin,
    }) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(
          Column(
            children: <Widget>[
              LoginVaultForm(
                vault: vault(),
                initialOrigin: initialOrigin,
                scanQr: scan,
                canScan: canScan,
              ),
            ],
          ),
        ),
      );
      await tester.pump();
    }

    String fieldText(WidgetTester tester, String key) => tester
        .widget<TextField>(
          find.byKey(ValueKey<String>('login-vault-field-$key')),
        )
        .controller!
        .text;

    for (final double width in <double>[360, 1280]) {
      testWidgets('a scanned otpauth QR code fills the key and the user '
          '($width px)', (WidgetTester tester) async {
        await pumpForm(
          tester,
          width: width,
          initialOrigin: 'https://github.com',
          scan: (_) async =>
              'otpauth://totp/GitHub:octo%40example.com'
              '?secret=JBSWY3DPEHPK3PXP&issuer=GitHub',
        );
        expect(fieldText(tester, 'site'), 'https://github.com');
        expect(fieldText(tester, 'password'), isEmpty);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-vault-scan-totp')),
        );
        await tester.pump();
        expect(fieldText(tester, 'totp'), 'JBSWY3DPEHPK3PXP');
        expect(fieldText(tester, 'username'), 'octo@example.com');
        // The password stays the user's to type.
        expect(fieldText(tester, 'password'), isEmpty);
        expect(
          find.text('2FA key read for GitHub (octo@example.com).'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a QR code without a 2FA key is refused', (tester) async {
      await pumpForm(
        tester,
        width: 360,
        scan: (_) async => 'https://example.com/menu',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('login-vault-scan-totp')),
      );
      await tester.pump();
      expect(fieldText(tester, 'totp'), isEmpty);
      expect(
        find.byKey(const ValueKey<String>('login-vault-help-totp')),
        findsOneWidget,
      );
      expect(find.textContaining('This holds no 2FA key'), findsOneWidget);
      // The scanned text is never shown.
      expect(find.textContaining('example.com/menu'), findsNothing);
    });

    testWidgets('no camera: no scan button, paste still works', (tester) async {
      await pumpForm(tester, width: 1280, canScan: false);
      expect(
        find.byKey(const ValueKey<String>('login-vault-scan-totp')),
        findsNothing,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{
              'text': 'otpauth://totp/me?secret=JBSWY3DPEHPK3PXP&digits=8',
            };
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('login-vault-paste-totp')),
      );
      await tester.pump();
      await tester.pump();
      // Eight digits: the whole URI goes in, the host reads it.
      expect(
        fieldText(tester, 'totp'),
        'otpauth://totp/me?secret=JBSWY3DPEHPK3PXP&digits=8',
      );
      expect(fieldText(tester, 'username'), 'me');
    });
  });

  group('Save this login after a takeover', () {
    setUp(() async {
      debugAgentsChatCoreOverride = true;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await VerboseService.instance.setEnabled(false);
      AgentsRelayLink.instance.reset();
      AgentsRunLedger.instance.reset();
      AgentsReplayLoader.instance.reset();
      AgentsLoginVault.instance.clear();
      await ChatStorageService.reset();
    });

    tearDown(() async {
      debugAgentsChatCoreOverride = null;
      AgentsRelayLink.instance.reset();
      AgentsRunLedger.instance.reset();
      AgentsReplayLoader.instance.reset();
      AgentsLoginVault.instance.clear();
      await ChatStorageService.reset();
    });

    Future<FakeRelayController> pumpPaired(
      WidgetTester tester, {
      bool phone = false,
    }) async {
      final Size size = phone ? const Size(360, 800) : const Size(1400, 900);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = FakeRelayController();
      await tester.pumpWidget(
        _app(
          AgentsThreadView(
            controllerBuilder: () async => controller,
            sessionSource: const _FakeSessionSource(),
            threadKey: 'thread-1',
            title: 'Ada',
            phoneLayout: phone,
            fileSaver: _NoopSaver(),
            openBrowserView: (context, c, sessionKey) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.set(
        const AgentsRelayState(
          phase: AgentsRelayPhase.paired,
          peerDeviceId: 'cowork-host',
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    final Finder offer = find.byKey(
      const ValueKey<String>('agents-save-login-offer'),
    );

    for (final bool phone in <bool>[true, false]) {
      final String layout = phone ? 'phone 360 px' : 'desktop';

      testWidgets('$layout: done on a login takeover offers the site, the '
          'sheet opens with it', (tester) async {
        final controller = await pumpPaired(tester, phone: phone);
        AgentsRunLedger.instance.begin('thread-1');
        controller.emit(_takeover());
        await tester.pump();
        expect(offer, findsNothing);

        await tester.tap(find.text('Open browser'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Done'));
        await tester.pump(const Duration(milliseconds: 400));
        // The agent moves on: the takeover card goes, the offer stays.
        controller.emit(
          const AgentsRelayTool('browser_snapshot', result: 'ok'),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey<String>('agents-takeover-card')),
          findsNothing,
        );
        expect(offer, findsOneWidget);
        expect(find.text('Save login for github.com'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('agents-save-login-save')),
        );
        // The run's live status keeps animating: no pumpAndSettle.
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        final TextField site = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('login-vault-field-site')),
        );
        expect(site.controller?.text, 'https://github.com');
        final TextField password = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('login-vault-field-password')),
        );
        expect(password.controller?.text, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(minutes: 2));
      });
    }

    testWidgets('"Not now" takes the offer away', (tester) async {
      final controller = await pumpPaired(tester);
      AgentsRunLedger.instance.begin('thread-1');
      controller.emit(_takeover());
      await tester.pump();
      // The host saw the sign-in done by itself.
      controller.emit(_takeover(decision: 'approved', decisionReason: 'auto'));
      await tester.pump(const Duration(milliseconds: 400));
      controller.emit(const AgentsRelayTool('browser_snapshot', result: 'ok'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(offer, findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('agents-save-login-dismiss')),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(offer, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 2));
    });

    testWidgets('skip and a captcha offer nothing', (tester) async {
      final controller = await pumpPaired(tester);
      AgentsRunLedger.instance.begin('thread-1');
      controller.emit(_takeover(kind: 'captcha'));
      await tester.pump();
      await tester.tap(find.text('Open browser'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Done'));
      await tester.pump(const Duration(milliseconds: 400));
      controller.emit(const AgentsRelayTool('browser_snapshot', result: 'ok'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(offer, findsNothing);

      controller.emit(_takeover(id: 'tk-2'));
      await tester.pump();
      await tester.tap(find.text('Skip'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(offer, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 2));
    });
  });
}
