// Shared composer control for Standard, picked models and reasoning.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/expressive/connected_group.dart';
import 'package:chuk_chat/shared/expressive/pill_geometry.dart';
import 'package:chuk_chat/app/shell/mobile/mobile_layout.dart';
import 'package:chuk_chat/features/chat/composer/composer_targets.dart';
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
    this.onOpenModelScreen,
    this.selectedModelId,
    this.modelLabel,
    this.customModelId,
    this.pickedModels = const <ChatModelChoice>[],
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

  /// Opens the full model screen, where the whole catalogue is browsed and
  /// providers are pinned.
  final VoidCallback? onOpenModelScreen;

  /// The models this reader has picked, in display order.
  final List<ChatModelChoice> pickedModels;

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

    final String? customId = mode == ChatMode.custom ? selectedModelId : null;
    return ComposerPill(
      height: height,
      semanticsLabel: 'Mode: $pillLabel',
      leading: customId != null && modelLogoAsset(customId) != null
          ? ModelLogo(modelId: customId, color: iconFg)
          : AppIcon(iconFor(mode), size: 18, color: iconFg),
      label: pillLabel,
      detail:
          reasoningLevels.length > 1 &&
              reasoningEffort != ChatModeService.reasoningOff
          ? _effortLabel(context, reasoningEffort)
          : null,
      onTap: () => _openModeMenu(context),
    );
  }

  /// One compact menu on every form factor: a drop-down at the pill on a
  /// desktop, a drop-up above the whole composer on a phone.
  Future<void> _openModeMenu(BuildContext context) async {
    final panel = _ModelPicker(selector: this);
    final frame = menuAbove;
    final lift = onDropdownLift;
    final pick = frame != null
        ? await showComposerPanel<VoidCallback>(
            context,
            frame: frame,
            panel: panel,
          )
        : await showAnchoredMenu<VoidCallback>(
            context,
            panel: panel,
            dropdown: lift == null
                ? null
                : (height: panel.height, onLift: lift),
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            minWidth: _ModelPicker.popupWidth,
            maxWidth: _ModelPicker.popupWidth,
          );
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

/// The composer's model menu (CHAT-448): what runs now, the few models the
/// reader picked, how hard it thinks, and the way to the model screen.
///
/// It is not the catalogue. Most turns run on one model, so the menu shows
/// [maxModels] at most; search, prices and providers are on the model screen
/// behind "More models".
class _ModelPicker extends StatefulWidget {
  _ModelPicker({required this.selector}) : models = _menuModels(selector);
  final ChatModeSelector selector;

  /// Standard's neighbours: the models the reader picked.
  final List<ChatModelChoice> models;

  static const double popupWidth = 328;

  /// The most picked models the menu lists.
  static const int maxModels = 4;

  /// The current (or the last custom) model first, then the picked ones.
  /// The server's Standard profile is not the same as its model picked by
  /// hand, so Standard keeps its own row.
  static List<ChatModelChoice> _menuModels(ChatModeSelector selector) {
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
    return choices.take(maxModels).toList(growable: false);
  }

  bool get _thinks =>
      selector.reasoningLevels.length > 1 &&
      selector.onReasoningEffortChanged != null;

  /// The exact height, for the desktop's drop-down: it makes the room below
  /// the pill before the menu is laid out.
  double get height =>
      16 +
      ComposerPanelRow.height +
      (selector.standardDetail == null ? 0 : ComposerPanelRow.detailHeight) +
      models.length * ComposerPanelRow.height +
      (_thinks ? ComposerPanelDivider.extent + _ThinkingRow.height : 0) +
      (selector.onOpenModelScreen == null
          ? 0
          : ComposerPanelDivider.extent + ComposerPanelRow.height);

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  ChatModeSelector get picker => widget.selector;

  /// The level shown. The menu stays open while the reader changes it.
  late String _effort = picker.reasoningEffort;

  void _pick(ChatModelChoice? model) {
    final bool current = model == null
        ? picker.mode == ChatMode.standard
        : picker.mode == ChatMode.custom && model.id == picker.selectedModelId;
    Navigator.pop<VoidCallback>(
      context,
      current
          ? null
          : model == null
          ? () => picker.onModeChanged(ChatMode.standard)
          : () => picker.onModelSelected?.call(model.id),
    );
  }

  void _setEffort(String level) {
    if (level == _effort) return;
    setState(() => _effort = level);
    picker.onReasoningEffortChanged?.call(level);
  }

  Widget _choice(ChatModelChoice? model) {
    final theme = Theme.of(context);
    final active = model == null
        ? picker.mode == ChatMode.standard
        : picker.mode == ChatMode.custom && model.id == picker.selectedModelId;
    final fg = active ? theme.m3.onSelection : theme.colorScheme.onSurface;
    return ComposerPanelRow(
      label: model == null
          ? 'Standard'
          : ChatModeSelector.stripLabPrefix(model.name),
      detail: model == null ? picker.standardDetail : null,
      leading: model == null
          ? AppIcon(Icons.bolt, size: 20, color: fg)
          : _RowLogo(model: model, color: fg),
      selected: active,
      onTap: () => _pick(model),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context);
    final more = picker.onOpenModelScreen;
    return ComposerPanelBody(
      children: [
        _choice(null),
        for (final model in widget.models) _choice(model),
        if (widget._thinks) ...[
          const ComposerPanelDivider(),
          _ThinkingRow(
            title: l?.pickerThinking ?? 'Thinking',
            levels: picker.reasoningLevels,
            selected: _effort,
            onSelected: _setEffort,
          ),
        ],
        if (more != null) ...[
          const ComposerPanelDivider(),
          ComposerPanelRow(
            label: l?.pickerMoreModels ?? 'More models',
            leading: HugeIcon(
              HugeIcons.gridView,
              size: 20,
              color: theme.m3.onSurfaceVariant,
            ),
            trailing: AppIcon(
              Icons.chevron_right,
              size: 18,
              color: theme.m3.onSurfaceVariant,
            ),
            selected: false,
            onTap: () => Navigator.pop<VoidCallback>(context, more),
          ),
        ],
      ],
    );
  }
}

/// How hard the model thinks: every level it supports, side by side, one tap
/// each. It used to be a second menu behind a small button.
class _ThinkingRow extends StatelessWidget {
  const _ThinkingRow({
    required this.title,
    required this.levels,
    required this.selected,
    required this.onSelected,
  });

  final String title;
  final List<String> levels;
  final String selected;
  final ValueChanged<String> onSelected;

  static double get _strip => MobileLayout.isTouchPlatform ? 44 : 36;
  static const double _titleHeight = 26;
  static double get height =>
      _titleHeight + math.max(PillGeometry.filterTapHeight, _strip);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: _titleHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                title,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.m3.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            // The strip of the Home | Chats | Sidekicks switch.
            child: ConnectedGroup(
              labels: [
                for (final level in levels) _effortLabel(context, level),
              ],
              selected: levels.indexOf(selected),
              onSelected: (i) => onSelected(levels[i]),
              margin: EdgeInsets.zero,
              height: _strip,
            ),
          ),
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
