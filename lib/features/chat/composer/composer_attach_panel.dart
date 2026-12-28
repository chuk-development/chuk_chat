/// What the plus button of the phone composer opens (CHAT-448).
///
/// The three things people attach are three big tiles in thumb reach:
/// camera, photos, files. Everything else is a row under them. The panel is
/// a composer panel ([showComposerPanel]), so it has the place and the width
/// of the model menu and of the Sidekick menu.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/composer/composer_targets.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// One choice of the panel: a tile in the top row or a row under it.
class ComposerAttachOption<T> {
  const ComposerAttachOption({
    required this.value,
    required this.icon,
    required this.label,
    this.detail,
    this.enabled = true,
  });

  final T value;
  final IconData icon;
  final String label;

  /// The current value, at the end of a row ("Work").
  final String? detail;
  final bool enabled;
}

/// The panel. Pops the picked value.
class ComposerAttachPanel<T> extends StatelessWidget {
  const ComposerAttachPanel({
    super.key,
    required this.tiles,
    this.rows = const <Never>[],
    this.note,
  });

  final List<ComposerAttachOption<T>> tiles;
  final List<ComposerAttachOption<T>> rows;

  /// Says why a tile is off ("This model cannot see pictures").
  final String? note;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? note = this.note;
    return ComposerPanelBody(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: kComposerPanelInset),
          child: Row(
            children: <Widget>[
              for (int i = 0; i < tiles.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: _tile(context, theme, tiles[i])),
              ],
            ],
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.m3.onSurfaceVariant,
              ),
            ),
          ),
        if (rows.isNotEmpty) const SizedBox(height: 6),
        for (final ComposerAttachOption<T> row in rows)
          ComposerPanelRow(
            leading: AppIcon(
              row.icon,
              size: 20,
              color: theme.colorScheme.onSurface,
            ),
            label: row.label,
            enabled: row.enabled,
            trailing: switch (row.detail) {
              final String detail => ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.m3.onSurfaceVariant,
                  ),
                ),
              ),
              null => null,
            },
            onTap: () => Navigator.of(context).pop(row.value),
          ),
      ],
    );
  }

  Widget _tile(
    BuildContext context,
    ThemeData theme,
    ComposerAttachOption<T> tile,
  ) {
    final Color fg = theme.colorScheme.onSurface.withValues(
      alpha: tile.enabled ? 1 : 0.38,
    );
    return Semantics(
      button: true,
      enabled: tile.enabled,
      child: StateSurface(
        // The panel's corner less the inset, so the curves are concentric.
        borderRadius: BorderRadius.circular(
          innerRadius(kRadiusXxl, kComposerPanelInset),
        ),
        color: composerTargetFill(theme),
        enabled: tile.enabled,
        squeeze: true,
        minHeight: 84,
        onTap: tile.enabled
            ? () => Navigator.of(context).pop(tile.value)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              AppIcon(tile.icon, size: 26, color: fg),
              const SizedBox(height: 8),
              Text(
                tile.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
