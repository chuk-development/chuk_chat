// lib/shared/widgets/searchable_picker.dart
//
// One list to pick from, opened at the control that asked for it.
//
// `PopupMenuButton` was doing this job and did it badly: it grows from the
// widget it wraps, so a menu opened from a full-width row started at the
// row's left edge rather than at the little arrow on its right, and with
// forty models in it the list was flung to the top of the window to fit.
// It also has no way to search — the reader had to scroll a list of every
// provider looking for a name they already knew.
//
// This is the shared replacement: anchored to whatever opened it, capped in
// height, and with a search field as soon as the list is long enough to need
// one.

import 'package:flutter/material.dart';

import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/app_picker_row.dart';
import 'package:chuk_chat/shared/components/app_search_field.dart';
import 'package:chuk_chat/shared/components/app_sheet.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';

/// One row of a picker.
class PickerOption<T> {
  const PickerOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
    this.icon,
    this.selected = false,
    this.searchText,
    this.key,
  });

  final T value;
  final String label;

  /// The quiet second line — a price, a provider, a hint.
  final String? subtitle;

  /// A logo or a face, drawn at the head of the row. It gets a box of
  /// [kAppPickerLeading].
  final Widget? leading;

  /// A glyph at the head of the row, when there is no [leading].
  final IconData? icon;
  final bool selected;

  /// What the query is matched against. Null takes the label and subtitle.
  final String? searchText;

  /// The key of the row.
  final Key? key;

  String get _haystack =>
      (searchText ?? '$label ${subtitle ?? ''}').toLowerCase();
}

/// Opens the picker at [anchorContext]'s widget and returns the chosen value,
/// or null when it is dismissed.
///
/// The search field appears once there are [searchThreshold] options or more;
/// below that it would be one more thing to read past.
///
/// On a phone the list opens as the app's sheet instead ([showAppSheet]). An
/// anchored panel there covered the controls around it, clipped its first and
/// last rows and did not say what was being picked; the sheet has room for
/// the whole list and carries [title] on top.
///
/// With [anchored] false a wide window shows the same content as a centred
/// dialog, for a picker that no single control opens (a keyboard shortcut, a
/// row of a menu that is already closed).
Future<T?> showSearchablePicker<T>(
  BuildContext anchorContext, {
  required List<PickerOption<T>> options,
  String? hintText,
  String? title,
  String? emptyText,
  double width = 320,
  double maxHeight = 360,
  int searchThreshold = 7,
  bool anchored = true,
}) {
  final bool searchable = options.length >= searchThreshold;
  if (!anchored || MobileLayout.isPhone(anchorContext)) {
    return showAppSheet<T>(
      anchorContext,
      useRootNavigator: true,
      builder: (_) => _PickerView<T>(
        form: _PickerForm.sheet,
        options: options,
        hintText: hintText,
        title: title,
        emptyText: emptyText,
        searchable: searchable,
      ),
    );
  }
  return showAnchoredMenu<T>(
    anchorContext,
    color: Theme.of(anchorContext).m3.surfaceContainerLow,
    minWidth: width,
    maxWidth: width,
    panel: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight + (searchable ? 56 : 0)),
      child: _PickerView<T>(
        form: _PickerForm.panel,
        options: options,
        hintText: hintText,
        emptyText: emptyText,
        searchable: searchable,
      ),
    ),
  );
}

