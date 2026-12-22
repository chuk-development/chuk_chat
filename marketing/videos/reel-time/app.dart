// The real Chuk Chat app, headless, with a scripted model behind it.
//
// Nothing of the interface is redrawn here. This mounts the app's own
// RootWrapperDesktop / RootWrapperMobile, types into its composer, taps its
// send button and lets its send pipeline run. Only the hosted model is
// replaced, through the app's own test seam
// (WebSocketChatService.debugHostedSend), by the script in script.dart.
//
// The Supabase client points at a closed local port with an invented
// account. No .env is read, and nothing leaves this machine.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/app/shell/root_wrapper_desktop.dart';
import 'package:chuk_chat/app/shell/root_wrapper_mobile.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/core/network/network_status_service.dart';
import 'package:chuk_chat/features/chat/composer/composer_send_button.dart';
import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_mobile.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/features/chat/streaming/websocket_chat_service.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';

import '../../../test/platform_specific/mobile/mobile_support.dart'
    show loadRealFonts;
import '../../../test/support/shell_config.dart';
import '../../../test/support/test_app.dart';

export 'package:chuk_chat/features/settings/services/app_theme_service.dart';

String _jwt(int exp) {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': _userId, 'exp': exp, 'role': 'authenticated'})}.x';
}

const _userId = '00000000-0000-4000-8000-000000000001';

/// Fonts, preferences and an invented signed-in account.
Future<void> prepareApp(WidgetTester tester) async {
  await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      // An invented key, so the app can seal and save the demo chats.
      'chat_key_$_userId': base64Encode(List<int>.filled(32, 7)),
      'chat_key_version_$_userId': '1',
    });
    await loadRealFonts();
    for (final (String family, String path) in [
      ('JetBrainsMono', 'assets/fonts/JetBrainsMono-wght.ttf'),
      ('monospace', 'assets/fonts/JetBrainsMono-wght.ttf'),
      ('JetBrains Mono', 'assets/fonts/JetBrainsMono-wght.ttf'),
    ]) {
      final loader = FontLoader(family)
        ..addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      await loader.load();
    }
    final root = Directory('_scratch/time/appdata')
      ..createSync(recursive: true);
    for (final name in [
      'plugins.flutter.io/path_provider',
      'com.llfbandit.record/messages',
      'plugins.it_nomads.com/flutter_secure_storage',
      'plugins.flutter.io/url_launcher',
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async {
          if (name.contains('path_provider')) return root.absolute.path;
          if (name.contains('secure_storage') &&
              call.method == 'read' &&
              (call.arguments as Map)['key'] == 'chat_key_$_userId') {
            return base64Encode(List<int>.filled(32, 7));
          }
          return name.contains('url_launcher') ? true : null;
        },
      );
    }
    await SupabaseService.initialize();
    final exp =
        DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/
        1000;
    await SupabaseService.auth.setInitialSession(
      jsonEncode({
        'access_token': _jwt(exp),
        'refresh_token': 'none',
        'token_type': 'bearer',
        'expires_in': 2592000,
        'expires_at': exp,
        'user': {
          'id': _userId,
          'aud': 'authenticated',
          'email': 'demo@example.com',
          'app_metadata': <String, Object>{},
          'user_metadata': <String, Object>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
    await EncryptionService.tryLoadKey();
  });
}

/// One of the app's own theme packs. Plane, dark, is what it ships with.
ThemeData appTheme([String preset = 'Plane', Brightness b = Brightness.dark]) {
  final v = kThemePresets.firstWhere((p) => p.name == preset).variantFor(b);
  final base = buildAppTheme(
    accent: v.accent,
    iconFg: v.iconFg,
    bg: v.bg,
    brightness: b,
    contrast: v.contrast,
    palette: v.palette,
    uiFont: kDefaultUiFontFamily,
  );
  // A button style without a family resolves to the platform font on a
  // device and to blocks in the test engine. Name it, as the store harness
  // does (test_screenshots/src/gallery_scenes.dart).
  ButtonStyle? named(ButtonStyle? s) => s?.copyWith(
    textStyle: WidgetStateProperty.resolveWith(
      (states) => (s.textStyle?.resolve(states) ?? const TextStyle()).copyWith(
        fontFamily: 'Roboto',
      ),
    ),
  );
  return base.copyWith(
    filledButtonTheme: FilledButtonThemeData(
      style: named(base.filledButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: named(base.textButtonTheme.style),
    ),
  );
}

class RealApp extends StatelessWidget {
  const RealApp({
    super.key,
    required this.size,
    required this.phone,
    this.top = 0,
    this.theme,
  });
  final Size size;
  final bool phone;
  final double top;
  final ThemeData? theme;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: MediaQuery(
      data: MediaQueryData(
        size: size,
        devicePixelRatio: 3,
        padding: EdgeInsets.only(top: top, bottom: phone ? 24 : 0),
        viewPadding: EdgeInsets.only(top: top, bottom: phone ? 24 : 0),
      ),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? appTheme(),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: phone
            ? RootWrapperMobile(config: testShellConfig())
            : RootWrapperDesktop(config: testShellConfig()),
      ),
    ),
  );
}

/// Hands the scripted answer to the app as the hosted model would.
class ScriptedModel {
  StreamController<ChatStreamEvent>? live;
  void Function()? onRequest;
  String title = '';

  void install() {
    WebSocketChatService.debugHostedSend = (String? chatId) {
      if (chatId == null) {
        // The app's own title request.
        return Stream.fromIterable([
          ChatStreamEvent.content(title),
          const ChatStreamEvent.done(),
        ]);
      }
      live = StreamController<ChatStreamEvent>();
      onRequest?.call();
      return live!.stream;
    };
  }

  void say(String text) => live!.add(ChatStreamEvent.content(text));
  void done() {
    live!.add(const ChatStreamEvent.done());
    unawaited(live!.close());
  }
}

/// The transcript rows of the mounted chat screen.
List<Map<String, String>> chatRows(WidgetTester tester) {
  final wide = find.byType(ChukChatUIDesktop);
  return wide.evaluate().isNotEmpty
      ? tester.state<ChukChatUIDesktopState>(wide).messages
      : tester
            .state<ChukChatUIMobileState>(find.byType(ChukChatUIMobile))
            .messages;
}

/// "Writing for 7s" reads the wall clock. A film frame takes longer to draw
/// than it lasts, so the row's start is moved along: the label then shows
/// the app time the film shows.
void holdTurnClock(WidgetTester tester, double seconds) {
  final rows = chatRows(tester);
  if (rows.isEmpty || rows.last['sender'] == 'user') return;
  final start = DateTime.now().subtract(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  rows.last['startedAt'] = start.toIso8601String();
  tester
      .element(
        find.byWidgetPredicate(
          (w) => w is ChukChatUIDesktop || w is ChukChatUIMobile,
        ),
      )
      .markNeedsBuild();
}

Finder composerField() => find
    .descendant(
      of: find.byWidgetPredicate(
        (w) => w is ChukChatUIDesktop || w is ChukChatUIMobile,
      ),
      matching: find.byType(EditableText),
    )
    .last;

Finder sendButton() => find.byType(ComposerSendButton).last;

/// The app remounts with this between two uses, as after a cold start.
/// There is no network here; the app's own probe must not say so on screen.
void stayOnline() {
  NetworkStatusService.resetFailureCount();
  NetworkStatusService.setOnline();
}

void forgetChat() {
  ChatStorageService.selectedChatId = null;
  ChatStorageState.chatsById.clear();
}
