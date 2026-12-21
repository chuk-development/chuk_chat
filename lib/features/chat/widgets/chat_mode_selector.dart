// Shared composer control for Standard, picked models and reasoning.
import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/widgets/anchored_menu.dart';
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
    this.menuAbove,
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

  /// The box the menu must open above, not only the pill: the phone
  /// composer card, so the menu never covers the text being typed. Null
  /// anchors the menu at the pill (desktop).
  final GlobalKey? menuAbove;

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

  /// One compact menu on every form factor: a drop-down at the pill on a
  /// desktop, a drop-up above the whole composer on a phone.
  Future<void> _openModeMenu(BuildContext context) async {
    final panel = _ModelPicker(selector: this);
    final Offset? above = menuAnchorAbove(context, menuAbove);
    final lift = above == null ? onDropdownLift : null;
    final pick = await showAnchoredMenu<VoidCallback>(
      context,
      panel: panel,
      dropdown: lift == null ? null : (height: panel.height, onLift: lift),
      anchorPoint: above,
      preferAbove: above != null,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      minWidth: _ModelPicker.popupWidth,
      maxWidth: _ModelPicker.popupWidth,
    );
    if (context.mounted) pick?.call();
  }

  /// Where the menu hangs when it has to clear [box]: the top edge of
  /// [box], at the pill's left edge (global). Null without a laid-out box.
  @visibleForTesting
  static Offset? menuAnchorAbove(BuildContext pill, GlobalKey? box) {
    final RenderObject? frame = box?.currentContext?.findRenderObject();
    final RenderObject? self = pill.findRenderObject();
    if (frame is! RenderBox || !frame.hasSize) return null;
    if (self is! RenderBox || !self.hasSize) return null;
    return Offset(
      self.localToGlobal(Offset.zero).dx,
      frame.localToGlobal(Offset.zero).dy,
    );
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
  _ModelPicker({required this.selector})
    : models = _orderedModels(selector),
      others = _otherModels(selector);
  final ChatModeSelector selector;

  /// Standard's neighbours: the models the reader picked.
  final List<ChatModelChoice> models;

  /// The rest of the catalogue.
  final List<ChatModelChoice> others;

  static const double popupWidth = 328;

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

  /// Sized against every row so that filtering never moves the search field.
  double get height {
    final rows = 1 + models.length + others.length;
    final headers = (models.isEmpty ? 0 : 1) + (others.isEmpty ? 0 : 1);
    final total =
        _searchBlock +
        10 +
        rows * _PickerRow.height +
        headers * _PickerRow.headerHeight +
        (selector.onOpenModelScreen == null ? 0 : 11 + _PickerRow.footHeight) +
        (selector.standardDetail == null ? 0 : 6);
    return total.clamp(160.0, 418.0);
  }

  /// The dense search field and its divider.
  static const double _searchBlock = 50;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  String? _hovered;
  ChatModeSelector get picker => widget.selector;

  @override
  void initState() {
    super.initState();
    // A pointer user types straight away; a phone keeps its keyboard down
    // until the field is tapped, so the list is not half covered.
    if (!MobileLayout.isTouchPlatform) {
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
    final value = await showAnchoredMenu<String>(
      row,
      besideAnchor: MediaQuery.sizeOf(context).width >= 520,
      minWidth: 166,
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
        active || MobileLayout.isTouchPlatform || _hovered == model?.id;
    final optionLabel =
        AppLocalizations.of(context)?.pickerReasoning ?? 'Reasoning';

    return Builder(
      builder: (row) => _PickerRow(
        label: label,
        detail: detail,
        leading: standard
            ? AppIcon(Icons.bolt, size: 18, color: fg)
            : _RowLogo(model: model, color: fg),
        selected: active,
        value: active && adjustable
            ? _effortLabel(context, picker.reasoningEffort)
            : null,
        onTap: () => _pick(model),
        onHover: (over) {
          if (!adjustable || active) return;
          if (over || _hovered == model?.id) {
            setState(() => _hovered = over ? model?.id : null);
          }
        },
        trailing: adjustable && showOptions
            ? SizedBox.square(
                dimension: _PickerRow.height,
                child: IconButton(
                  tooltip: '$optionLabel · $label',
                  icon: HugeIcon(
                    HugeIcons.slidersHorizontal,
                    size: 18,
                    color: fg,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => _options(row, model, levels, active),
                ),
              )
            : null,
      ),
    );
  }

  Widget _header(String text) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _PickerRow.headerHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 3),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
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

    final search = TextField(
      controller: _search,
      focusNode: _searchFocus,
      style: theme.textTheme.bodyMedium,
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
      decoration: InputDecoration(
        isDense: true,
        hintText: l?.searchModels ?? 'Search models…',
        hintStyle: theme.textTheme.bodyMedium?.copyWith(
          color: theme.m3.onSurfaceVariant,
        ),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        prefixIcon: AppIcon(
          Icons.search,
          size: 18,
          color: theme.m3.onSurfaceVariant,
        ),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                onPressed: () => setState(() {
                  _search.clear();
                  _query = '';
                }),
                icon: const AppIcon(Icons.close, size: 17),
              ),
      ),
    );

    final more = picker.onOpenModelScreen;
    return SizedBox(
      height: widget.height,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          search,
          const Divider(height: 1, indent: 14, endIndent: 14),
          Expanded(
            child: empty
                ? Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      l?.pickerNoMatches ?? 'No matching models',
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                : ListView.builder(
                    primary: false,
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    itemCount: entries.length,
                    itemBuilder: (_, i) {
                      final entry = entries[i];
                      if (entry.header case final String text) {
                        return _header(text);
                      }
                      final model = entry.model;
                      return _choice(
                        model,
                        other: model != null && otherIds.contains(model.id),
                      );
                    },
                  ),
          ),
          if (more != null) ...[
            const Divider(height: 1, indent: 14, endIndent: 14),
            Padding(
              padding: const EdgeInsets.all(5),
              child: StateSurface(
                minHeight: _PickerRow.footHeight,
                borderRadius: BorderRadius.circular(12),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                onTap: () => Navigator.pop<VoidCallback>(context, more),
                child: Row(
                  children: [
                    HugeIcon(
                      HugeIcons.settings02,
                      size: 18,
                      color: theme.m3.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l?.pickerManageModels ?? 'Manage models',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    AppIcon(
                      Icons.chevron_right,
                      size: 17,
                      color: theme.m3.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The lab logo at the head of a model row, in the 18 px slot every row
/// icon uses. A lab the app has no logo for shows its initial, small, in the
/// same slot, so every name starts at the same x.
class _RowLogo extends StatelessWidget {
  const _RowLogo({required this.model, required this.color});

  final ChatModelChoice model;
  final Color color;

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
    if (modelLogoAsset(model.id) != null) {
      return ModelLogo(modelId: model.id, color: color);
    }
    return SizedBox.square(
      dimension: 18,
      child: Center(
        child: Text(
          _monogram(model),
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: color, fontWeight: FontWeight.w700, height: 1),
        ),
      ),
    );
  }
}

/// One row of the model menu and of the reasoning menu. Rest, hover, press
/// and selection share one shape ([StateSurface]); the chosen row keeps its
/// label in place and ends in the check.
class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onHover,
    this.leading,
    this.detail,
    this.value,
    this.trailing,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<bool>? onHover;
  final Widget? leading;
  final String? detail;
  final String? value;
  final Widget? trailing;

  /// 38 under a pointer, the 48 dp touch target under a finger.
  static double get height => MobileLayout.isTouchPlatform ? 48 : 38;

  /// The "Manage models" foot.
  static double get footHeight => MobileLayout.isTouchPlatform ? 48 : 40;

  /// A section label ("Your models").
  static double get headerHeight => MobileLayout.isTouchPlatform ? 28 : 24;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? theme.m3.onSelection : theme.colorScheme.onSurface;
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: StateSurface(
          borderRadius: BorderRadius.circular(12),
          selected: selected,
          selectedColor: theme.m3.selection,
          hoverColor: theme.m3.surfaceContainerHigh,
          onTap: onTap,
          onHover: onHover,
          minHeight: height,
          padding: EdgeInsets.only(left: 11, right: trailing == null ? 11 : 6),
          child: Row(
            children: [
              if (leading case final icon?) ...[
                icon,
                const SizedBox(width: 10),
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
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    if (detail case final text? when text.isNotEmpty)
                      Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fg.withValues(alpha: 0.72),
                        ),
                      ),
                  ],
                ),
              ),
              if (value case final text?) ...[
                const SizedBox(width: 6),
                Text(
                  text,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg.withValues(alpha: 0.75),
                  ),
                ),
              ],
              if (selected) ...[
                const SizedBox(width: 6),
                HugeIcon(HugeIcons.tickBold, color: fg, size: 19),
              ],
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
