/// The phone's top chrome in the Agents build: the same top row in every
/// half, so a switch between the halves does not move the switch.
///
/// ```
/// [ menu ]   [ Home | Chats | Sidekicks ]   [ + ]    row, 48 px
/// ( face  Title ••• )                      [ ... ]   pill row, 56 px
/// ```
///
/// Owner, 2026-11-13: the switch stays on top in every place, also over a
/// conversation; it is not in the sidebar. The menu chip opens the sidebar:
/// the list of chats or Sidekicks, each with its last line and its unread
/// mark. A dot on the chip says that something in that list is unread. In
/// the Sidekicks half the pill names the Sidekick in view and is where the
/// thumb swipes to the next one (it drives [SwipeChatPager]). Home and the
/// Chats half have no pill row (owner, 2026-12-19: the round button is the
/// one new-chat entry). The bar lies over the chat: the page colour holds it
/// down behind the chips and fades out under them.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/screens/chat_title_strip.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

/// Space above the row inside the safe area.
const double kMobileTopBarRowTop = 8;

/// Height of the row (the press reach of the 42 px chips).
const double kMobileTopBarRow = 48;

/// Gap between the row and the pill row.
const double kMobileTopBarGap = 6;

/// Space under the bar before the chat may start.
const double kMobileTopBarBottom = 8;

/// The height of the whole bar under the safe area: what a chat below it
/// passes as its `topInset` (plus `MediaQuery.viewPaddingOf(context).top`).
const double kMobileTopBarHeight =
    kMobileTopBarRowTop +
    kMobileTopBarRow +
    kMobileTopBarGap +
    kChatTitleStripHeight +
    kMobileTopBarBottom;

/// The height of the bar without a pill row (Home, the Chats half).
const double kMobileTopBarRowOnlyHeight =
    kMobileTopBarRowTop + kMobileTopBarRow + kMobileTopBarBottom;

/// The bar: the menu chip, the [centre] (the mode switch) and the add
/// button; under them the [strip] and the "..." chip.
class MobileTopBar extends StatelessWidget {
  const MobileTopBar({
    super.key,
    required this.onMenu,
    required this.centre,
    required this.onAdd,
    this.strip,
    this.menuBadge = false,
    this.menuTooltip = 'Menu',
    this.addTooltip = 'New chat',
    this.addIcon = Icons.edit_square,
  });

  /// Opens the sidebar.
  final VoidCallback onMenu;

  /// Draws a dot on the menu chip: something in the sidebar is unread.
  final bool menuBadge;

  /// The switch Home | Chats | Sidekicks. Null leaves the middle empty.
  final Widget? centre;

  /// The primary action of the half: a new chat, or a new Sidekick. Null
  /// hides the button but keeps its room, so the switch stays centred.
  final VoidCallback? onAdd;

  /// What to do with the chat in view: the chip at the end of the pill row.
  /// Null hides it.

  /// The [ChatTitleStrip] of the half. Null (Home, the Chats half) leaves
  /// the row alone.
  final Widget? strip;

  final String menuTooltip;
  final String addTooltip;
  final IconData addIcon;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color page = Theme.of(context).scaffoldBackgroundColor;
    final Widget? strip = this.strip;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[page, page, page.withValues(alpha: 0)],
          stops: const <double>[0, 0.82, 1],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            10,
            kMobileTopBarRowTop,
            10,
            kMobileTopBarBottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                height: kMobileTopBarRow,
                child: Row(
                  children: <Widget>[
                    Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        FloatingHeaderButton(
                          icon: Icons.menu,
                          onPressed: onMenu,
                          tooltip: menuTooltip,
                          semanticsId: 'mobile_menu_button',
                        ),
                        if (menuBadge)
                          Positioned(
                            top: 5,
                            right: 5,
                            child: IgnorePointer(
                              child: Container(
                                key: const ValueKey<String>(
                                  'mobile_menu_badge',
                                ),
                                width: 11,
                                height: 11,
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: page, width: 2),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Expanded(child: Center(child: centre ?? const SizedBox())),
                    // FloatingHeaderButton, not AccentIconButton: the header
                    // chip paints 42 px but takes a 48 px press.
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: onAdd == null
                          ? null
                          : FloatingHeaderButton(
                              icon: addIcon,
                              accent: true,
                              onPressed: onAdd,
                              tooltip: addTooltip,
                              semanticsId: 'mobile_add_button',
                            ),
                    ),
                  ],
                ),
              ),
              if (strip != null) ...<Widget>[
                const SizedBox(height: kMobileTopBarGap),
                SizedBox(
                  height: kChatTitleStripHeight,
                  child: Row(
                    children: <Widget>[
                      // 3 px: the pill's edge under the painted edge of the
                      // menu chip (a 42 px chip in a 48 px press).
                      const SizedBox(width: 3),
                      Expanded(child: strip),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
