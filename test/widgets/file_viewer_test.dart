// CHAT-268: the viewer for an attached text file.
//
// A pasted text (`clipboard_text.txt`) opens as a centred dialog on a desktop
// window and as a sheet on the phone, never as a full-screen page. Plain text
// reads as text: one header, no "File: …" line, no code frame, and every
// line wraps inside the dialog.
//
// Set FILE_VIEWER_PNG=1 to also write PNGs (real fonts, dark theme) into
// _scratch/chat268/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/model_selection/models/chat_model.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/features/chat/composer/attachment_preview_bar.dart';
import 'package:chuk_chat/features/media/widgets/document_viewer.dart';
import 'package:chuk_chat/features/chat/documents/file_viewer_shell.dart';

import '../platform_specific/mobile/mobile_support.dart';
import '../support/test_app.dart';

final bool _writePngs = Platform.environment['FILE_VIEWER_PNG'] == '1';

const String _pasted =
    'Täglicher tiefer OSS-Voice-Check (inkl. Wochenende). Immer eine kurze '
    'Status-Notification an den Nutzer schicken – auch wenn nichts Neues '
    'gefunden wurde.\n'
    'Suche gründlich nach Neuem seit dem letzten Check: Sesame AI CSM (GitHub '
    'SesameAILabs/csm, HF sesame/csm-1b, sesame.com/Blog/Turnbench), deutsche '
    'und mehrsprachige CSM-Fine-Tunes, neue Open-Source-Voice-/Speech-/'
    'Full-Duplex-/S2S-Modelle und relevante Papers. Quellen tief: GitHub, '
    'Hugging Face, arXiv (cs.SD/audio), Reddit, X.\n'
    'WICHTIG (seit 01.12.2026, weil Qwen-Audio-3.1-Live verpasst wurde): Prüfe '
    'zusätzlich jeden Tag gezielt die offiziellen Kanäle der großen Labs auf '
    'neue Voice-/Realtime-/Full-Duplex-Releases, egal ob Open Source oder nur '
    'API: mindestens Qwen/Alibaba (QwenCloud-Model-Changelog '
    'docs.qwencloud.com/changelog/models), OpenAI, Google, Meta, Mistral.\n'
    'Nur echte Releases, neue Weights, neue API-Modelle großer Labs oder '
    'substanzielle Commits zählen als „neu“; README-only, reine Quants/Forks '
    'und Docs-Churn als Borderline vermerken, nicht als Hauptnews.\n'
    'Vergleiche mit dem letzten gespeicherten Check-Stand. Ordne jeden Fund '
    'klar ein: echtes Full-Duplex-Modell oder anderer Typ (TTS, STT/ASR, '
    'Turn-Taking-Baustein, Audio-LLM, Tokenizer, S2ST, Port, Paper usw.), '
    'jeweils mit kurzer Erklärung, was es macht.\n'
    'Google Doc pflegen: Das laufende Übersichtsdokument „OSS Voice Modelle – '
    'Übersicht (Voice Mode)“ liegt im Google Drive des Nutzers '
    '(https://docs.google.com/document/d/1hWa9ourXMQZRA2pbQSrdO9tRSZ8Q5CiQZLJZWXssXM/edit), '
    'bearbeitbar über den Google-Docs-Connector.\n'
    'Notification: Bei Neuem kurze deutsche Notification mit den neuen Punkten '
    '(Typ + ein Satz) und Links plus Link zum Google Doc. Bei nichts Neuem '
    'trotzdem kurze Notification à la „Heute nichts Neues zu CSM / DE-FT / '
    'OSS-Voice“ plus optional ein Satz zu Borderline. Kein langer Report – '
    'Statusbericht, knapp und klar.\n'
    'Empfänger: der Nutzer hier in diesem Grok-Bot-Chat, jeden Tag, auch wenn '
    'es nichts Neues gibt.';

const String _code =
    'import json\n\n'
    'def load(path: str) -> dict:\n'
    '    """Read a config file and return it, with every default filled in '
    'from the shared defaults table that lives next to it."""\n'
    '    with open(path, encoding="utf-8") as f:\n'
    '        return {**DEFAULTS, **json.load(f), "source": path, '
    '"loaded_by": "chuk_agents_host.updates.manifest_loader"}\n';

String _wrapped(String name, String ext, String body) =>
    '**File: $name**\n\n```$ext\n$body\n```';

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

final GlobalKey _boundary = GlobalKey();

Future<void> _pumpApp(WidgetTester tester, Size size, Widget body) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        theme: _dark(),
        darkTheme: _dark(),
        themeMode: ThemeMode.dark,
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: body)),
      ),
    ),
  );
  // The app's localizations load asynchronously.
  await tester.pumpAndSettle();
}

Widget _openButton(String name, String markdown) => Builder(
  builder: (BuildContext context) => TextButton(
    key: const ValueKey<String>('open'),
    onPressed: () =>
        DocumentViewer.open(context, fileName: name, markdownContent: markdown),
    child: const Text('open'),
  ),
);

