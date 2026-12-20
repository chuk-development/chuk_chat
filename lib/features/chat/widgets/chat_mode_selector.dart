// Shared composer control for Standard, picked models and reasoning.
import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/shared/theme/constants.dart'
    show kRadiusLg, kRadiusMd;
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';
import 'package:chuk_chat/shared/widgets/menu_tile_group.dart'
    show MenuSheetHandle, showMenuSheetRoute;
import 'package:chuk_chat/features/settings/widgets/settings_search_bar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/model_logo.dart';

String _effortLabel(BuildContext context, String level) =>
    AppLocalizations.of(context)?.pickerEffort(level) ??
    ChatModeService.reasoningLabel(level);

class ChatModeSelector extends StatelessWidget {
  const ChatModeSelector({
    super.key,
    required this.mode,
    required this.onModeChanged,
    this.onModelSelected,
    this.onModelWithEffort,
    this.onOpenModelScreen,
    this.selectedModelId,
    this.modelLabel,
    this.customModelId,
    this.pickedModels = const <ChatModelChoice>[],
    this.otherModels = const <ChatModelChoice>[],
    this.showLabel = true,
    this.reasoningEffort = ChatModeService.reasoningOff,
    this.reasoningLevels = const <String>[ChatModeService.reasoningOff],
    this.onReasoningEffortChanged,
    this.height = MobileLayout.minTouchTarget,
    this.standardDetail,
    this.onDropdownLift,
  });

  /// What Standard runs now, e.g. `DeepSeek V4.1 Flash`.
  /// Shown under the Standard row; the server picks it, so it is not a control.
  final String? standardDetail;

  final ChatMode mode;
  final ValueChanged<ChatMode> onModeChanged;

  /// Omit this callback to hide the quick model rows.
  final ValueChanged<String>? onModelSelected;

  /// Switch to a different custom model and apply its effort in one save.
  final void Function(String modelId, String effort)? onModelWithEffort;

  /// Opens the full model screen, where the whole catalogue is browsed and
  /// providers are pinned.
  final VoidCallback? onOpenModelScreen;

  /// The models this reader has picked, in display order.
  final List<ChatModelChoice> pickedModels;

  /// Every other model the catalogue serves, listed under the picked ones
  /// ("All models"). A pick works like any other: no provider pinned means
  /// the send takes the Auto provider.
  final List<ChatModelChoice> otherModels;

  /// Id of the model in use for the active mode, ticked in the model rows.
  final String? selectedModelId;

  /// Human name of that model, shown on the composer.
  final String? modelLabel;

  /// Last custom model, promoted when Standard is active.
  final String? customModelId;

  /// The active mode's reasoning level, ticked in the reasoning rows.
  final String reasoningEffort;

  /// The reasoning levels the active mode's model+provider allow, `none`
  /// (off) first. A single-entry list (off only) hides the level choice.
  final List<String> reasoningLevels;

  /// Called with the reasoning level the reader picked for the active mode.
  /// Omit to hide the reasoning rows.
  final ValueChanged<String>? onReasoningEffortChanged;

  /// Whether the pill spells the mode out. The mobile composer sets this
  /// false: the icon carries it, and the words are in the menu.
  final bool showLabel;

  final double height;

  /// Desktop makes space below the control until dismissal (null).
  /// Phone placement follows the keyboard.
  final ValueChanged<double?>? onDropdownLift;

  static IconData iconFor(ChatMode mode) => switch (mode) {
    ChatMode.standard => Icons.bolt,
    ChatMode.custom => Icons.tune,
  };

  static String labelFor(ChatMode mode) => switch (mode) {
    ChatMode.standard => 'Standard',
    ChatMode.custom => 'Custom model',
  };

  static String descriptionFor(ChatMode mode) => switch (mode) {
    ChatMode.standard => 'Best value, picked by us',
    ChatMode.custom => 'Any model you pick',
  };

  /// The mode glyph, sized from the pill instead of pinned: the composer
  /// runs a short pill, and a 19px glyph in a 36px pill leaves no ring.
  double get _glyphSize => (height * 0.42).clamp(15.0, 20.0);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Color iconFg = theme.resolvedIconColor;

