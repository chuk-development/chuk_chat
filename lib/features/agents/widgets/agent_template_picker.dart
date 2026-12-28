/// "New agent": pick a template (or the blank agent), then name it and
/// create it (bead chuk_chat-dsh0).
///
/// Two steps in one surface — a bottom sheet on the phone, a centred dialog
/// on a desktop window (`showAgentsSheetOrDialog`, docs/DESIGN.md §14.6):
///
///  1. **Pick.** chuk's search pill, the filter pill (All / Work / Watch /
///     Life) and the templates as expressive rows: the face the agent
///     will get, its name and one line about it. "Blank agent" sits on
///     top, so the old way in is one tap away.
///  2. **Name.** The name field, pre-filled from the template (the blank one
///     gets the suggested adjective-noun name), the starter automation as a
///     switch that is OFF until the user turns it on (above the fold, so it
///     is never missed), what the template works with and its instructions
///     to read. Back returns to the list.
///
/// The picker decides nothing on the wire. It pops a [AgentCreateRequest];
/// the shell adds the agent, sends `agent_create` (with the template's
/// persona) and, only when the switch is on, the starter `automation_create`.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/roster/agent_templates.dart';
import 'package:chuk_chat/shared/expressive/agent_face.dart';
import 'package:chuk_chat/shared/expressive/connected_group.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/agents/desktop/desktop_dialog.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/components/app_sheet.dart';
import 'package:chuk_chat/shared/components/app_search_field.dart';

/// What the user asked for. [template] null is the blank agent.
@immutable
class AgentCreateRequest {
  const AgentCreateRequest({
    required this.name,
    this.template,
    this.startAutomation = false,
  });

  /// Trimmed, never empty.
  final String name;
  final AgentTemplate? template;

  /// True only when the template has a starter and the user switched it on.
  final bool startAutomation;
}

/// Opens the picker. Null when the user cancelled.
Future<AgentCreateRequest?> showAgentTemplatePicker(
  BuildContext context, {
  required String suggestedName,
}) => showAgentsSheetOrDialog<AgentCreateRequest>(
  context: context,
  builder: (_) => AgentTemplatePicker(suggestedName: suggestedName),
);

class AgentTemplatePicker extends StatefulWidget {
  const AgentTemplatePicker({
    super.key,
    required this.suggestedName,
    this.templates = kAgentTemplates,
  });

  /// The name the blank agent starts with.
  final String suggestedName;
  final List<AgentTemplate> templates;

  @override
  State<AgentTemplatePicker> createState() => _AgentTemplatePickerState();
}

/// The filter segments, in order. Null is "All".
const List<AgentTemplateCategory?> _segments = <AgentTemplateCategory?>[
  null,
  AgentTemplateCategory.work,
  AgentTemplateCategory.watch,
  AgentTemplateCategory.personal,
];

