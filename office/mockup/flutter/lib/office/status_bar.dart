import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../apps.dart';
import '../tokens.dart';
import 'common.dart';

const _left = {
  AppId.docs: ['Seite 1 von 3', '412 Wörter', 'Deutsch (Deutschland)'],
  AppId.sheets: ['Bereit', 'Deutsch (Deutschland)'],
  AppId.slides: ['Folie 2 von 6', 'Deutsch (Deutschland)'],
};

const _views = {
  AppId.docs: [
    (LucideIcons.bookOpen, 'Lesemodus'),
    (LucideIcons.fileText, 'Drucklayout'),
    (LucideIcons.globe, 'Weblayout'),
  ],
  AppId.sheets: [
    (LucideIcons.table, 'Normal'),
    (LucideIcons.fileText, 'Seitenlayout'),
  ],
  AppId.slides: [
    (LucideIcons.rectangleHorizontal, 'Normal'),
    (LucideIcons.layoutGrid, 'Foliensortierung'),
    (LucideIcons.presentation, 'Bildschirmpräsentation'),
  ],
};

const _activeView = {AppId.docs: 1, AppId.sheets: 0, AppId.slides: 0};

class StatusBar extends StatefulWidget {
  const StatusBar({super.key, required this.app});

  final AppId app;

  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  double zoom = 100;
  final slider = ShadSliderController(initialValue: 100);

  @override
  void dispose() {
    slider.dispose();
    super.dispose();
  }

  void _set(double z) {
    setState(() => zoom = z.clamp(10, 190));
    slider.value = zoom;
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final muted = xs(color: pal.mutedForeground);
    final views = _views[widget.app]!;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: pal.border)),
      ),
      child: halfPixelDown(
        Row(
          children: [
            for (final t in _left[widget.app]!) ...[
              Text(t, style: muted),
              const SizedBox(width: 16),
            ],
            Ico(
              LucideIcons.lock,
              size: 12,
              stroke: 2,
              color: pal.mutedForeground,
            ),
            const SizedBox(width: 6),
            Text('Ende-zu-Ende verschlüsselt', style: muted),
            const SizedBox(width: 16),
            Ico(
              LucideIcons.cloudCheck,
              size: 12,
              stroke: 2,
              color: pal.mutedForeground,
            ),
            const SizedBox(width: 6),
            Text('Offline verfügbar', style: muted),
            const Spacer(),
            for (var i = 0; i < views.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              IconBtn(
                views[i].$1,
                label: views[i].$2,
                size: 24,
                iconSize: 14,
                active: i == _activeView[widget.app],
              ),
            ],
            const VLine(height: 16, margin: 12),
            IconBtn(
              LucideIcons.minus,
              label: 'Verkleinern',
              size: 24,
              iconSize: 14,
              onTap: () => _set(zoom - 10),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 120,
              child: ShadSlider(
                controller: slider,
                min: 10,
                max: 190,
                trackHeight: 4,
                thumbRadius: 6,
                activeTrackColor: pal.primary,
                inactiveTrackColor: pal.muted,
                thumbColor: const Color(0xFFFFFFFF),
                thumbBorderColor: pal.primary,
                onChanged: (v) => setState(() => zoom = v),
              ),
            ),
            const SizedBox(width: 6),
            IconBtn(
              LucideIcons.plus,
              label: 'Vergrößern',
              size: 24,
              iconSize: 14,
              onTap: () => _set(zoom + 10),
            ),
            SizedBox(
              width: 40,
              child: Text(
                '${zoom.round()} %',
                textAlign: TextAlign.right,
                style: muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
