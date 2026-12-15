// Build with flutter build linux --release -t lib/dev/offer_preview_main.dart
// Run the binary with CHUK_MULTI_INSTANCE=1 and a Markdown file argument.
// One ### title, subtitle, blank line and GFM table (shop, offer, until, price).
// Optional offline favicons sit beside the file as <domain>.png.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chuk_chat/dev/offer_table.dart';
import 'package:chuk_chat/widgets/chuk_table.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final file = File(args.single);
  final source = await file.readAsString();
  WindowManager.instance.getCurrent()
    ?..title = 'Chuk Chat · Tabellenvergleich'
    ..setSize(const Size(1520, 940).toNative(), false)
    ..center();
  runApp(OfferPreview(source: source, directory: file.parent));
}

class OfferPreview extends StatefulWidget {
  const OfferPreview({
    super.key,
    required this.source,
    required this.directory,
  });

  final String source;
  final Directory directory;

  @override
  State<OfferPreview> createState() => _OfferPreviewState();
}

class _OfferPreviewState extends State<OfferPreview> {
  int selected = 0;
  late final lines = widget.source.trim().split(RegExp(r'\r?\n'));
  late final start = lines.indexWhere((s) => s.startsWith('|'));
  late final end =
      start + lines.skip(start).takeWhile((s) => s.startsWith('|')).length;
  late final table = parseTable(lines.sublist(start, end));
  late final heading = lines.indexWhere((s) => s.startsWith('### '));

  void choose(int i) => setState(() => selected = i);

  @override
  Widget build(BuildContext context) {
    const keys = [
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ];
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'Inter',
        scaffoldBackgroundColor: const Color(0xff141516),
        colorScheme: const ColorScheme.dark(primary: accent),
      ),
      home: CallbackShortcuts(
        bindings: {
          for (final (i, key) in keys.indexed)
            SingleActivator(key): () => choose(i),
          const SingleActivator(LogicalKeyboardKey.escape): () => choose(0),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  _toolbar(),
                  const Divider(height: 1, color: rule),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final data = start < 0 ? null : table;
                          if (data == null ||
                              data.columnCount != 4 ||
                              heading < 0 ||
                              heading >= start) {
                            return const Text(
                              'Bitte eine Markdown-Tabelle mit Überschrift und vier Spalten öffnen.',
                            );
                          }
                          final single = selected != 0;
                          final width = !single && box.maxWidth >= 1320
                              ? (box.maxWidth - 32) / 2
                              : box.maxWidth;
                          return Center(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 32,
                              runSpacing: 22,
                              children: [
                                for (final layout in OfferLayout.values)
                                  if (!single || layout.index + 1 == selected)
                                    SizedBox(
                                      width: width.clamp(0.0, 720.0),
                                      child: _answer(layout, data, single),
                                    ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final (i, label) in [
          'Alle',
          for (final view in OfferLayout.values) view.label,
        ].indexed)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: selected == i ? const Color(0xff251d13) : ink,
              backgroundColor: selected == i ? accent : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            onPressed: () => choose(i),
            child: Text('$i  $label'),
          ),
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.source));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Markdown kopiert'),
                    duration: Duration(seconds: 1),
                  ),
                );
              }
            },
            child: const Text('Markdown kopieren'),
          ),
        ),
      ],
    ),
  );

  Widget _answer(OfferLayout layout, ParsedTable data, bool single) {
    final before = lines.take(heading).join('\n').trim();
    final after = lines.skip(end).join('\n').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!single)
          TextButton(
            onPressed: () => choose(layout.index + 1),
            child: Text('${layout.index + 1}   ${layout.label}  ↗'),
          ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xff222425),
            borderRadius: BorderRadius.circular(20),
          ),
          child: DefaultTextStyle(
            style: const TextStyle(
              fontFamily: 'Inter',
              color: ink,
              fontSize: 14,
              height: 1.4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (single && before.isNotEmpty) ...[
                  Text(before, style: const TextStyle(fontSize: 16)),
                  const SizedBox(height: 20),
                ],
                Text(
                  lines[heading].substring(4),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                  ),
                ),
                Text(
                  lines.sublist(heading + 1, start).join(' ').trim(),
                  style: const TextStyle(color: muted),
                ),
                const SizedBox(height: 12),
                OfferTable(
                  table: data,
                  layout: layout,
                  iconDirectory: widget.directory,
                ),
                if (single && after.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(after, style: const TextStyle(fontSize: 16)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
