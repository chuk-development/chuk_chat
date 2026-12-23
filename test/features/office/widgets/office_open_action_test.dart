// "In Office öffnen" on the chat file card: hidden with the flag off,
// shown when the original is there, the tap hands the bytes to Office.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/chat/documents/chat_file_card.dart';
import 'package:chuk_chat/core/platform/io_helper.dart' as ioh;
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/storage/office_original_cache.dart';
import 'package:chuk_chat/features/office/widgets/office_open_action.dart';

void main() {
  late Directory dir;
  late List<OfficeImportFile> opened;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('office_open_action_test');
    OfficeOriginalCache.debugRootOverride = ioh.Directory(dir.path);
    opened = <OfficeImportFile>[];
  });

  tearDown(() async {
    OfficeOriginalCache.debugRootOverride = null;
    await dir.delete(recursive: true);
  });

  Future<void> open(BuildContext _, OfficeImportFile f) async => opened.add(f);

  Widget card(String name, String markdown, {required bool enabled}) =>
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: const <Locale>[Locale('de'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Center(
            child: ChatFileCard(
              filename: name,
              mime: '',
              sizeBytes: 10,
              onSave: () {},
              trailing: officeOpenAction(
                fileName: name,
                markdown: markdown,
                plainBytes: () => Uint8List.fromList(utf8.encode(markdown)),
                enabled: enabled,
                open: open,
              ),
            ),
          ),
        ),
      );

  test('the default build has the flag off: no action at all', () {
    expect(kFeatureOffice, isFalse);
    expect(officeOpenAction(fileName: 'a.docx', markdown: 'x'), isNull);
    expect(
      officeOpenAction(fileName: 'a.pdf', markdown: 'x', enabled: true),
      isNull,
    );
  });

  testWidgets('flag off: the card has no Office button', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(card('Notizen.md', '# Hallo', enabled: false));
    await t.pump();
    expect(find.byTooltip('In Office öffnen'), findsNothing);
    expect(find.byType(ChatFileCard), findsOneWidget);
  });

  testWidgets('Markdown is its own original: button, tap imports it', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(card('Notizen.md', '# Hallo', enabled: true));
    await t.pump();
    expect(find.byTooltip('In Office öffnen'), findsOneWidget);
    await t.tap(find.byTooltip('In Office öffnen'));
    await t.pump();
    expect(opened, hasLength(1));
    expect(opened.single.name, 'Notizen.md');
    expect(utf8.decode(opened.single.bytes), '# Hallo');
  });

  testWidgets('docx without a kept original: no button; with one: button', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(card('Brief.docx', '# Brief', enabled: true));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    expect(find.byTooltip('In Office öffnen'), findsNothing);

    await t.runAsync(
      () => OfficeOriginalCache.keepBytes(
        fileName: 'Brief.docx',
        markdown: '# Brief',
        bytes: Uint8List.fromList(<int>[80, 75, 3, 4]),
      ),
    );
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(card('Brief.docx', '# Brief', enabled: true));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    expect(find.byTooltip('In Office öffnen'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.byTooltip('In Office öffnen'));
      for (int i = 0; i < 20 && opened.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await t.pump();
    expect(opened, hasLength(1));
    expect(opened.single.bytes, <int>[80, 75, 3, 4]);
    expect(opened.single.app, OfficeApp.docs);
  });
}