/// Opens the same list as a page on [context]'s navigator and returns the
/// chosen value, or null when the page goes back.
///
/// For a picker inside a settings pane or modal (`SettingsSurfaceNavigator`):
/// there the choice opens as the next page in the same pane, not as a
/// popup over it (CHAT-152).
Future<T?> showSearchablePickerPage<T>(
  BuildContext context, {
  required List<PickerOption<T>> options,
  required String title,
  String? hintText,
  int searchThreshold = 7,
}) {
  return Navigator.of(context).push<T>(
    MaterialPageRoute<T>(
      builder: (BuildContext context) => FloatingPageScaffold(
        appBar: FloatingAppBar(title: Text(title)),
        body: Builder(
          builder: (BuildContext context) => Padding(
            padding: floatingHeaderInset(context),
            child: _PickerView<T>(
              form: _PickerForm.page,
              options: options,
              hintText: hintText,
              searchable: options.length >= searchThreshold,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Where the list stands: the app's sheet (or its dialog), an anchored panel,
/// or a page in a settings pane.
enum _PickerForm { sheet, panel, page }

class _PickerView<T> extends StatefulWidget {
  const _PickerView({
    required this.form,
    required this.options,
    required this.searchable,
    this.hintText,
    this.title,
    this.emptyText,
  });

  final _PickerForm form;
  final List<PickerOption<T>> options;
  final bool searchable;
  final String? hintText;
  final String? title;

  /// Shown in place of the list when there is nothing to pick at all.
  final String? emptyText;

  @override
  State<_PickerView<T>> createState() => _PickerViewState<T>();
}

class _PickerViewState<T> extends State<_PickerView<T>> {
  final TextEditingController _search = TextEditingController();
  final GlobalKey _list = GlobalKey();
  String _query = '';

  /// The height of the unfiltered list. A search keeps it, so the field does
  /// not slide down under the finger while the list gets shorter.
  double _restHeight = 0;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<PickerOption<T>> get _matches {
    if (_query.isEmpty) return widget.options;
    return widget.options
        .where((option) => option._haystack.contains(_query))
        .toList(growable: false);
  }

  void _onQuery(String value) => setState(() {
    if (_query.isEmpty && widget.form == _PickerForm.sheet) {
      _restHeight = _list.currentContext?.size?.height ?? 0;
    }
    _query = value.trim().toLowerCase();
  });

  @override
  Widget build(BuildContext context) {
    final bool sheet = widget.form == _PickerForm.sheet;
    final Widget? field = !widget.searchable
        ? null
        : Padding(
            padding: switch (widget.form) {
              _PickerForm.sheet => const EdgeInsets.fromLTRB(
                kAppSheetPillInset,
                0,
                kAppSheetPillInset,
                8,
              ),
              _PickerForm.panel => const EdgeInsets.fromLTRB(6, 6, 6, 4),
              _PickerForm.page => const EdgeInsets.fromLTRB(16, 0, 16, 4),
            },
            child: AppSearchField(
              controller: _search,
              hintText: widget.hintText,
              onChanged: _onQuery,
            ),
          );
    if (sheet) {
      return AppSheetFrame(
        title: widget.title,
        header: field,
        scrollable: false,
        child: _body(context),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?field,
        Flexible(
          child: widget.form == _PickerForm.panel
              ? AppScrollFade(
                  color: Theme.of(context).m3.surfaceContainerLow,
                  child: _body(context),
                )
              : _body(context),
        ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final List<PickerOption<T>> matches = _matches;
    final AppLocalizations l =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    return ConstrainedBox(
      key: _list,
      constraints: BoxConstraints(minHeight: _query.isEmpty ? 0 : _restHeight),
      child: matches.isEmpty
          ? Padding(
              padding: const EdgeInsets.fromLTRB(
                kAppSheetGutter,
                16,
                kAppSheetGutter,
                24,
              ),
              child: Text(
                _query.isEmpty
                    ? widget.emptyText ?? l.pickerEmpty
                    : l.pickerNoMatchFor(_search.text.trim()),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).m3.onSurfaceVariant),
              ),
            )
          : ListView.separated(
              padding: switch (widget.form) {
                _PickerForm.sheet => appSheetListPadding(context),
                _PickerForm.panel => const EdgeInsets.all(6),
                _PickerForm.page => const EdgeInsets.fromLTRB(16, 6, 16, 12),
              },
              shrinkWrap: true,
              itemCount: matches.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (BuildContext context, int index) {
                final PickerOption<T> option = matches[index];
                return AppPickerRow(
                  key: option.key,
                  label: option.label,
                  subtitle: option.subtitle,
                  icon: option.icon,
                  leading: option.leading,
                  selected: option.selected,
                  onTap: () => Navigator.of(context).pop(option.value),
                );
              },
            ),
    );
  }
}
