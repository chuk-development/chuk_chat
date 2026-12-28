// lib/features/office/debug/office_chat_debug_main.dart
//
// Debug-only entry: the chat's Office tools without sign-in or a model
// (docs/OFFICE.md, "Office in the chat"). A scripted "model" runs the real
// tool calls through the real ToolExecutor (FEATURE_OFFICE must be on), a
// chat column shows each call as a tool block with its "In Office öffnen"
// card, and the real side panel (PreviewDeck with the office tab) shows the
// document while the calls change it.
//
//   flutter build linux --debug -t lib/features/office/debug/office_chat_debug_main.dart \
//     --dart-define=FEATURE_OFFICE=true --dart-define=OFFICE_DEBUG_SAVE_DIR=<dir>
//
// Exports land in OFFICE_DEBUG_SAVE_DIR instead of the encrypted storage. A
// local test user, an in-memory index; it never runs in a release build.
// It prints one line per step (tool name and ok), never content.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_deck.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';
import 'package:chuk_chat/features/artifacts/preview/web_preview_scope.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/office/chat/office_chat_panel.dart';
import 'package:chuk_chat/features/office/chat/office_chat_session.dart';
import 'package:chuk_chat/features/office/chat/office_chat_tools.dart';
import 'package:chuk_chat/features/office/chat/office_tool_card.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';
import 'package:chuk_chat/features/tools/services/tool_registry.dart';
import 'package:chuk_chat/shared/theme/constants.dart';

const String _saveDir = String.fromEnvironment('OFFICE_DEBUG_SAVE_DIR');
const String _chatId = 'debug-chat';
final OfficeDocumentIndex _index = OfficeDocumentIndex(userId: null);

