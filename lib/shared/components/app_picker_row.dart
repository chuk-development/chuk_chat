// lib/shared/components/app_picker_row.dart
//
// One row of a picker: something to choose from a list. docs/DESIGN.md §2.3.
//
// An action in a menu is a MenuActionRow. This row is a choice.

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/components/app_search_field.dart'
    show appTouchDensity;
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// Side of the leading slot of a picker row.
const double kAppPickerLeading = 24;

class AppPickerRow extends StatelessWidget {
  const AppPickerRow({
    super.key,
    required this.label,
    this.subtitle,
    this.icon,
    this.leading,
    this.trailing,
    this.selected = false,
    this.onTap,
    this.maxLines = 1,
  });

  final String label;

  /// The quiet second line: a price, a date, a hint.
  final String? subtitle;

  /// A glyph in the leading slot, in the quiet colour.
  final IconData? icon;

  /// Replaces [icon]: a logo tile, a face. It gets a box of
  /// [kAppPickerLeading].
  final Widget? leading;

  /// In front of the check: a badge, a second target.
  final Widget? trailing;
  final bool selected;
  final VoidCallback? onTap;

  /// Lines of the label.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final MaterialYouTokens m3 = theme.m3;
    final bool touch = appTouchDensity(context);
    // The chosen row is the one the eye must find, so its label keeps the
    // full text colour. `onSelection` can be a grey accent, and a grey label
    // on a grey pill reads as a row that is switched off.
    final Color ink =
        !selected ||
            contrastRatio(theme.colorScheme.onSurface, m3.selection) >= 4.5
        ? theme.colorScheme.onSurface
        : m3.onSelection;
    final Widget? lead =
        leading ??
        (icon == null
            ? null
            : AppIcon(
                icon,
                size: 20,
                color: selected ? ink : m3.onSurfaceVariant,
              ));
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: StateSurface(
        borderRadius: BorderRadius.circular(kRadiusLg),
        selected: selected,
        selectedColor: m3.selection,
        onTap: onTap,
        minHeight: touch ? 52 : 44,
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: touch ? 8 : 6),
        child: Row(
          children: <Widget>[
            if (lead != null) ...<Widget>[
              SizedBox.square(
                dimension: kAppPickerLeading,
                child: Center(child: lead),
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: touch ? 16 : 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: ink,
                    ),
                  ),
                  if (subtitle case final String text)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: selected
                              ? ink.withValues(alpha: 0.82)
                              : m3.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing case final Widget end) ...<Widget>[
              const SizedBox(width: 12),
              end,
            ],
            if (selected) ...<Widget>[
              const SizedBox(width: 12),
              AppIcon(Icons.check, size: 20, color: ink),
            ],
          ],
        ),
      ),
    );
  }
}
