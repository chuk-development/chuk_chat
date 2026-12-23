// lib/features/office/debug/office_debug_main.dart
//
// Debug-only entry point: the Office screen without sign-in, Supabase or
// the rest of the app. For headless checks of the bundle, the WebView and
// the bridge (docs/OFFICE.md, "Run it"):
//
//   flutter run -d linux -t lib/features/office/debug/office_debug_main.dart \
//     --dart-define=OFFICE_DEBUG_DARK=true
//
// It never runs in a release build. It uses a local test user and an
// in-memory document index, so it touches no account and no key.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:chuk_chat/features/office/screens/office_screen.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/shared/theme/constants.dart';

const bool _dark = bool.fromEnvironment('OFFICE_DEBUG_DARK');

void main() {
  if (kReleaseMode) {
    throw StateError('The Office debug entry does not run in release builds.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _OfficeDebugApp());
}

class _OfficeDebugApp extends StatelessWidget {
  const _OfficeDebugApp();

  @override
  Widget build(BuildContext context) {
    final ThemeData light = buildAppTheme(
      accent: const Color(0xFF3A3D40),
      iconFg: const Color(0xFF26282A),
      bg: const Color(0xFFF7F7F8),
      brightness: Brightness.light,
    );
    final ThemeData dark = buildAppTheme(
      accent: kDefaultAccentColor,
      iconFg: kDefaultIconFgColor,
      bg: kDefaultBgColor,
      brightness: Brightness.dark,
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Chuk Office (debug)',
      theme: light,
      darkTheme: dark,
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      locale: const Locale('de'),
      supportedLocales: const <Locale>[Locale('de'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const _Start(),
    );
  }
}

/// Opens the screen at once; Back from the Office start page comes here.
class _Start extends StatefulWidget {
  const _Start();

  @override
  State<_Start> createState() => _StartState();
}

class _StartState extends State<_Start> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open(context);
    });
  }

  void _open(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => OfficeScreen(
          user: OfficeUser.forId('debug-user', name: 'Testnutzer'),
          index: OfficeDocumentIndex(userId: null),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: FilledButton(
          key: const ValueKey<String>('office-debug-open'),
          onPressed: () => _open(context),
          child: const Text('Dokumente öffnen'),
        ),
      ),
    );
  }
}
