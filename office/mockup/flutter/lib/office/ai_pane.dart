import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../apps.dart';
import '../tokens.dart';
import 'common.dart';
import 'ribbon/primitives.dart';
import 'slides_content.dart';

class _Script {
  const _Script({
    required this.user,
    required this.answer,
    required this.tools,
    this.renderSlide = false,
  });

  final String user;
  final String answer;
  final List<(String, String)> tools;
  final bool renderSlide;
}

const _scripts = {
  AppId.docs: _Script(
    user: 'Kürze den Preisteil und füge eine Zahlungsbedingung hinzu.',
    answer:
        'Ich habe den Abschnitt „Preise“ gestrafft und eine klare Zahlungsbedingung ergänzt: 50 % bei Auftrag, 50 % '
        'nach Abnahme. Die Änderungen sind im Dokument markiert.',
    tools: [
      ('doc_replace_block', 'b12'),
      ('doc_insert_after', 'b14'),
      ('doc_replace_block', 'b15'),
    ],
  ),
  AppId.sheets: _Script(
    user: 'Füge eine Spalte mit der Marge in Prozent hinzu.',
    answer:
        'Spalte E zeigt jetzt die Marge je Monat als Gewinn geteilt durch Umsatz. Zeile 14 enthält die Marge für das '
        'ganze Jahr.',
    tools: [
      ('sheet_set_cells', 'E1:E13'),
      ('sheet_format', 'E2:E13'),
      ('sheet_set_cells', 'E14'),
    ],
  ),
  AppId.slides: _Script(
    user: 'Mach aus Folie 2 eine Roadmap mit drei Spalten.',
    answer: 'Folie 2 hat jetzt einen neuen Titel und drei Spalten für Q1, Q2 und Q3/Q4 auf einer Zeitleiste.',
    tools: [
      ('slide_set_element', 'title'),
      ('slide_add_element', 'col-1..3'),
      ('slide_render', '2'),
    ],
    renderSlide: true,
  ),
};

/// Header 44px of a side pane.
class PaneHeader extends StatelessWidget {
  const PaneHeader({
    super.key,
    required this.icon,
    required this.title,
    this.onClose,
    this.extra = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback? onClose;
  final bool extra;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 16, right: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: pal.border)),
      ),
      child: halfPixelDown(
        Row(
          children: [
            Ico(icon, size: 16, color: pal.foreground),
            const SizedBox(width: 8),
            Text(title, style: ts(13, weight: 600, color: pal.foreground)),
            const Spacer(),
            if (extra) ...[
              const IconBtn(LucideIcons.ellipsis, label: 'Weitere Optionen'),
              const SizedBox(width: 2),
            ],
            IconBtn(LucideIcons.x, label: 'Schließen', onTap: onClose),
          ],
        ),
      ),
    );
  }
}

class _ChangeCard extends StatelessWidget {
  const _ChangeCard(this.script);

  final _Script script;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final divider = BorderSide(color: pal.border);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: pal.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(border: Border(bottom: divider)),
            child: Text(
              '${script.tools.length} Änderungen vorgeschlagen',
              style: ts(13, weight: 500, color: pal.foreground),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < script.tools.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  Row(
                    children: [
                      const SizedBox.square(
                        dimension: 16,
                        child: Center(
                          child: Ico(
                            LucideIcons.check,
                            size: 14,
                            stroke: 2.25,
                            color: kGreen,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        script.tools[i].$1,
                        style: xs(mono: true, color: pal.foreground),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        script.tools[i].$2,
                        style: xs(mono: true, color: pal.mutedForeground),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (script.renderSlide)
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 12, bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: pal.border),
                  ),
                  child: const SlideRender(index: 1, width: 120),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(border: Border(top: divider)),
            child: const Row(
              children: [
                Btn('Alle übernehmen'),
                SizedBox(width: 8),
                Btn('Ablehnen', outline: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Container(
        decoration: BoxDecoration(
          color: pal.dark
              ? Color.alphaBlend(pal.inputBg, pal.background)
              : pal.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: pal.border),
          boxShadow: kShadowXs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 50,
              child: ShadTextarea(
                placeholder: Text(
                  'Frag die KI oder beschreibe eine Änderung …',
                  style: ts(13, lh: 20, color: pal.mutedForeground),
                ),
                style: ts(13, lh: 20, color: pal.foreground),
                // Height of the text area only; the 10px top padding
                // comes on top. 40 + 10 fills the 50px box exactly.
                minHeight: 40,
                maxHeight: 40,
                resizable: false,
                padding: const EdgeInsets.only(left: 12, right: 12, top: 10),
                decoration: const ShadDecoration(
                  border: ShadBorder.none,
                  focusedBorder: ShadBorder.none,
                  disableSecondaryBorder: true,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(
                left: 6,
                right: 6,
                top: 4,
                bottom: 6,
              ),
              child: Row(
                children: [
                  const IconBtn(LucideIcons.paperclip, label: 'Datei anhängen'),
                  const SizedBox(width: 4),
                  const RibbonSelect(
                    label: 'Modell',
                    value: 'GLM 5.3 Flash',
                    options: ['GLM 5.3 Flash', 'DeepSeek V4.1 Flash'],
                    width: 0,
                    borderless: true,
                    gap: 4,
                  ),
                  const Spacer(),
                  Tip(
                    label: 'Senden',
                    child: Hover(
                      onTap: () {},
                      builder: (context, hovered) => Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: hovered
                              ? pal.primary.withValues(alpha: 0.9)
                              : pal.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Ico(
                          LucideIcons.arrowUp,
                          size: 16,
                          stroke: 2,
                          color: pal.primaryForeground,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AiPane extends StatelessWidget {
  const AiPane({super.key, required this.app, required this.onClose});

  final AppId app;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final s = _scripts[app]!;
    return Container(
      width: 360,
      decoration: BoxDecoration(
        color: pal.background,
        border: Border(left: BorderSide(color: pal.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PaneHeader(
            icon: LucideIcons.sparkles,
            title: 'KI-Assistent',
            onClose: onClose,
            extra: true,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Heute, 18:41',
                    textAlign: TextAlign.center,
                    style: ts(11, color: pal.mutedForeground),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: (360 - 1 - 32) * 0.85,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: pal.muted,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          s.user,
                          style: ts(13, lh: 20, color: pal.foreground),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AiAvatar(size: 24, iconSize: 12),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                s.answer,
                                style: ts(13, lh: 20, color: pal.foreground),
                              ),
                            ),
                            const SizedBox(height: 12),
                            _ChangeCard(s),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const _Composer(),
        ],
      ),
    );
  }
}
