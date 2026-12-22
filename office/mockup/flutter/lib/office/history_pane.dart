import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../tokens.dart';
import 'ai_pane.dart';
import 'common.dart';

class _Entry {
  const _Entry(
    this.who,
    this.time,
    this.summary, {
    this.initials,
    this.ai = false,
    this.selected = false,
  });

  final String who;
  final String? initials;
  final bool ai;
  final String time;
  final String summary;
  final bool selected;
}

const _groups = [
  (
    'Heute',
    [
      _Entry(
        'KI',
        '18:42',
        'Preisteil gekürzt (3 Änderungen)',
        ai: true,
        selected: true,
      ),
      _Entry('Du', '18:30', 'Abschnitt Leistungen ergänzt', initials: 'DU'),
      _Entry('Anna Berg', '16:05', 'Kommentar zu den Preisen', initials: 'AB'),
    ],
  ),
  (
    'Gestern',
    [
      _Entry(
        'Jonas Keller',
        '14:12',
        'Dokument aus Word importiert',
        initials: 'JK',
      ),
    ],
  ),
];

class HistoryPane extends StatelessWidget {
  const HistoryPane({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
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
            icon: LucideIcons.history,
            title: 'Versionsverlauf',
            onClose: onClose,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var g = 0; g < _groups.length; g++) ...[
                    if (g > 0) const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 8,
                        right: 8,
                        bottom: 4,
                      ),
                      child: Text(
                        _groups[g].$1,
                        style: ts(11, color: pal.mutedForeground),
                      ),
                    ),
                    for (final e in _groups[g].$2) ...[
                      const SizedBox(height: 2),
                      _EntryRow(e),
                    ],
                  ],
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: pal.border)),
            ),
            child: const Row(
              children: [
                Expanded(
                  child: Btn('Diese Version wiederherstellen', expand: true),
                ),
                SizedBox(width: 8),
                Btn('Vergleichen', outline: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow(this.e);

  final _Entry e;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Hover(
      onTap: () {},
      builder: (context, hovered) => Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: e.selected || hovered ? pal.accent : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            if (e.ai)
              const AiAvatar(size: 24, iconSize: 12)
            else
              PersonAvatar(e.initials!, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        e.who,
                        style: ts(
                          13,
                          lh: 20,
                          weight: 500,
                          color: pal.foreground,
                        ),
                      ),
                      if (e.ai) ...[
                        const SizedBox(width: 8),
                        Container(
                          height: 16,
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: pal.background,
                            border: Border.all(color: pal.border),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'KI',
                            style: ts(
                              10,
                              lh: 10,
                              weight: 500,
                              color: pal.foreground,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      Text(e.time, style: xs(color: pal.mutedForeground)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    e.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: xs(color: pal.mutedForeground),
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
