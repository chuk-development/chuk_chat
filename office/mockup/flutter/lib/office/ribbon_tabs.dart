import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../tokens.dart';
import 'common.dart';

class RibbonTabs extends StatelessWidget {
  const RibbonTabs({
    super.key,
    required this.tabs,
    required this.active,
    required this.onSelect,
    required this.collapsed,
    required this.onToggleCollapsed,
  });

  final List<String> tabs;
  final String active;
  final ValueChanged<String> onSelect;
  final bool collapsed;
  final VoidCallback onToggleCollapsed;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: pal.border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tab in tabs)
            _Tab(label: tab, active: tab == active, onTap: () => onSelect(tab)),
          const Spacer(),
          Center(
            child: IconBtn(
              collapsed ? LucideIcons.chevronDown : LucideIcons.chevronUp,
              label: collapsed ? 'Menüband anzeigen' : 'Menüband reduzieren',
              onTap: onToggleCollapsed,
            ),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Hover(
      onTap: onTap,
      builder: (context, hovered) {
        final color = active || hovered ? pal.foreground : pal.mutedForeground;
        return Stack(
          alignment: Alignment.centerLeft,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  if (label == 'KI') ...[
                    Ico(LucideIcons.sparkles, size: 14, color: color),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: ts(13, weight: active ? 500 : 400, color: color),
                  ),
                ],
              ),
            ),
            if (active)
              Positioned(
                left: 10,
                right: 10,
                bottom: 0,
                height: 2,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.accent,
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
