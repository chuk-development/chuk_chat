/// The chat composer's shell: one rounded box, two rows.
///
/// Row one is what you are saying, row two what you can do about it. The fill
/// is the chrome fill of the top bar, the corner [kRadiusXxl], the padding 8:
/// the phone chat, the Sidekick thread and the group draw this one box, so a
/// second screen that needs a composer stops inventing a third look. The box
/// owns the chrome and nothing else: the field, the notices above it and the
/// targets below it are all handed in, because those differ per screen while
/// the shape must not.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/composer/composer_focus_policy.dart';
import 'package:chuk_chat/features/chat/composer/composer_metrics.dart';
import 'package:chuk_chat/shared/layout/floating_chrome_surface.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

class ChatComposerBox extends StatelessWidget {
  const ChatComposerBox({
    super.key,
    required this.field,
    required this.actions,
    this.notices = const <Widget>[],
    this.borderColor,
  });

  /// Row one: the text field, already wrapped in whatever key handling the
  /// screen needs.
  final Widget field;

  /// Row two: the action targets, laid out left to right. A [Spacer] before
  /// the send target is the caller's job — the same as in the chat. Empty:
  /// no second row.
  final List<Widget> actions;

  /// Anything that has to sit above the field: a reply preview, an edit
  /// notice, a queue line. Drawn in order, stretched to the box.
  final List<Widget> notices;

  /// Overrides the hairline, for a state that has to be said in colour (the
  /// chat turns it red while recording). Null is the resting hairline.
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return ChatComposerFrame(
      borderColor: borderColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ...notices,
          field,
          if (actions.isNotEmpty) ...<Widget>[
            SizedBox(height: ComposerMetrics.rowGap - ComposerMetrics.tapSlop),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

/// The composer's text field, with the chat's typography and its borderless
/// decoration. The caller owns the controller, the focus node and what the
/// action key does; everything the reader sees is here.
class ChatComposerField extends StatelessWidget {
  const ChatComposerField({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.enabled = true,
    this.minLines = 1,
    this.maxLines = 8,
    this.onSubmitted,
    this.semanticsIdentifier = 'message_input',
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final bool enabled;
  final int minLines;
  final int maxLines;
  final VoidCallback? onSubmitted;
  final String semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ScrollConfiguration(
      // A scrollbar inside a four-line field reads as clutter.
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Semantics(
        identifier: semanticsIdentifier,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          autofocus: false,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: composerFontSize(),
            height: 1.35,
          ),
          minLines: minLines,
          maxLines: maxLines,
          decoration: InputDecoration(
            hintText: hintText,
            hintStyle: TextStyle(
              color: scheme.onSurface.withValues(alpha: 0.5),
              fontSize: composerFontSize(),
            ),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            contentPadding: const EdgeInsets.only(
              left: 10,
              top: 6,
              bottom: 6,
              right: 6,
            ),
            isDense: true,
          ),
          cursorColor: scheme.primary,
          cursorWidth: 1.5,
          onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
        ),
      ),
    );
  }
}

/// Shared surface for a two-row composer or the chat's pinned send control.
class ChatComposerFrame extends StatelessWidget {
  const ChatComposerFrame({
    super.key,
    required this.child,
    this.borderColor,
    this.minHeight = 0,
  });
  final Widget child;

  /// The least height of the box (a desktop box is roomier at rest).
  final double minHeight;
  final Color? borderColor;
  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color iconFg = theme.resolvedIconColor;
    return Container(
      decoration: BoxDecoration(
        // The chrome fill of the bar on top: the two ends of the screen are
        // one material (CHAT-448). A hairline, no shadow.
        color: FloatingChromeSurface.fillOf(context, alpha: 1),
        borderRadius: BorderRadius.circular(kRadiusXxl),
        border: Border.all(
          color: borderColor ?? iconFg.withValues(alpha: 0.10),
        ),
      ),
      constraints: BoxConstraints(minHeight: minHeight),
      // The targets of the last row bring their tap slop with them.
      padding: EdgeInsets.fromLTRB(8, 8, 8, 8 - ComposerMetrics.tapSlop),
      child: child,
    );
  }
}
