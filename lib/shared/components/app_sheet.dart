// lib/shared/components/app_sheet.dart
//
// The one bottom sheet of the app, and the dialog the same content becomes
// on a wide window. docs/DESIGN.md §2.3.
//
// Before this, every feature called `showModalBottomSheet` with its own
// corner (36, 28, 24, 20, 18), fill, drag handle and title style. Two pickers
// that do the same thing then looked like two apps. The surface, the handle,
// the title, the close chip, the keyboard and the safe area now live here; a
// feature only gives the content.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/shared/components/page_header.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// Top corner of every bottom sheet.
const double kMenuSheetRadius = kRadiusSheet;

/// Left and right edge of a sheet's text: the title, a form, and the
/// leading slot of every row.
const double kAppSheetGutter = 24;

/// Left and right edge of a pill on a sheet: the search field and the
/// selection of a row. A row pads its content by the rest, so its leading
/// slot stands at [kAppSheetGutter].
const double kAppSheetPillInset = 12;

/// Left and right edge of a [MenuTileGroup] on a sheet. Its rows bring 16 of
/// their own, so their icons stand at [kAppSheetGutter] too.
const double kAppSheetMenuInset = 8;

/// The widest a sheet's content gets as a dialog on a wide window.
const double kAppSheetDialogWidth = 480;

/// The widest a bottom sheet gets (Material 3: 640), for a phone in
/// landscape.
const double _kSheetMaxWidth = 640;

/// The share of the window height a sheet may take.
const double kAppSheetHeightFactor = 0.8;

/// The drag handle of the bottom sheet: a short bar in `onSurfaceVariant` at
/// 40 % (Material 3), centred.
class MenuSheetHandle extends StatelessWidget {
  const MenuSheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurfaceVariant
            .withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );
}

/// The fill of every sheet and of the dialog a sheet becomes.
Color appSheetColor(BuildContext context) =>
    Theme.of(context).colorScheme.surfaceContainerLow;

/// How the content of [showAppSheet] stands on the screen. [AppSheetFrame]
/// reads it to draw the handle (a sheet) or the close chip (a dialog).
enum _SheetForm { sheet, dialog }

class _SheetScope extends InheritedWidget {
  const _SheetScope({required this.form, required super.child});

  final _SheetForm form;

  static _SheetForm? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SheetScope>()?.form;

  @override
  bool updateShouldNotify(_SheetScope oldWidget) => form != oldWidget.form;
}

/// Opens a sheet: from the bottom on a phone, as a centred dialog on a wide
/// window ([MobileLayout.isPhone]).
///
/// The builder returns an [AppSheetFrame], or a widget that builds one. With
/// a [title], [showAppSheet] puts the frame around the builder's widget
/// itself, which then scrolls as one body.
///
/// It closes with a swipe down, a tap outside or, as a dialog, with the close
/// chip. A sheet has no Cancel button.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  String? subtitle,
  double maxHeightFactor = kAppSheetHeightFactor,
  double maxWidth = kAppSheetDialogWidth,
  Color? barrierColor,

  /// The navigator of the bottom sheet.
  bool useRootNavigator = false,

  /// The navigator of the dialog. The root one by default: opened from a
  /// narrow side pane, the dialog still sits in the middle of the window.
  bool useRootNavigatorForDialog = true,
}) {
  Widget content(BuildContext inner) => title == null
      ? builder(inner)
      : AppSheetFrame(
          title: title,
          subtitle: subtitle,
          child: Builder(builder: builder),
        );

  if (!MobileLayout.isPhone(context)) {
    return showDialog<T>(
      context: context,
      useRootNavigator: useRootNavigatorForDialog,
      barrierColor: barrierColor,
      builder: (BuildContext dialogContext) => AppSheetDialog(
        maxWidth: maxWidth,
        maxHeightFactor: maxHeightFactor,
        backgroundColor: appSheetColor(dialogContext),
        child: Builder(builder: content),
      ),
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: appSheetColor(context),
    barrierColor: barrierColor,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(kMenuSheetRadius),
      ),
    ),
    constraints: const BoxConstraints(maxWidth: _kSheetMaxWidth),
    builder: (BuildContext sheetContext) => _SheetBody(
      maxHeightFactor: maxHeightFactor,
      child: Builder(builder: content),
    ),
  );
}

