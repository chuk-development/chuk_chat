// lib/shared/components/app_search_field.dart
//
// The one search field of the app: a pill with the magnifier on the left and
// a clear button that exists only while there is text. docs/DESIGN.md §2.3.
//
// Its fill is always one visible step off the surface it stands on. A field
// with a fixed fill disappeared on a sheet or a dialog of the same colour.

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// Height of the field.
const double kAppSearchFieldHeight = 44;

/// Height the pinned bar reserves under the header: the field plus its air.
const double kSettingsSearchBarHeight = 60;

/// The width in front of the text. The magnifier stands centred in the
/// leading slot of an `AppPickerRow` below the field, and the text stands
/// over the rows' labels.
/// The field itself adds 4 after it.
const double _kPrefixWidth = 48;

/// The least contrast between the field and its surface that still reads as
/// a field.
const double _kMinFillContrast = 1.1;

/// Whether [context] is laid out for fingers: 16 px text and 52 px rows. A
/// desktop window takes 14 px text and tighter rows.
bool appTouchDensity(BuildContext context) =>
    MobileLayout.isPhone(context) || MobileLayout.isTouchPlatform;

/// The fill of a search field on [surface]: the first container colour that
/// is a visible step off it.
Color searchFieldFill(ThemeData theme, Color surface) {
  for (final Color step in <Color>[
    theme.m3.surfaceContainerHigh,
    theme.m3.surfaceContainerHighest,
  ]) {
    if (contrastRatio(Color.alphaBlend(step, surface), surface) >=
        _kMinFillContrast) {
      return step;
    }
  }
  return Color.alphaBlend(
    theme.colorScheme.onSurface.withValues(alpha: 0.12),
    surface,
  );
}

/// The colour under [context]: the nearest [Material] that paints one (a
/// sheet, a dialog, a page).
Color _surfaceUnder(BuildContext context) {
  Color? found;
  context.visitAncestorElements((Element element) {
    final Widget widget = element.widget;
    if (widget is Material && widget.type != MaterialType.transparency) {
      final Color? color = widget.color;
      if (color != null && color.a == 1) {
        found = color;
        return false;
      }
    }
    return true;
  });
  return found ?? Theme.of(context).scaffoldBackgroundColor;
}

class AppSearchField extends StatefulWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    this.hintText,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.textInputAction,
    this.surface,
    this.height = kAppSearchFieldHeight,
    this.bare = false,
  });

  final TextEditingController controller;

  /// Null says "Search".
  final String? hintText;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Called on every keystroke, and with '' after the clear button.
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Replaces what the clear button does (clear the controller, then
  /// [onChanged]).
  final VoidCallback? onClear;
  final TextInputAction? textInputAction;

  /// The colour behind the field. Null finds the nearest [Material]. Pass it
  /// where a plain coloured box is behind the field.
  final Color? surface;

  /// A row of taller controls passes its own height.
  final double height;

  /// No fill and no shape: the card around the field draws them.
  final bool bare;

  @override
  State<AppSearchField> createState() => _AppSearchFieldState();
}

class _AppSearchFieldState extends State<AppSearchField> {
  /// Whether the clear button belongs on screen. Tracked from the controller
  /// rather than from the host's rebuilds, so a page that debounces its own
  /// filtering does not leave the button behind.
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.isNotEmpty;
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant AppSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _hasText = widget.controller.text.isNotEmpty;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final bool hasText = widget.controller.text.isNotEmpty;
    if (hasText == _hasText) return;
    setState(() => _hasText = hasText);
  }

  void _clear() {
    if (widget.onClear case final VoidCallback clear) {
      clear();
      return;
    }
    widget.controller.clear();
    widget.onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.m3.onSurfaceVariant;
    final double size = appTouchDensity(context) ? 16 : 14;
    final TextStyle style = (theme.textTheme.bodyLarge ?? const TextStyle())
        .copyWith(fontSize: size, color: theme.colorScheme.onSurface);
    return Container(
      height: widget.height,
      decoration: widget.bare
          ? null
          : BoxDecoration(
              color: searchFieldFill(
                theme,
                widget.surface ?? _surfaceUnder(context),
              ),
              borderRadius: BorderRadius.circular(widget.height / 2),
            ),
      child: TextField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textInputAction: widget.textInputAction ?? TextInputAction.search,
        style: style,
        cursorColor: theme.colorScheme.primary,
        // The field is as tall as the pill, so the text has to be centred
        // in it: a content padding alone leaves the baseline sitting high.
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText:
              widget.hintText ??
              AppLocalizations.of(context)?.search ??
              'Search',
          hintStyle: style.copyWith(color: muted),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 14, right: 14),
            child: AppIcon(Icons.search_rounded, size: 20, color: muted),
          ),
          prefixIconConstraints: BoxConstraints(
            minWidth: _kPrefixWidth,
            minHeight: widget.height,
          ),
          suffixIcon: !_hasText
              ? null
              : InkResponse(
                  radius: 18,
                  onTap: _clear,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: AppIcon(
                      Icons.close_rounded,
                      size: 18,
                      color: muted,
                      semanticLabel: MaterialLocalizations.of(context)
                          .clearButtonTooltip,
                    ),
                  ),
                ),
          suffixIconConstraints: BoxConstraints(
            minWidth: 46,
            minHeight: widget.height,
          ),
          // The app theme fills every field and rounds it to kRadiusField.
          // Left on, that fill is painted over the pill below it.
          filled: false,
          isDense: true,
          contentPadding: EdgeInsets.zero,
          // Every state, not just the resting one: `border` alone leaves
          // the theme's focused outline in place.
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
        ),
      ),
    );
  }
}

/// The same field, sized to sit in a [FloatingAppBar]'s `bottom` slot so it
/// stays pinned under the header while the page scrolls behind it.
///
/// A page using this must add [kSettingsSearchBarHeight] to the top padding
/// of its scroll view, on top of the header inset.
class PinnedSettingsSearchBar extends StatelessWidget
    implements PreferredSizeWidget {
  const PinnedSettingsSearchBar({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;

  @override
  Size get preferredSize => const Size.fromHeight(kSettingsSearchBarHeight);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
      child: AppSearchField(
        controller: controller,
        hintText: hintText,
        focusNode: focusNode,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: textInputAction,
        surface: Theme.of(context).scaffoldBackgroundColor,
      ),
    );
  }
}
