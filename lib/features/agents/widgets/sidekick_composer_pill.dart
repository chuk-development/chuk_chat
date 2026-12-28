/// Who you are talking to, inside the composer (CHAT-447).
///
/// The phone's Sidekicks half had a title strip under the switch. It is gone,
/// as the Chats half lost its own. The composer names the Sidekick now, in
/// the place where a chat names its model:
///
/// ```
/// ( + ) ( face  Cloud computer v )                ( mic ) ( send )
/// ```
///
/// A tap opens the panel: the Sidekick with the way into its settings, what
/// people need most (schedules, files, screen), and the other Sidekicks and
/// groups to switch to. A long press goes to the settings directly.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/composer/composer_targets.dart';
import 'package:chuk_chat/features/chat/screens/swipe_chat_pager.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// One thing the panel offers for the place in view.
class SidekickPanelAction {
  const SidekickPanelAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// The most other places the panel lists. The sidebar has them all.
const int kSidekickPanelPlaces = 4;

/// The size of the face in the pill.
const double _kPillFace = 28;

class SidekickComposerPill extends StatelessWidget {
  const SidekickComposerPill({
    super.key,
    required this.place,
    required this.frame,
    required this.onSettings,
    this.actions = const <SidekickPanelAction>[],
    this.others = const <SwipeChatEntry>[],
    this.onSelect,
  });

  /// The Sidekick or the group in view: its face and its name.
  final SwipeChatEntry place;

  /// The composer box: the panel opens above it, at its width.
  final GlobalKey frame;

  /// Opens the settings of [place].
  final VoidCallback onSettings;

  final List<SidekickPanelAction> actions;

  /// The other places, in roster order.
  final List<SwipeChatEntry> others;
  final ValueChanged<String>? onSelect;

  Future<void> _open(BuildContext context) async {
    final VoidCallback? pick = await showComposerPanel<VoidCallback>(
      context,
      frame: frame,
      panel: _SidekickPanel(pill: this),
    );
    if (context.mounted) pick?.call();
  }

  @override
  Widget build(BuildContext context) {
    // A new place cross-fades in: with no strip on top, this is what says
    // that a swipe landed on another Sidekick.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: <Widget>[...previous, ?current],
      ),
      child: ComposerPill(
        key: ValueKey<String>('sidekick_pill_${place.id}'),
        semanticsId: 'sidekick_pill',
        leadingInset: 6,
        leading: SizedBox.square(
          dimension: _kPillFace,
          child: FittedBox(child: place.leading),
        ),
        label: place.title,
        onTap: () => unawaited(_open(context)),
        onLongPress: onSettings,
      ),
    );
  }
}

class _SidekickPanel extends StatelessWidget {
  const _SidekickPanel({required this.pill});

  final SidekickComposerPill pill;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations? l = AppLocalizations.of(context);
    final ValueChanged<String>? onSelect = pill.onSelect;
    final List<SwipeChatEntry> others = onSelect == null
        ? const <SwipeChatEntry>[]
        : pill.others.take(kSidekickPanelPlaces).toList(growable: false);
    void close(VoidCallback then) =>
        Navigator.of(context).pop<VoidCallback>(then);

    return ComposerPanelBody(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: kComposerPanelInset),
          child: StateSurface(
            key: const ValueKey<String>('sidekick_panel_settings'),
            borderRadius: BorderRadius.circular(
              innerRadius(kRadiusXxl, kComposerPanelInset),
            ),
            color: composerTargetFill(theme),
            padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
            onTap: () => close(pill.onSettings),
            child: Row(
              children: <Widget>[
                SizedBox.square(
                  dimension: 44,
                  child: FittedBox(child: pill.place.leading),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        pill.place.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l?.settings ?? 'Settings',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.m3.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                AppIcon(
                  Icons.chevron_right,
                  size: 20,
                  color: theme.m3.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        if (pill.actions.isNotEmpty) const SizedBox(height: 6),
        for (final SidekickPanelAction action in pill.actions)
          ComposerPanelRow(
            leading: AppIcon(
              action.icon,
              size: 20,
              color: theme.colorScheme.onSurface,
            ),
            label: action.label,
            onTap: () => close(action.onTap),
          ),
        if (others.isNotEmpty && onSelect != null) ...<Widget>[
          const ComposerPanelDivider(),
          for (final SwipeChatEntry other in others)
            ComposerPanelRow(
              key: ValueKey<String>('sidekick_panel_${other.id}'),
              // The face is centred on the icon column; the label stays in
              // line with the rows above.
              leading: SizedBox.square(
                dimension: 28,
                child: FittedBox(child: other.leading),
              ),
              label: other.title,
              trailing: other.unread
                  ? Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                    )
                  : null,
              onTap: () => close(() => onSelect(other.id)),
            ),
        ],
      ],
    );
  }
}