Future<void> _png(WidgetTester tester, String name) async {
  if (!_writePngs) return;
  final RenderRepaintBoundary rb = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final ui.Image image = await rb.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final File out = File('_scratch/chat268/$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

/// Every line of the body lies inside the viewer, and at least one long
/// paragraph wrapped onto several lines.
void _expectWrapped(WidgetTester tester, {double oneLine = 24}) {
  final Rect viewer = tester.getRect(find.byKey(const ValueKey('file-viewer')));
  final Finder lines = find.descendant(
    of: find.byKey(const ValueKey('file-viewer-text')),
    matching: find.byType(RichText),
  );
  expect(lines, findsWidgets);
  double tallest = 0;
  for (final Element e in lines.evaluate()) {
    final RenderParagraph box = e.renderObject! as RenderParagraph;
    final Rect r = box.localToGlobal(Offset.zero) & box.size;
    expect(r.right, lessThanOrEqualTo(viewer.right + 0.5));
    expect(box.didExceedMaxLines, isFalse);
    if (box.size.height > tallest) tallest = box.size.height;
  }
  // [oneLine] is one line of the body (15 px at 1.6 = 24 for prose, 13 px at
  // 1.55 for code); a wrapped paragraph is at least two.
  expect(tallest, greaterThanOrEqualTo(oneLine * 2 - 1));
}

/// The system's monospace face, when there is one, so the code PNG shows
/// glyphs instead of test boxes. Layout checks do not depend on it.
Future<void> _loadMonospace() async {
  final File mono = File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
  if (!mono.existsSync()) return;
  final FontLoader loader = FontLoader('monospace')
    ..addFont(
      Future<ByteData>.value(ByteData.sublistView(mono.readAsBytesSync())),
    );
  await loader.load();
}

void main() {
  setUpAll(() async {
    await loadRealFonts();
    await _loadMonospace();
  });

  testWidgets('pasted text opens as a dialog on a desktop window', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      const Size(1440, 900),
      _openButton(
        'clipboard_text.txt',
        _wrapped('clipboard_text.txt', 'txt', _pasted),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    final Size box = tester.getSize(find.byType(DocumentViewer));
    expect(box.width, lessThanOrEqualTo(kFileViewerMaxWidth));
    expect(box.height, lessThanOrEqualTo(900 * 0.85 + 0.5));

    // One header: the name once, no "File: …" line, no "txt" code label.
    expect(find.text('clipboard_text.txt'), findsOneWidget);
    expect(find.textContaining('File:'), findsNothing);
    expect(find.text('txt'), findsNothing);
    expect(find.textContaining('**'), findsNothing);
    _expectWrapped(tester);
    expect(tester.takeException(), isNull);
    await _png(tester, '1_desktop_text');
  });

  testWidgets('pasted text is a sheet on the phone and wraps', (tester) async {
    await _pumpApp(
      tester,
      const Size(412, 900),
      _openButton(
        'clipboard_text.txt',
        _wrapped('clipboard_text.txt', 'txt', _pasted),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.textContaining('File:'), findsNothing);
    _expectWrapped(tester);
    expect(tester.takeException(), isNull);
    await _png(tester, '2_phone_text');
  });

  testWidgets('a code file stays monospace and wraps', (tester) async {
    await _pumpApp(
      tester,
      const Size(1440, 900),
      _openButton('loader.py', _wrapped('loader.py', 'py', _code)),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.textContaining('File:'), findsNothing);
    final Text first = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('file-viewer-text')),
            matching: find.byType(Text),
          )
          .first,
    );
    expect(first.style?.fontFamily, 'monospace');
    _expectWrapped(tester, oneLine: 13 * 1.55);
    expect(tester.takeException(), isNull);
    await _png(tester, '3_desktop_code');
  });

  testWidgets('the composer chip opens the same dialog', (tester) async {
    final AttachedFile file = AttachedFile(
      id: 'f1',
      fileName: 'clipboard_text.txt',
      markdownContent: _wrapped('clipboard_text.txt', 'txt', _pasted),
      fileSizeBytes: _pasted.length,
    );
    await _pumpApp(
      tester,
      const Size(1440, 900),
      AttachmentPreviewBar(files: <AttachedFile>[file], onRemove: (_) {}),
    );
    // The chip's centre is under its remove button; the size badge is not.
    await tester.tap(find.text(formatBytes(_pasted.length)));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byKey(const ValueKey('file-viewer')), findsOneWidget);
    expect(find.textContaining('File:'), findsNothing);
    _expectWrapped(tester);
    expect(tester.takeException(), isNull);
    await _png(tester, '4_desktop_composer');
  });

  test('the wrapper of a plain-text file is taken off', () {
    expect(
      unwrapPlainTextFileMarkdown(_wrapped('a.txt', 'txt', 'one\n\ntwo')),
      'one\n\ntwo',
    );
    expect(unwrapPlainTextFileMarkdown('# A converted PDF\n\ntext'), isNull);
    expect(fileTextKindOf('clipboard_text.txt'), FileTextKind.prose);
    expect(fileTextKindOf('notes.md'), FileTextKind.markdown);
    expect(fileTextKindOf('main.dart'), FileTextKind.code);
  });
}