    // Standard names the mode. Custom names the model it runs — that is the
    // whole point of the mode, so the pill shows the chosen model rather than
    // the bare word "Custom".
    final String pillLabel = mode == ChatMode.custom
        ? (modelLabel == null || modelLabel!.isEmpty
              ? labelFor(mode)
              : stripLabPrefix(modelLabel!))
        : labelFor(mode);
    final IconData pillIcon = iconFor(mode);

    return Semantics(
      button: true,
      label: 'Mode: $pillLabel',
      child: InkWell(
        onTap: () => _openModeMenu(context),
        borderRadius: BorderRadius.circular(height / 2),
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(
            horizontal: showLabel ? height * 0.25 : height * 0.30,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(height / 2),
            border: Border.all(
              color: iconFg.withValues(alpha: 0.3),
              width: 1.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(pillIcon, size: _glyphSize, color: iconFg),
              if (showLabel) ...[
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    pillLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: iconFg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (mode == ChatMode.custom &&
                    reasoningLevels.length > 1 &&
                    reasoningEffort != ChatModeService.reasoningOff) ...[
                  const SizedBox(width: 5),
                  Text(
                    _effortLabel(context, reasoningEffort),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.m3.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
              const SizedBox(width: 2),
              AppIcon(
                Icons.keyboard_arrow_down,
                size: _glyphSize - 3,
                color: iconFg.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A phone gets the house bottom sheet: the whole list has room there and
  /// the thumb reaches it. A wide window keeps the menu at the pill. Both
  /// draw the same rows ([_ModelPicker]).
  Future<void> _openModeMenu(BuildContext context) async {
    final VoidCallback? pick;
    if (MobileLayout.isPhone(context)) {
      pick = await showMenuSheetRoute<VoidCallback>(
        context,
        maxHeightFactor: 0.88,
        builder: (_) => _ModelPicker(selector: this, sheet: true),
      );
    } else {
      final panel = _ModelPicker(selector: this, sheet: false);
      final lift = onDropdownLift;
      pick = await showAnchoredMenu<VoidCallback>(
        context,
        panel: panel,
        dropdown: lift == null ? null : (height: panel.height, onLift: lift),
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        minWidth: _ModelPicker.popupWidth,
        maxWidth: _ModelPicker.popupWidth,
      );
    }
    if (context.mounted) pick?.call();
  }

  /// `DeepSeek: DeepSeek V4 Flash` → `DeepSeek V4 Flash`, the way the model
  /// dropdown has always shown it.
  static String stripLabPrefix(String name) {
    final index = name.indexOf(': ');
    if (index <= 0 || index + 2 >= name.length) return name;
    return name.substring(index + 2);
  }
}

/// A readable name for a model id the catalogue does not know, so the menu
/// never shows a raw slug: `deepseek/deepseek-v4-pro` → `DeepSeek V4 Pro`.
String prettyModelId(String id) {
  final tail = id.contains('/') ? id.split('/').last : id;
  final words = tail
      .replaceAll(RegExp(r'[-_:]+'), ' ')
      .split(' ')
      .where((word) => word.isNotEmpty)
      .map((word) {
        // Version-ish parts stay as they are: v4, 4b, 20b, 3.5.
        if (RegExp(r'^[0-9]').hasMatch(word) ||
            RegExp(r'^v[0-9]', caseSensitive: false).hasMatch(word)) {
          return word.toLowerCase();
        }
        // Short words that are acronyms in model names, not words.
        const acronyms = {'gpt', 'oss', 'ai', 'llm', 'moe', 'vl', 'r'};
        if (acronyms.contains(word.toLowerCase())) return word.toUpperCase();
        return word[0].toUpperCase() + word.substring(1);
      });
  final name = words.join(' ');
  return name.isEmpty ? id : name;
}

/// A model the reader has picked, as shown in the quick picker.
class ChatModelChoice {
  const ChatModelChoice({
    required this.id,
    required this.name,
    this.providerSlug = '',
  });
  final String providerSlug;

  final String id;
  final String name;
}

/// Sizes of the model menu. The phone sheet and the desktop popup draw the
/// same rows; only the scale changes (a thumb on a phone, a pointer on a
/// desktop, docs/DESIGN.md §14.8).
class _PickerMetrics {
  const _PickerMetrics(this.sheet);
  final bool sheet;

  /// 56 on the phone (Material list item), 48 on a touch tablet, 44 under a
  /// pointer. Never below the 48 dp touch target where fingers are used.
  double get rowHeight => sheet ? 56 : (MobileLayout.isTouchPlatform ? 48 : 44);
  double get tile => sheet ? 36 : 28;
  double get logo => sheet ? 18 : 15;
  double get rowRadius => sheet ? kRadiusLg : kRadiusMd;
  double get rowInset => sheet ? 8 : 6;
  double get rowPadding => sheet ? 10 : 8;
  double get tileGap => sheet ? 14 : 12;
  double get headerHeight => sheet ? 36 : 30;
  double get checkSize => 19;
}

/// One line of the menu's list: a section label or a model row (null model
/// = Standard).
class _Entry {
  const _Entry.header(this.header) : model = null, standard = false;
  const _Entry.standard() : header = null, model = null, standard = true;
  const _Entry.model(ChatModelChoice this.model)
    : header = null,
      standard = false;
  final String? header;
  final ChatModelChoice? model;
  final bool standard;
}

/// Search on top, the list in the middle, "Manage models" at the foot. The
/// search field and the foot stay in place while the list scrolls.
class _ModelPicker extends StatefulWidget {
  _ModelPicker({required this.selector, required this.sheet})
    : models = _orderedModels(selector),
      others = _otherModels(selector);
  final ChatModeSelector selector;

  /// True: the phone sheet. False: the popup at the pill.
  final bool sheet;

  /// Standard's neighbours: the models the reader picked.
  final List<ChatModelChoice> models;

  /// The rest of the catalogue.
  final List<ChatModelChoice> others;

  static const double popupWidth = 352;

  /// Keep the current (or most recent custom) choice near the trigger.
  /// The server's Standard profile is distinct from choosing its model directly.
  static List<ChatModelChoice> _orderedModels(ChatModeSelector selector) {
    if (selector.onModelSelected == null) return const [];
    final choices = [...selector.pickedModels];
    final custom = selector.mode == ChatMode.custom;
    final index = choices.indexWhere(
      (m) => custom
          ? m.id == selector.selectedModelId
          : m.id == selector.customModelId,
    );
    if (index >= 0) {
      choices.insert(0, choices.removeAt(index));
    } else if (selector.selectedModelId case final String id
        when custom && id.isNotEmpty) {
      choices.insert(
        0,
        ChatModelChoice(id: id, name: selector.modelLabel ?? prettyModelId(id)),
      );
    }
    return choices;
  }

  static List<ChatModelChoice> _otherModels(ChatModeSelector selector) {
    if (selector.onModelSelected == null) return const [];
    final picked = {
      for (final m in selector.pickedModels) m.id,
      if (selector.mode == ChatMode.custom) ?selector.selectedModelId,
    };
    return [
      for (final m in selector.otherModels)
        if (!picked.contains(m.id)) m,
    ];
  }

  /// The popup's height, sized against every row so that filtering never
  /// moves the search field.
  double get height {
    const metrics = _PickerMetrics(false);
    final rows = 1 + models.length + others.length;
    final headers = (models.isEmpty ? 0 : 1) + (others.isEmpty ? 0 : 1);
    final total =
        _searchBlock +
        12 +
        rows * metrics.rowHeight +
        headers * metrics.headerHeight +
        (selector.onOpenModelScreen == null ? 0 : 1 + 12 + metrics.rowHeight);
    return total.clamp(180.0, 520.0);
  }

  /// The search pill (44) and the air around it.
  static const double _searchBlock = 44 + 16;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  String? _hovered;
  ChatModeSelector get picker => widget.selector;
  _PickerMetrics get metrics => _PickerMetrics(widget.sheet);

  @override
  void initState() {
    super.initState();
    // A pointer user types straight away; a phone keeps its keyboard down
    // until the field is tapped, so the list is not half covered.
    if (!widget.sheet && !MobileLayout.isTouchPlatform) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _pick(ChatModelChoice? model) {
    if (model == null) {
      Navigator.pop<VoidCallback>(
        context,
        picker.mode == ChatMode.standard
            ? null
            : () => picker.onModeChanged(ChatMode.standard),
      );
    } else {
      final current =
          picker.mode == ChatMode.custom && model.id == picker.selectedModelId;
      Navigator.pop<VoidCallback>(
        context,
        current ? null : () => picker.onModelSelected?.call(model.id),
      );
    }
  }

  Future<void> _options(
    BuildContext row,
    ChatModelChoice? model,
    List<String> levels,
    bool active,
  ) async {
    final theme = Theme.of(context);
    final heading =
        AppLocalizations.of(context)?.pickerReasoning ?? 'Reasoning';
    final rowMetrics = metrics;
    final value = await showAnchoredMenu<String>(
      row,
      besideAnchor: MediaQuery.sizeOf(context).width >= 520,
      minWidth: 180,
      color: theme.colorScheme.surfaceContainerLow,
      items: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Text(
            heading,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.m3.onSurfaceVariant,
            ),
          ),
        ),
        for (final level in levels)
          Builder(
            builder: (context) => _PickerRow(
              metrics: rowMetrics,
              label: _effortLabel(context, level),
              selected: active && picker.reasoningEffort == level,
              onTap: () => Navigator.pop(context, level),
            ),
          ),
      ],
    );
    if (value == null || !mounted || ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    if (active) {
      Navigator.pop<VoidCallback>(
        context,
        value == picker.reasoningEffort
            ? null
            : () => picker.onReasoningEffortChanged?.call(value),
      );
    } else if (model != null) {
      Navigator.pop<VoidCallback>(
        context,
        () => picker.onModelWithEffort?.call(model.id, value),
      );
    }
  }

  Widget _choice(ChatModelChoice? model, {bool other = false}) {
    final theme = Theme.of(context);
    final standard = model == null;
    final active = standard
        ? picker.mode == ChatMode.standard
        : picker.mode == ChatMode.custom && model.id == picker.selectedModelId;
    final label = standard
        ? 'Standard'
        : ChatModeSelector.stripLabPrefix(model.name);
    final fg = active ? theme.m3.onSelection : theme.colorScheme.onSurface;
    final detail = standard ? picker.standardDetail : null;
    // A model from the whole catalogue is picked first and tuned after:
    // a dial on each of thirty rows would be noise.
    final levels = active
        ? picker.reasoningLevels
        : !standard && !other && picker.onModelWithEffort != null
        ? ChatModeService.reasoningLevelsForModel(
            modelId: model.id,
            providerSlug: model.providerSlug,
          )
        : const <String>[];
    final adjustable =
        levels.length > 1 &&
        (!active || picker.onReasoningEffortChanged != null);
    final showOptions =
        active ||
        widget.sheet ||
        MobileLayout.isTouchPlatform ||
        _hovered == model?.id;
    final optionLabel =
        AppLocalizations.of(context)?.pickerReasoning ?? 'Reasoning';

    return Builder(
      builder: (row) => _PickerRow(
        metrics: metrics,
        label: label,
        detail: detail,
        leading: _ModelTile(
          metrics: metrics,
          model: model,
          color: fg,
          selected: active,
        ),
        selected: active,
        onTap: () => _pick(model),
        onHover: (over) {
          if (!adjustable || active) return;
          if (over || _hovered == model?.id) {
            setState(() => _hovered = over ? model?.id : null);
          }
        },
        trailing: adjustable && showOptions
            ? _EffortButton(
                metrics: metrics,
                tooltip: '$optionLabel · $label',
                // The level is said on the row in use only; elsewhere the
                // dial only offers to pick the model at a level.
                label: active
                    ? _effortLabel(context, picker.reasoningEffort)
                    : null,
                color: fg,
                onTap: () => _options(row, model, levels, active),
              )
            : null,
      ),
    );
  }

  Widget _header(String text) {
    final theme = Theme.of(context);
    return SizedBox(
      height: metrics.headerHeight,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          metrics.rowInset + metrics.rowPadding,
          0,
          metrics.rowInset + metrics.rowPadding,
          4,
        ),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.m3.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  bool _matches(ChatModelChoice model) =>
      '${model.name} ${model.id}'.toLowerCase().contains(_query);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context);
    final picked = widget.models.where(_matches).toList();
    final others = widget.others.where(_matches).toList();
    final showStandard = _query.isEmpty || 'standard'.contains(_query);
    final empty = picked.isEmpty && others.isEmpty && !showStandard;
    final entries = <_Entry>[
      if (showStandard) const _Entry.standard(),
      if (picked.isNotEmpty) ...[
        _Entry.header(l?.pickerYourModels ?? 'Your models'),
        for (final m in picked) _Entry.model(m),
      ],
      if (others.isNotEmpty) ...[
        _Entry.header(l?.pickerAllModels ?? 'All models'),
        for (final m in others) _Entry.model(m),
      ],
    ];
    final otherIds = {for (final m in others) m.id};

    final search = SettingsSearchBar(
      controller: _search,
      focusNode: _searchFocus,
      hintText: l?.searchModels ?? 'Search models…',
      textInputAction: TextInputAction.search,
      onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
      onSubmitted: (_) {
        if (_query.isEmpty) return;
        if (showStandard) {
          _pick(null);
        } else if (picked.isNotEmpty) {
          _pick(picked.first);
        } else if (others.isNotEmpty) {
          _pick(others.first);
        }
      },
    );

    final list = empty
        ? Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              l?.pickerNoMatches ?? 'No matching models',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.m3.onSurfaceVariant,
              ),
            ),
          )
        : ListView.builder(
            primary: false,
            padding: const EdgeInsets.symmetric(vertical: 6),
            itemCount: entries.length,
            itemBuilder: (_, i) {
              final entry = entries[i];
              if (entry.header case final String text) return _header(text);
              final model = entry.model;
              return _choice(
                model,
                other: model != null && otherIds.contains(model.id),
              );
            },
          );

    final more = picker.onOpenModelScreen;
    final footer = more == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: _PickerRow(
              metrics: metrics,
              label: l?.pickerManageModels ?? 'Manage models',
              leading: _ModelTile(
                metrics: metrics,
                icon: HugeIcons.settings02,
                color: theme.m3.onSurfaceVariant,
                selected: false,
              ),
              selected: false,
              onTap: () => Navigator.pop<VoidCallback>(context, more),
              trailing: AppIcon(
                Icons.chevron_right,
                size: 18,
                color: theme.m3.onSurfaceVariant,
              ),
            ),
          );

    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.sheet) ...[
          const SizedBox(height: 12),
          const MenuSheetHandle(),
          const SizedBox(height: 14),
        ] else
          const SizedBox(height: 8),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.sheet ? 16 : 8),
          child: search,
        ),
        SizedBox(height: widget.sheet ? 6 : 8),
        Expanded(child: list),
        if (footer != null) ...[
          Divider(
            height: 1,
            thickness: 1,
            indent: widget.sheet ? 16 : 14,
            endIndent: widget.sheet ? 16 : 14,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
          footer,
        ],
        if (widget.sheet) const SizedBox(height: 6),
      ],
    );

    if (!widget.sheet) {
      return SizedBox(height: widget.height, child: column);
    }

    // The sheet: as tall as its rows (up to what the route allows), and
    // above the keyboard while the search field is used. Its height is
    // fixed while filtering, so the field does not jump.
    final rows = 1 + widget.models.length + widget.others.length;
    final headers =
        (widget.models.isEmpty ? 0 : 1) + (widget.others.isEmpty ? 0 : 1);
    final natural =
        12 +
        4 +
        14 +
        44 +
        6 +
        12 +
        rows * metrics.rowHeight +
        headers * metrics.headerHeight +
        (footer == null ? 0 : 1 + 12 + metrics.rowHeight) +
        6;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          height: natural.clamp(0.0, constraints.maxHeight),
          child: column,
        ),
      ),
    );
  }
}

