import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../apps.dart';
import '../tokens.dart';
import 'common.dart';

class TitleBar extends StatelessWidget {
  const TitleBar({
    super.key,
    required this.app,
    required this.onAppChange,
    required this.dark,
    required this.onToggleTheme,
    required this.historyOpen,
    required this.onToggleHistory,
    required this.onShare,
  });

  final AppId app;
  final ValueChanged<AppId> onAppChange;
  final bool dark;
  final VoidCallback onToggleTheme;
  final bool historyOpen;
  final VoidCallback onToggleHistory;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final info = apps[app]!;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: pal.border)),
      ),
      child: halfPixelDown(
        Stack(
          alignment: Alignment.center,
          children: [
            Row(
              children: [
                // Left
                AppSwitch(app: app, onAppChange: onAppChange),
                const SizedBox(width: 8),
                const IconBtn(LucideIcons.save, label: 'Speichern (Strg+S)'),
                const IconBtn(LucideIcons.undo2, label: 'Rückgängig (Strg+Z)'),
                const IconBtn(LucideIcons.redo2, label: 'Wiederholen (Strg+Y)'),
                const SizedBox(width: 8),
                const VLine(height: 20),
                const SizedBox(width: 8 + 4),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: info.docName,
                        style: ts(13, weight: 500, color: pal.foreground),
                      ),
                      TextSpan(
                        text: info.ext,
                        style: ts(13, color: pal.mutedForeground),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 20,
                  child: ShadBadge.raw(
                    variant: ShadBadgeVariant.outline,
                    shape: StadiumBorder(side: BorderSide(color: pal.border)),
                    backgroundColor: const Color(0x00000000),
                    hoverBackgroundColor: const Color(0x00000000),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Ico(
                          LucideIcons.lock,
                          size: 12,
                          stroke: 2,
                          color: pal.foreground,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Ende-zu-Ende',
                          style: ts(
                            11,
                            lh: 16,
                            weight: 500,
                            color: pal.foreground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Ico(
                  LucideIcons.cloudCheck,
                  size: 14,
                  color: pal.mutedForeground,
                ),
                const SizedBox(width: 6),
                Text('Gespeichert', style: xs(color: pal.mutedForeground)),
                const Spacer(),
                // Right
                const SizedBox(
                  width: 28 + 22 + 22,
                  height: 28,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 44,
                        child: Tip(label: 'KI', child: AiAvatar(ring: true)),
                      ),
                      Positioned(
                        left: 22,
                        child: Tip(
                          label: 'Jonas Keller',
                          child: PersonAvatar('JK', ring: true),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        child: Tip(
                          label: 'Anna Berg',
                          child: PersonAvatar('AB', ring: true),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4 + 8),
                const IconBtn(
                  LucideIcons.messageSquare,
                  label: 'Kommentare',
                  size: 32,
                ),
                const SizedBox(width: 2),
                IconBtn(
                  LucideIcons.history,
                  label: 'Versionsverlauf',
                  size: 32,
                  active: historyOpen,
                  onTap: onToggleHistory,
                ),
                const SizedBox(width: 2),
                IconBtn(
                  dark ? LucideIcons.sun : LucideIcons.moon,
                  label: dark ? 'Helles Design' : 'Dunkles Design',
                  size: 32,
                  onTap: onToggleTheme,
                ),
                const SizedBox(width: 8),
                Btn(
                  'Teilen',
                  icon: LucideIcons.share2,
                  height: 32,
                  padX: 10,
                  onTap: onShare,
                ),
              ],
            ),
            // Center: search
            const _Search(),
          ],
        ),
      ),
    );
  }
}

class _Search extends StatelessWidget {
  const _Search();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return SizedBox(
      width: 320,
      height: 32,
      child: ShadInput(
        placeholder: Text(
          'Suchen (Strg+F)',
          style: ts(13, lh: 20, color: pal.mutedForeground),
        ),
        style: ts(13, lh: 20, color: pal.foreground),
        padding: const EdgeInsets.fromLTRB(9, 5, 6, 5),
        crossAxisAlignment: CrossAxisAlignment.center,
        gap: 8,
        decoration: ShadDecoration(
          color: pal.dark
              ? Color.alphaBlend(pal.inputBg, pal.background)
              : pal.background,
          border: ShadBorder.all(
            color: pal.border,
            radius: BorderRadius.circular(8),
            width: 1,
          ),
          focusedBorder: ShadBorder.all(
            color: pal.ring,
            radius: BorderRadius.circular(8),
            width: 1,
          ),
          disableSecondaryBorder: true,
          shadows: kShadowXs,
        ),
        constraints: const BoxConstraints.tightFor(height: 32),
        leading: Ico(LucideIcons.search, size: 16, color: pal.mutedForeground),
        trailing: Container(
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: pal.muted,
            border: Border.all(color: pal.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            'Strg F',
            style: ts(11, lh: 16, weight: 500, color: pal.mutedForeground),
          ),
        ),
      ),
    );
  }
}

/// App tile 28x28 with a dropdown to switch between the three apps.
class AppSwitch extends StatefulWidget {
  const AppSwitch({super.key, required this.app, required this.onAppChange});

  final AppId app;
  final ValueChanged<AppId> onAppChange;

  @override
  State<AppSwitch> createState() => _AppSwitchState();
}

class _AppSwitchState extends State<AppSwitch> {
  final controller = ShadPopoverController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final info = apps[widget.app]!;
    return ShadPopover(
      controller: controller,
      anchor: const ShadAnchor(offset: Offset(0, 4)),
      padding: const EdgeInsets.all(4),
      effects: const [],
      shadows: kShadowMd,
      decoration: ShadDecoration(
        color: pal.background,
        border: ShadBorder.all(
          color: pal.border,
          radius: BorderRadius.circular(8),
          width: 1,
        ),
        disableSecondaryBorder: true,
      ),
      popover: (context) => Office(
        pal: pal,
        accent: info.accent,
        child: SizedBox(
          width: 190,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final id in AppId.values)
                _MenuItem(
                  info: apps[id]!,
                  checked: id == widget.app,
                  onTap: () {
                    controller.hide();
                    widget.onAppChange(id);
                  },
                ),
            ],
          ),
        ),
      ),
      child: Tip(
        label: 'App wechseln',
        child: Hover(
          onTap: controller.toggle,
          builder: (context, _) => Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: info.accent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Ico(
              info.icon,
              size: 16,
              stroke: 2,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.info,
    required this.checked,
    required this.onTap,
  });

  final AppInfo info;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Hover(
      onTap: onTap,
      builder: (context, hovered) => Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: hovered ? pal.accent : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: info.accent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Ico(
                info.icon,
                size: 14,
                stroke: 2,
                color: const Color(0xFFFFFFFF),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                info.label,
                textAlign: TextAlign.left,
                style: ts(13, color: pal.foreground),
              ),
            ),
            if (checked)
              Ico(
                LucideIcons.check,
                size: 16,
                stroke: 2,
                color: pal.foreground,
              ),
          ],
        ),
      ),
    );
  }
}