void main() {
  if (kReleaseMode) {
    throw StateError('The Office debug entry does not run in release builds.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  OfficeChatHub.instance = OfficeChatHub(index: () => _index);
  OfficeChatTools.instance = OfficeChatTools(
    upload: (Uint8List bytes) async {
      final Directory dir = Directory(
        _saveDir.isEmpty
            ? '${Directory.systemTemp.path}/office-chat'
            : _saveDir,
      );
      await dir.create(recursive: true);
      final File f = File(
        '${dir.path}/export-${DateTime.now().millisecondsSinceEpoch}.bin',
      );
      await f.writeAsBytes(bytes, flush: true);
      return 'local/${f.uri.pathSegments.last}';
    },
  );
  runApp(const _App());
}

/// The scripted model: one tool call per step.
final List<(String, Map<String, dynamic>)> _script =
    <(String, Map<String, dynamic>)>[
      (
        'office_create',
        <String, dynamic>{
          'type': 'docs',
          'title': 'Angebot Gartenpflege',
          'content':
              '# Angebot Gartenpflege\n\nSehr geehrte Frau Berger,\n\n'
              'gern bieten wir Ihnen die Pflege Ihres Gartens an.\n\n'
              '## Leistungen\n\n- Rasen mähen (alle 2 Wochen)\n'
              '- Hecke schneiden (2-mal im Jahr)\n- Laub entfernen im Herbst\n',
        },
      ),
      ('office_read', <String, dynamic>{'tools': false}),
      (
        'office_edit',
        <String, dynamic>{
          'tool': 'doc_insert_after',
          'args': <String, dynamic>{
            'id': 'end',
            'markdown':
                '## Preis\n\n| Leistung | Preis |\n|---|---|\n'
                '| Rasen | 45 € |\n| Hecke | 120 € |\n\n'
                '**Zahlbar innerhalb von 14 Tagen.**',
          },
        },
      ),
      ('office_render', <String, dynamic>{'page': 1}),
      ('office_export', <String, dynamic>{'format': 'docx'}),
      (
        'office_create',
        <String, dynamic>{
          'type': 'sheets',
          'title': 'Budget 2027',
          'rows': <Object?>[
            <Object?>['Monat', 'Einnahmen', 'Ausgaben'],
            <Object?>['Januar', 3200, 2100],
            <Object?>['Februar', 3100, 2350],
            <Object?>['März', 3400, 1980],
          ],
        },
      ),
      (
        'office_edit',
        <String, dynamic>{
          'tool': 'sheet_set_cells',
          'args': <String, dynamic>{
            'range': 'D1',
            'values': <Object?>[
              <Object?>['Saldo'],
              <Object?>['=B2-C2'],
              <Object?>['=B3-C3'],
              <Object?>['=B4-C4'],
            ],
          },
        },
      ),
      ('office_export', <String, dynamic>{'format': 'xlsx'}),
    ];

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Chuk Office im Chat (debug)',
      theme: buildAppTheme(
        accent: const Color(0xFF3A3D40),
        iconFg: const Color(0xFF26282A),
        bg: const Color(0xFFF7F7F8),
        brightness: Brightness.light,
      ),
      locale: const Locale('de'),
      supportedLocales: const <Locale>[Locale('de'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const _ChatDebug(),
    );
  }
}

class _Step {
  _Step(this.name, this.args);

  final String name;
  final Map<String, dynamic> args;
  String status = 'läuft';
  String? output;
  bool error = false;
  Uint8List? image;
  SandboxArtifactPayload? file;
}

class _ChatDebug extends StatefulWidget {
  const _ChatDebug();

  @override
  State<_ChatDebug> createState() => _ChatDebugState();
}

class _ChatDebugState extends State<_ChatDebug> {
  late final PreviewTabs _tabs = PreviewTabs(() {
    if (mounted) setState(() {});
  });
  final List<_Step> _steps = <_Step>[];
  final ToolExecutor _executor = ToolExecutor();

  @override
  void initState() {
    super.initState();
    registerBuiltinTools(_executor);
    unawaited(_run());
  }

  Future<void> _run() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    int n = 0;
    for (final (String name, Map<String, dynamic> args) in _script) {
      n++;
      final _Step step = _Step(name, args);
      setState(() => _steps.add(step));
      final ToolExecutionResult r = await _executor.execute(
        name,
        args,
        chatId: _chatId,
      );
      final String? image = r.modelImages.firstOrNull;
      final ContentBlock? block = r.producedBlocks.firstOrNull;
      if (!mounted) return;
      setState(() {
        step.status = r.isError ? 'Fehler' : 'fertig';
        step.error = r.isError;
        step.output = r.output;
        if (image != null) {
          step.image = base64Decode(image.substring(image.indexOf(',') + 1));
        }
        step.file = block?.sandboxArtifact;
      });
      // For the headless run: no content.
      if (kDebugMode) {
        debugPrint(
          '[office-chat-debug] step $n $name ok=${!r.isError} '
          'image=${image != null} file=${block != null}',
        );
      }
      await Future<void>.delayed(const Duration(seconds: 6));
    }
    if (kDebugMode) debugPrint('[office-chat-debug] done');
  }

  Widget _block(BuildContext context, _Step s) {
    final ThemeData theme = Theme.of(context);
    final String first = (s.output ?? '').split('\n').first;
    final OfficeToolCardData? card = officeToolCards([
      (id: s.name, name: s.name, args: s.args, result: s.output),
    ]).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    s.error ? Icons.error_outline : Icons.build_outlined,
                    size: 16,
                    color: s.error ? theme.colorScheme.error : null,
                  ),
                  const SizedBox(width: 8),
                  Text(s.name, style: theme.textTheme.labelLarge),
                  const SizedBox(width: 8),
                  Text(s.status, style: theme.textTheme.bodySmall),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      first,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (card != null) ...<Widget>[
            const SizedBox(height: 6),
            OfficeToolCard(data: card, chatId: _chatId),
          ],
          if (s.image case final Uint8List png) ...<Widget>[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(png, height: 180),
            ),
          ],
          if (s.file case final SandboxArtifactPayload f) ...<Widget>[
            const SizedBox(height: 6),
            Chip(
              avatar: const Icon(Icons.attach_file, size: 16),
              label: Text('${f.filename} · ${f.sizeBytes} Bytes'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool panel = _tabs.selected != null;
    return Scaffold(
      body: WebPreviewScope.tabs(
        tabs: _tabs,
        chatId: _chatId,
        openBrowser: null,
        child: OfficeChatHostBinding(
          chatId: _chatId,
          enabled: true,
          child: Row(
            children: <Widget>[
              SizedBox(
                width: panel ? 560 : MediaQuery.sizeOf(context).width,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: <Widget>[
                    Align(
                      alignment: Alignment.centerRight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text(
                            'Schreib mir ein Angebot für Gartenpflege und '
                            'ein Budget für 2027, als Word und Excel.',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final _Step s in _steps) _block(context, s),
                  ],
                ),
              ),
              if (panel) ...<Widget>[
                VerticalDivider(width: 1, color: theme.dividerColor),
                Expanded(
                  child: PreviewDeck(
                    key: ObjectKey(_tabs),
                    tabs: _tabs,
                    chatId: _chatId,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