/// The square at the head of a row: the lab's logo (or the lab's first
/// letter when the app has no logo for it), Standard's bolt, or a glyph,
/// on a quiet round tile.
class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.metrics,
    required this.color,
    required this.selected,
    this.model,
    this.icon,
  });

  final _PickerMetrics metrics;
  final Color color;
  final bool selected;

  /// Null with no [icon]: Standard.
  final ChatModelChoice? model;
  final HugeIconData? icon;

  /// `Acme: Foo 1` → `A`; without a lab prefix the id's lab.
  static String _monogram(ChatModelChoice model) {
    final name = model.name;
    final colon = name.indexOf(':');
    final source = colon > 0
        ? name.substring(0, colon)
        : (model.id.contains('/') ? model.id.split('/').first : name);
    final trimmed = source.trim();
    return trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Widget glyph;
    if (icon case final HugeIconData data) {
      glyph = HugeIcon(data, size: metrics.logo + 1, color: color);
    } else if (model case final ChatModelChoice m) {
      glyph = modelLogoAsset(m.id) == null
          ? Text(
              _monogram(m),
              style: theme.textTheme.labelLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            )
          : ModelLogo(
              modelId: m.id,
              color: color,
              size: metrics.logo,
              logoSize: metrics.logo,
            );
    } else {
      glyph = AppIcon(Icons.bolt, size: metrics.logo + 2, color: color);
    }
    return Container(
      width: metrics.tile,
      height: metrics.tile,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? color.withValues(alpha: 0.14)
            : theme.m3.surfaceContainerHighest,
      ),
      child: glyph,
    );
  }
}