class _AgentTemplatePickerState extends State<AgentTemplatePicker> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final TextEditingController _name = TextEditingController();

  int _segment = 0;

  /// False on the list, true on the name step.
  bool _naming = false;
  AgentTemplate? _template;
  bool _startAutomation = false;
  String? _nameError;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _name.dispose();
    super.dispose();
  }

  AppLocalizations get _l =>
      AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

  /// The templates the filter pill and the search field leave. The search
  /// reads the localized name and description, so a German reader finds
  /// "Reise" and an English one "trip".
  List<AgentTemplate> _visible(AppLocalizations l) {
    final AgentTemplateCategory? category = _segments[_segment];
    final String query = _search.text.trim().toLowerCase();
    return <AgentTemplate>[
      for (final AgentTemplate template in widget.templates)
        if ((category == null || template.category == category) &&
            (query.isEmpty ||
                l.tpl(template.nameKey).toLowerCase().contains(query) ||
                l.tpl(template.descriptionKey).toLowerCase().contains(query)))
          template,
    ];
  }

  void _choose(AgentTemplate? template) {
    setState(() {
      _template = template;
      _naming = true;
      _startAutomation = false;
      _nameError = null;
      _name.text = template == null
          ? widget.suggestedName
          : _l.tpl(template.nameKey);
    });
  }

  void _back() => setState(() {
    _naming = false;
    _nameError = null;
  });

  void _create() {
    final String name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = _l.tplNameEmpty);
      return;
    }
    Navigator.of(context).pop(
      AgentCreateRequest(
        name: name,
        template: _template,
        startAutomation: _startAutomation && _template?.starter != null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      child: _naming ? _nameStep(isAgentsDesktop(context)) : _pickStep(),
    );
  }

  // --- step 1: pick ------------------------------------------------------

  Widget _pickStep() {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l = _l;
    return AppSheetFrame(
      key: const ValueKey<String>('tpl-step-pick'),
      title: l.tplPickerTitle,
      subtitle: l.tplPickerSubtitle,
      scrollable: false,
      header: Padding(
        padding: const EdgeInsets.fromLTRB(
          kAppSheetPillInset,
          2,
          kAppSheetPillInset,
          10,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppSearchField(
              key: const ValueKey<String>('tpl-search'),
              controller: _search,
              focusNode: _searchFocus,
              hintText: l.tplSearchHint,
            ),
            const SizedBox(height: 10),
            ConnectedGroup(
              key: const ValueKey<String>('tpl-categories'),
              margin: EdgeInsets.zero,
              labels: <String>[
                l.tplCategoryAll,
                l.tplCategoryWork,
                l.tplCategoryWatch,
                l.tplCategoryPersonal,
              ],
              selected: _segment,
              onSelected: (int index) => setState(() => _segment = index),
            ),
          ],
        ),
      ),
      child: ListenableBuilder(
        listenable: _search,
        builder: (BuildContext context, _) {
          final List<AgentTemplate> rows = _visible(l);
          return ListView(
            key: const ValueKey<String>('tpl-list'),
            shrinkWrap: true,
            padding: appSheetListPadding(context),
            children: <Widget>[
              // The blank agent is the old way in. It stays on top
              // while the user browses, and steps aside for a search.
              if (_search.text.trim().isEmpty) ...<Widget>[
                ExpressiveGroup(
                  children: <Widget>[
                    ExpressiveRow(
                      key: const ValueKey<String>('tpl-blank'),
                      leading: const AgentTemplateFace(template: null),
                      title: l.tplBlankName,
                      subtitle: l.tplBlankDesc,
                      onTap: () => _choose(null),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    l.tplNoMatch,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                ExpressiveGroup(
                  children: <Widget>[
                    for (final AgentTemplate template in rows)
                      ExpressiveRow(
                        key: ValueKey<String>('tpl-${template.id}'),
                        leading: AgentTemplateFace(template: template),
                        title: l.tpl(template.nameKey),
                        subtitle: l.tpl(template.descriptionKey),
                        onTap: () => _choose(template),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  // --- step 2: name ------------------------------------------------------

  Widget _nameStep(bool desk) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    final AppLocalizations l = _l;
    final AgentTemplate? template = _template;
    final AgentStarterAutomation? starter = template?.starter;
    return AppSheetFrame(
      key: const ValueKey<String>('tpl-step-name'),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FloatingHeaderButton(
            key: const ValueKey<String>('tpl-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: l.tplBack,
            onPressed: _back,
          ),
          const SizedBox(width: 12),
          AgentTemplateFace(template: template, size: 44),
        ],
      ),
      title: template == null ? l.tplBlankName : l.tpl(template.nameKey),
      subtitle: template == null
          ? l.tplBlankDesc
          : l.tpl(template.descriptionKey),
      footer: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: ExpressiveButton(
          key: const ValueKey<String>('tpl-create'),
          label: l.tplCreate,
          dense: desk,
          onTap: _create,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _label(l.tplNameLabel),
          TextField(
            key: const ValueKey<String>('tpl-name'),
            controller: _name,
            autofocus: template == null,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            cursorColor: scheme.primary,
            style: (desk ? text.bodyLarge : text.titleMedium)?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: scheme.surfaceContainerHighest,
              hintText: l.tplNameHint,
              errorText: _nameError,
              helperText: _nameError == null ? l.tplNameLater : null,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: _fieldBorder,
              enabledBorder: _fieldBorder,
              focusedBorder: _fieldBorder,
              errorBorder: _fieldBorder,
              focusedErrorBorder: _fieldBorder,
            ),
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
            onSubmitted: (_) => _create(),
          ),
          if (starter != null) ...<Widget>[
            const SizedBox(height: 16),
            _label(l.tplStarterTitle),
            ExpressiveGroup(
              children: <Widget>[
                ExpressiveSwitchRow(
                  key: const ValueKey<String>('tpl-starter'),
                  title: l.tpl(starter.nameKey),
                  subtitle: l.tpl(starter.whenKey),
                  value: _startAutomation,
                  onChanged: (bool on) => setState(() => _startAutomation = on),
                ),
              ],
            ),
          ],
          if (template != null && template.tools.isNotEmpty) ...<Widget>[
            const SizedBox(height: 16),
            _label(l.tplUses),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final AgentTemplateTool tool in template.tools)
                  _ToolChip(label: l.tpl('tpl.tool.${tool.name}')),
              ],
            ),
          ],
          if (template != null) ...<Widget>[
            const SizedBox(height: 16),
            _label(l.tplPersonaTitle),
            Container(
              key: const ValueKey<String>('tpl-persona'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                template.persona,
                style: text.bodySmall?.copyWith(
                  color: scheme.onSurface,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l.tplPersonaNote,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _label(String label) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

final OutlineInputBorder _fieldBorder = OutlineInputBorder(
  borderRadius: BorderRadius.circular(kRadiusField),
  borderSide: BorderSide.none,
);

/// One "works with" hint. A quiet filled capsule: it states, it does not act.
class _ToolChip extends StatelessWidget {
  const _ToolChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// The face a template's agent gets: its silhouette in its colour, with
/// the template's icon inside. The blank agent is a quiet round "+".
class AgentTemplateFace extends StatelessWidget {
  const AgentTemplateFace({super.key, required this.template, this.size = 42});

  final AgentTemplate? template;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final AgentTemplate? t = template;
    final Color fill = t == null
        ? scheme.surfaceContainerHighest
        : Color(t.accent);
    final Color glyph = t == null
        ? scheme.onSurfaceVariant
        : readableOnFill(fill, Colors.white);
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: fill,
          shape: t == null
              ? const CircleBorder()
              : agentAvatarShape(t.id, t.shape, size),
        ),
        child: Center(
          child: HugeIcon(
            t?.icon ?? HugeIcons.plusSign,
            size: size * 0.48,
            color: glyph,
          ),
        ),
      ),
    );
  }
}
