// lib/features/office/debug/office_debug_main.dart
//
// Debug-only entry point: the Office screen without sign-in, Supabase or
// the rest of the app. For headless checks of the bundle, the WebView and
// the bridge (docs/OFFICE.md, "Run it"):
//
//   flutter run -d linux -t lib/features/office/debug/office_debug_main.dart \
//     --dart-define=OFFICE_DEBUG_DARK=true
//
// More switches for headless runs:
//   OFFICE_DEBUG_IMPORT=<file>    open this file in Office at start
//                                 (the importFile path of the chat button)
//   OFFICE_DEBUG_SAVE_DIR=<dir>   exports go into this folder, no dialog
//
// It never runs in a release build. It uses a local test user and an
// in-memory document index, so it touches no account and no key.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/shared/theme/constants.dart';

const bool _dark = bool.fromEnvironment('OFFICE_DEBUG_DARK');
const String _importPath = String.fromEnvironment('OFFICE_DEBUG_IMPORT');
const String _saveDir = String.fromEnvironment('OFFICE_DEBUG_SAVE_DIR');

OfficeImportFile? _debugImport() {
  if (_importPath.isEmpty) return null;
  final File f = File(_importPath);
  if (!f.existsSync()) return null;
  return OfficeImportFile(
    name: f.uri.pathSegments.last,
    bytes: f.readAsBytesSync(),
  );
}

Future<void> _saveToDir(
  BuildContext context,
  OfficeSavedFile file,
  OfficeNotify notify,
) async {
  await Directory(_saveDir).create(recursive: true);
  await File('$_saveDir/${file.name}').writeAsBytes(file.bytes, flush: true);
  notify('Gespeichert: ${file.name} (${file.bytes.length} Bytes)');
}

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

  bool _imported = false;

  void _open(BuildContext context) {
    final OfficeImportFile? file = _imported ? null : _debugImport();
    _imported = true;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => OfficeScreen(
          user: OfficeUser.forId('debug-user', name: 'Testnutzer'),
          index: OfficeDocumentIndex(userId: null),
          importFile: file,
          onSaveFile: _saveDir.isEmpty ? null : _saveToDir,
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