/// The reasoning dial of a row: a small pill with the slider glyph and, on
/// the row in use, the level ("Low"). Its press area is 48 dp high even
/// where the pill is drawn smaller.
class _EffortButton extends StatelessWidget {
  const _EffortButton({
    required this.metrics,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.label,
  });

  final _PickerMetrics metrics;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final double pill = metrics.sheet ? 32 : 28;
    final text = label;
    final chip = StateSurface(
      borderRadius: BorderRadius.circular(pill / 2),
      // The dial of the row in use is a filled pill with its level; the
      // others are a bare glyph, so a long list does not read as a column
      // of buttons.
      color: text == null ? null : color.withValues(alpha: 0.08),
      onTap: onTap,
      minHeight: pill,
      padding: EdgeInsets.symmetric(horizontal: text == null ? 0 : 10),
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: text == null ? pill : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            HugeIcon(
              HugeIcons.slidersHorizontal,
              size: 16,
              color: text == null ? color.withValues(alpha: 0.7) : color,
            ),
            if (text != null) ...[
              const SizedBox(width: 6),
              Text(
                text,
                maxLines: 1,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: metrics.sheet || MobileLayout.isTouchPlatform
                  ? MobileLayout.minTouchTarget
                  : pill,
              minWidth: pill + 8,
            ),
            child: Center(child: chip),
          ),
        ),
      ),
    );
  }
}