/// The app's text fields are filled with the sheet's own colour, so on a sheet
/// they had no visible box. Here they stand one step up, like the search
/// field.
class _SheetFields extends StatelessWidget {
  const _SheetFields({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          fillColor: theme.colorScheme.surfaceContainerHigh,
        ),
      ),
      child: child,
    );
  }
}

/// Keeps the sheet above the keyboard and below [maxHeightFactor] of the
/// window. The content sees no keyboard inset, so it cannot add it twice.
class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.maxHeightFactor, required this.child});

  final double maxHeightFactor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double height = MediaQuery.sizeOf(context).height;
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    // The status bar and a strip of the page stay visible above the sheet.
    final double free =
        height - keyboard - MediaQuery.viewPaddingOf(context).top - 24;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(0, math.min(height * maxHeightFactor, free)),
        ),
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: true,
          child: _SheetScope(
            form: _SheetForm.sheet,
            child: _SheetFields(child: child),
          ),
        ),
      ),
    );
  }
}

/// The dialog frame of a sheet on a wide window: centred, at most [maxWidth]
/// wide and [maxHeightFactor] of the window high. Corner and lift come from
/// the app's dialog theme, as they do for every `AlertDialog`.
class AppSheetDialog extends StatelessWidget {
  const AppSheetDialog({
    super.key,
    required this.child,
    this.maxWidth = kAppSheetDialogWidth,
    this.maxHeightFactor = 0.85,
    this.backgroundColor,
  });

  final Widget child;

  /// The widest the dialog gets. A form with many fields (the automation
  /// editor) takes more than the 480 of a short dialog.
  final double maxWidth;
  final double maxHeightFactor;

  /// The surface. Null keeps the app's dialog theme.
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: backgroundColor,
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        key: const ValueKey<String>('agents-desktop-dialog-box'),
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: MediaQuery.sizeOf(context).height * maxHeightFactor,
        ),
        child: _SheetScope(
          form: _SheetForm.dialog,
          child: Material(
            type: MaterialType.transparency,
            child: backgroundColor == null ? child : _SheetFields(child: child),
          ),
        ),
      ),
    );
  }
}

/// The bottom space under the last thing on a sheet: the system bar plus air.
double appSheetBottomInset(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom +
    (_SheetScope.of(context) == _SheetForm.dialog ? 20 : 16);

/// The padding of a list of [AppPickerRow]s on a sheet.
EdgeInsets appSheetListPadding(BuildContext context) => EdgeInsets.fromLTRB(
  kAppSheetPillInset,
  4,
  kAppSheetPillInset,
  appSheetBottomInset(context) - 4,
);

/// The inside of a sheet: the handle, the title row, an optional pinned
/// [header] (a search field), the content and an optional pinned [footer]
/// (the form's buttons).
///
/// The content scrolls between the header and the footer and fades out at
/// the edge it runs under, so no row is cut hard. By default the frame does
/// the scrolling and pads the content to [kAppSheetGutter]. A list builds
/// itself with [scrollable] false and [appSheetListPadding].
///
/// Outside a sheet (a page, a test) it draws only the title and the content.
class AppSheetFrame extends StatelessWidget {
  const AppSheetFrame({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.header,
    this.footer,
    this.scrollable = true,
    this.padding,
  });

  final Widget child;
  final String? title;

  /// One quiet line or paragraph under the title.
  final String? subtitle;

  /// In front of the title: a back chip, a face.
  final Widget? leading;

  /// At the end of the title row: a count, a star.
  final Widget? trailing;

  /// Pinned under the title. It brings its own horizontal padding.
  final Widget? header;

  /// Pinned under the content, at [kAppSheetGutter].
  final Widget? footer;

  /// False for a child that scrolls on its own.
  final bool scrollable;

  /// The padding of a [scrollable] body. Null is the gutter on both sides and
  /// [appSheetBottomInset] at the bottom.
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final _SheetForm? form = _SheetScope.of(context);
    final bool dialog = form == _SheetForm.dialog;
    final bool hasTitleRow =
        title != null || leading != null || trailing != null;
    final Widget? foot = footer;
    final Widget? head = header;

    final Widget? titleRow = !hasTitleRow
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(
              kAppSheetGutter,
              dialog ? 14 : 16,
              dialog ? 14 : kAppSheetGutter,
              dialog ? 10 : 12,
            ),
            child: Row(
              children: <Widget>[
                if (leading case final Widget start) ...<Widget>[
                  start,
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (title case final String text)
                        Semantics(
                          header: true,
                          child: Text(
                            text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: sheetTitleStyle(theme),
                          ),
                        ),
                      if (subtitle case final String text) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          text,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.m3.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing case final Widget end) ...<Widget>[
                  const SizedBox(width: 12),
                  end,
                ],
                if (dialog) ...<Widget>[
                  const SizedBox(width: 8),
                  const _CloseChip(),
                ],
              ],
            ),
          );

    Widget body = child;
    if (scrollable) {
      body = Builder(
        builder: (BuildContext context) => SingleChildScrollView(
          padding:
              padding ??
              EdgeInsets.fromLTRB(
                kAppSheetGutter,
                4,
                kAppSheetGutter,
                foot == null ? appSheetBottomInset(context) : 4,
              ),
          child: child,
        ),
      );
    }
    if (foot != null) {
      body = MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: body,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (form == _SheetForm.sheet) ...const <Widget>[
          SizedBox(height: 14),
          MenuSheetHandle(),
        ],
        if (titleRow != null)
          titleRow
        else
          SizedBox(height: form == null ? 0 : 14),
        ?head,
        Flexible(
          child: AppScrollFade(color: appSheetColor(context), child: body),
        ),
        if (foot != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              kAppSheetGutter,
              12,
              kAppSheetGutter,
              appSheetBottomInset(context) + 4,
            ),
            child: foot,
          ),
      ],
    );
  }
}

