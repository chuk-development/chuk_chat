import 'package:flutter/material.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_toolbar_button.dart';

/// Version choices occupy a row in the layout. GTK never has to hide the
/// live page to make room for a popup over a native surface.
class ArtifactHistoryStrip extends StatelessWidget {
  const ArtifactHistoryStrip({
    super.key,
    required this.latest,
    required this.history,
    required this.selected,
    required this.onSelect,
    this.onCompare,
  });

  final ArtifactDocument latest;
  final List<ArtifactVersionSnapshot> history;
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback? onCompare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final de = Localizations.localeOf(context).languageCode == 'de';
    final dates = {
      for (final item in history) item.version: item.createdAt.toLocal(),
      latest.version: latest.updatedAt.toLocal(),
    };
    final versions = dates.keys.toList()..sort((a, b) => b.compareTo(a));
    final current = versions.indexOf(selected);
    final extent = PreviewToolbarButton.extent(context);
    final compare = de ? 'Versionen vergleichen' : 'Compare versions';
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.onSurface.withValues(alpha: .09),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: LayoutBuilder(
          builder: (_, size) {
            final showLabel = size.maxWidth >= 520;
            final reserve = onCompare == null
                ? 0.0
                : (showLabel ? 184.0 : extent);
            final available = size.maxWidth - reserve;
            // The selected version stays visible even on a narrow split. Page
            // through actual snapshot numbers, which need not be consecutive.
            final paginate = available < versions.length * 100;
            final room = available - (paginate ? extent * 2 : 0);
            final count = (room / 100).floor().clamp(1, versions.length);
            final start = (current - count ~/ 2).clamp(
              0,
              versions.length - count,
            );
            final end = start + count;
            return Row(
              children: [
                if (paginate)
                  PreviewToolbarButton(
                    icon: HugeIcons.arrowLeft02,
                    tooltip: de ? 'Neuere Version' : 'Newer version',
                    onPressed: current > 0
                        ? () => onSelect(versions[current - 1])
                        : null,
                  ),
                for (final version in versions.getRange(start, end))
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 140),
                      child: _VersionTile(
                        version: version,
                        date: dates[version] ?? latest.updatedAt.toLocal(),
                        selected: version == selected,
                        latest: version == latest.version,
                        onTap: () => onSelect(version),
                      ),
                    ),
                  ),
                if (paginate)
                  PreviewToolbarButton(
                    icon: HugeIcons.arrowRight01,
                    tooltip: de ? 'Ältere Version' : 'Older version',
                    onPressed: current < versions.length - 1
                        ? () => onSelect(versions[current + 1])
                        : null,
                  ),
                if (onCompare != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: reserve),
                    child: PreviewToolbarButton(
                      icon: HugeIcons.arrowDataTransferHorizontal,
                      tooltip: compare,
                      label: showLabel ? compare : null,
                      onPressed: onCompare,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _VersionTile extends StatelessWidget {
  const _VersionTile({
    required this.version,
    required this.date,
    required this.latest,
    required this.selected,
    required this.onTap,
  });

  final int version;
  final DateTime date;
  final bool latest;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);
    final de = Localizations.localeOf(context).languageCode == 'de';
    final title = latest
        ? (de ? 'Aktuell · v$version' : 'Latest · v$version')
        : 'Version $version';
    final time = loc.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context) || de,
    );
    final stamp = '${loc.formatShortMonthDay(date)} · $time';
    final on = theme.colorScheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Tooltip(
          message: '${loc.formatShortDate(date)} · $time',
          preferBelow: false,
          waitDuration: const Duration(milliseconds: 600),
          child: StateSurface(
            selected: selected,
            selectedColor: on.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(7),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            onTap: onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: on.withValues(alpha: selected ? 1 : .82),
                  ),
                ),
                LayoutBuilder(
                  builder: (_, size) => Text(
                    size.maxWidth >= 108 ? stamp : time,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: on.withValues(alpha: .63),
                      fontFeatures: const [FontFeature.tabularFigures()],
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
