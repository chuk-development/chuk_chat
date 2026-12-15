// lib/features/chat/messages/reaction_popover.dart
//
// Desktop: the reaction choice as a small popover at the pointer, like a
// desktop messenger. No scrim, no blur, no copy of the message: the phone's
// long-press menu (messenger_context_menu.dart) is for Android and iOS only
// (owner, 2026-12-05).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/widgets/menu_tile_group.dart';
import 'package:chuk_chat/features/chat/messages/messenger_context_menu.dart'
    show kMessengerReactions;

/// The popover's size: [_kColumns] emoji per row, [_kCell] pixels each.
const int _kColumns = 8;
const double _kCell = 40;
const double _kPad = 6;

/// Shows the reactions next to [position] (global) and completes with the
/// chosen emoji, or null when the user clicks away or presses Escape.
Future<String?> showReactionPopover({
  required BuildContext context,
  required Offset position,
  String? current,
}) {
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120),
    transitionBuilder: (context, animation, secondary, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      child: child,
    ),
    pageBuilder: (context, _, _) {
      final Size screen = MediaQuery.sizeOf(context);
      final int rows = (kMessengerReactions.length / _kColumns).ceil();
      final Size size = Size(
        _kColumns * _kCell + 2 * _kPad,
        rows * _kCell + 2 * _kPad,
      );
      final Offset at = reactionPopoverOrigin(
        pointer: position,
        size: size,
        screen: screen,
      );
      final ColorScheme scheme = Theme.of(context).colorScheme;
      return Stack(
        children: [
          Positioned(
            left: at.dx,
            top: at.dy,
            child: Material(
              key: const ValueKey<String>('reaction-popover'),
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(kMenuOuterRadius),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(_kPad),
                child: SizedBox(
                  width: _kColumns * _kCell,
                  child: Wrap(
                    children: [
                      for (final String emoji in kMessengerReactions)
                        Semantics(
                          label: 'React $emoji',
                          selected: current == emoji,
                          button: true,
                          child: StateSurface(
                            borderRadius: BorderRadius.circular(_kCell / 2),
                            selected: current == emoji,
                            selectedColor: scheme.primary.withValues(
                              alpha: 0.14,
                            ),
                            onTap: () => Navigator.of(context).pop(emoji),
                            child: SizedBox(
                              width: _kCell,
                              height: _kCell,
                              child: Center(
                                child: Text(
                                  emoji,
                                  style: const TextStyle(fontSize: 22),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Where the popover's top-left corner goes: above the pointer, centred on
/// it, and always fully inside [screen] with an 8 px margin. Below the
/// pointer when there is no room above.
@visibleForTesting
Offset reactionPopoverOrigin({
  required Offset pointer,
  required Size size,
  required Size screen,
}) {
  const double margin = 8;
  const double gap = 8;
  final double maxLeft = math.max(margin, screen.width - size.width - margin);
  final double left = (pointer.dx - size.width / 2).clamp(margin, maxLeft);
  double top = pointer.dy - size.height - gap;
  if (top < margin) top = pointer.dy + gap;
  final double maxTop = math.max(margin, screen.height - size.height - margin);
  return Offset(left, top.clamp(margin, maxTop));
}