class _CloseChip extends StatelessWidget {
  const _CloseChip();

  @override
  Widget build(BuildContext context) => FloatingHeaderButton(
    key: const ValueKey<String>('app-sheet-close'),
    icon: Icons.close_rounded,
    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
    onPressed: () => Navigator.of(context).maybePop(),
  );
}

/// The padded body of a sheet for a form that scrolls on its own and keeps
/// its buttons in view: its root is a [Flexible]. Use it with
/// [AppSheetFrame.scrollable] false, and put an [AppScrollFade] around the
/// form's own scroll view.
class AppSheetFlexBody extends StatelessWidget {
  const AppSheetFlexBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      kAppSheetGutter,
      4,
      kAppSheetGutter,
      appSheetBottomInset(context) + 4,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[child],
    ),
  );
}

/// A soft fade in [color] over the top and the bottom edge of a vertical
/// scroll view, only while there is more content behind that edge.
class AppScrollFade extends StatefulWidget {
  const AppScrollFade({
    super.key,
    required this.color,
    required this.child,
    this.extent = kRadiusXxl,
  });

  final Color color;
  final Widget child;

  /// Height of the fade.
  final double extent;

  @override
  State<AppScrollFade> createState() => _AppScrollFadeState();
}

class _AppScrollFadeState extends State<AppScrollFade> {
  bool _above = false;
  bool _below = false;

  bool _read(ScrollMetrics m, int depth) {
    if (depth != 0 || m.axis != Axis.vertical || !m.hasContentDimensions) {
      return false;
    }
    final bool above = m.extentBefore > 1;
    final bool below = m.extentAfter > 1;
    // Handled here: a fade around this one (the sheet's own) must not draw a
    // second fade over what stands below the scroll view.
    if (above == _above && below == _below) return true;
    void apply() {
      if (!mounted) return;
      setState(() {
        _above = above;
        _below = below;
      });
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
    return true;
  }

  Widget _edge({required bool top, required bool on}) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    height: widget.extent,
    child: IgnorePointer(
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: <Color>[widget.color, widget.color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (ScrollMetricsNotification n) =>
          _read(n.metrics, n.depth),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (ScrollUpdateNotification n) =>
            _read(n.metrics, n.depth),
        child: Stack(
          children: <Widget>[
            widget.child,
            _edge(top: true, on: _above),
            _edge(top: false, on: _below),
          ],
        ),
      ),
    );
  }
}
