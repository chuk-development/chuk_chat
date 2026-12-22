import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../tokens.dart';
import 'common.dart';
import 'slides_content.dart';

const _notesH = 96.0;
const _gap = 32.0;

class SlidesView extends StatelessWidget {
  const SlidesView({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final accent = context.accent;
    return ColoredBox(
      color: pal.canvas,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Thumbnail rail
          Container(
            width: 200,
            decoration: BoxDecoration(
              color: pal.background,
              border: Border(right: BorderSide(color: pal.border)),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(
                top: 12,
                bottom: 12,
                left: 6,
                right: 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < slideCount; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: SizedBox(
                            width: 12,
                            child: Text(
                              '${i + 1}',
                              textAlign: TextAlign.right,
                              style: xs(
                                weight: i == 1 ? 500 : 400,
                                color: i == 1
                                    ? pal.foreground
                                    : pal.mutedForeground,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: i == 1 ? accent : pal.border,
                            ),
                            boxShadow: i == 1
                                ? [BoxShadow(color: accent, spreadRadius: 2)]
                                : null,
                          ),
                          child: SlideRender(index: i, width: 166),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          // Stage + notes
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final availW = c.maxWidth - _gap * 2;
                      final availH = c.maxHeight - _gap * 2;
                      final w = math
                          .min(availW, availH * 16 / 9)
                          .floorToDouble();
                      // The web centers the 459px slide at y.5 and snaps it down.
                      return Center(
                        child: halfPixelDown(
                          DecoratedBox(
                            // shadow-sm + ring-1 ring-black/5
                            decoration: const BoxDecoration(
                              boxShadow: [
                                BoxShadow(
                                  color: Color(0x0D000000),
                                  spreadRadius: 1,
                                ),
                                ...kShadowSm,
                              ],
                            ),
                            child: SlideRender(
                              index: 1,
                              width: w,
                              selected: true,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(
                    left: 32,
                    right: 32,
                    bottom: 16,
                  ),
                  child: Container(
                    height: _notesH,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    alignment: Alignment.topLeft,
                    decoration: BoxDecoration(
                      color: pal.background,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: pal.border),
                    ),
                    child: Text(
                      'Klicken Sie, um Notizen hinzuzufügen',
                      style: ts(13, color: pal.mutedForeground),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