/// One row of the model menu, of the reasoning menu and of the foot. Rest,
/// hover, press and selection share one shape ([StateSurface]); the chosen
/// row keeps its label in place and ends in the check.
class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.metrics,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onHover,
    this.leading,
    this.detail,
    this.trailing,
  });

  final _PickerMetrics metrics;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<bool>? onHover;
  final Widget? leading;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? theme.m3.onSelection : theme.colorScheme.onSurface;
    final nameStyle =
        (metrics.sheet ? theme.textTheme.bodyLarge : theme.textTheme.bodyMedium)
            ?.copyWith(
              color: fg,
              fontWeight: FontWeight.w400,
              letterSpacing: metrics.sheet ? 0.1 : null,
            );
    return Semantics(
      selected: selected,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: metrics.rowInset),
        child: StateSurface(
          borderRadius: BorderRadius.circular(metrics.rowRadius),
          selected: selected,
          selectedColor: theme.m3.selection,
          hoverColor: theme.m3.surfaceContainerHigh,
          onTap: onTap,
          onHover: onHover,
          minHeight: metrics.rowHeight,
          padding: EdgeInsets.symmetric(horizontal: metrics.rowPadding),
          child: Row(
            children: [
              if (leading case final icon?) ...[
                icon,
                SizedBox(width: metrics.tileGap),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: nameStyle,
                    ),
                    if (detail case final text? when text.isNotEmpty)
                      Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: selected
                              ? fg.withValues(alpha: 0.72)
                              : theme.m3.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing case final widget?) ...[
                const SizedBox(width: 8),
                widget,
              ],
              if (selected) ...[
                const SizedBox(width: 8),
                HugeIcon(
                  HugeIcons.tickBold,
                  color: fg,
                  size: metrics.checkSize,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
