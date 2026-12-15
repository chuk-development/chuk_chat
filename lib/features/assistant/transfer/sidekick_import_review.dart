/// The review step of the Sidekick import (CHAT-267): every line the import
/// found, before anything is saved. The user edits the profile and the
/// instructions, removes notes, drops the archive, then saves.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/assistant/transfer/sidekick_import_controller.dart';
import 'package:chuk_chat/features/assistant/transfer/transfer_models.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';

class SidekickImportReview extends StatefulWidget {
  const SidekickImportReview({super.key, required this.controller});

  final SidekickImportController controller;

  @override
  State<SidekickImportReview> createState() => _SidekickImportReviewState();
}

class _SidekickImportReviewState extends State<SidekickImportReview> {
  late final TextEditingController _profile = TextEditingController(
    text: widget.controller.profile,
  );
  late final TextEditingController _instructions = TextEditingController(
    text: widget.controller.instructions,
  );

  SidekickImportController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_sync);
  }

  @override
  void dispose() {
    _c.removeListener(_sync);
    _profile.dispose();
    _instructions.dispose();
    super.dispose();
  }

  /// The distil step adds lines while the page is open: show them.
  void _sync() {
    if (_profile.text != _c.profile) _profile.text = _c.profile;
    if (_instructions.text != _c.instructions) {
      _instructions.text = _c.instructions;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int notes = _c.notes.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Check every line. Only what you keep is saved to '
          '${_c.agentName}. Remove what is wrong or private.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (_c.error case final String error) ...<Widget>[
          const SizedBox(height: 12),
          ExpressiveInfoCard(
            key: const ValueKey<String>('import-review-error'),
            icon: Icons.error_outline,
            tone: scheme.error,
            text: error,
          ),
        ],
        ExpressiveSectionHeader('About you'),
        _field(
          key: const ValueKey<String>('import-profile'),
          controller: _profile,
          hint: 'Name, place, work, languages',
          onChanged: _c.setProfile,
        ),
        _counter(
          _profile.text.trim().length,
          SidekickMemoryLimits.profileChars,
          'Added to the profile ${_c.agentName} reads in every chat.',
        ),
        ExpressiveSectionHeader('How to answer'),
        _field(
          key: const ValueKey<String>('import-instructions'),
          controller: _instructions,
          hint: 'Tone, length, language, things to always or never do',
          onChanged: _c.setInstructions,
        ),
        _counter(
          _instructions.text.trim().length,
          SidekickMemoryLimits.instructionsChars,
          'Added to the standing orders. They apply in every chat.',
        ),
        ExpressiveSectionHeader(notes == 0 ? 'Notes' : 'Notes ($notes)'),
        if (notes == 0)
          _quiet('No notes. Profile and instructions above are still saved.')
        else
          ExpressiveGroup(
            children: <Widget>[
              for (final ImportItem item in _c.notes)
                ExpressiveRow(
                  key: ValueKey<String>('import-note-${item.dedupeKey}'),
                  title: item.text,
                  titleMaxLines: 4,
                  subtitle:
                      '${item.kind.label} · ${item.origin.label}'
                      '${item.date == null ? '' : ' · ${item.date}'}',
                  trailing: ExpressiveIconButton(
                    icon: Icons.close,
                    size: 40,
                    tooltip: 'Remove',
                    onTap: () => _c.removeNote(item),
                  ),
                ),
            ],
          ),
        if (_c.tooManyNotes)
          _counter(
            notes,
            SidekickMemoryLimits.importNotes,
            'Remove some notes: one import keeps at most '
            '${SidekickMemoryLimits.importNotes}.',
          ),
        if (_c.archive.isNotEmpty) ...<Widget>[
          ExpressiveSectionHeader('Old chats'),
          ExpressiveGroup(
            children: <Widget>[
              ExpressiveRow(
                key: const ValueKey<String>('import-archive'),
                icon: Icons.archive_outlined,
                title: '${_c.archive.length} chats as an archive',
                titleMaxLines: 2,
                subtitle:
                    'Files in imported/${_c.source.wire}, marked as '
                    'imported. ${_c.agentName} can search them.',
                trailing: ExpressiveIconButton(
                  icon: Icons.close,
                  size: 40,
                  tooltip: 'Do not save the chats',
                  onTap: _c.dropArchive,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        Center(
          child: ExpressiveButton(
            key: const ValueKey<String>('import-save'),
            icon: Icons.check,
            label: 'Save to ${_c.agentName}',
            onTap: _c.canSave ? () => _c.save() : () {},
            color: _c.canSave ? null : scheme.surfaceContainerHighest,
            onColor: _c.canSave ? null : scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required String hint,
    required ValueChanged<String> onChanged,
  }) => ExpressiveField(
    child: TextField(
      key: key,
      controller: controller,
      minLines: 2,
      maxLines: 8,
      onChanged: (String v) {
        onChanged(v);
        setState(() {});
      },
      decoration: InputDecoration(
        hintText: hint,
        border: InputBorder.none,
        filled: false,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
      ),
    ),
  );

  Widget _counter(int used, int limit, String note) {
    final ThemeData theme = Theme.of(context);
    final bool over = used > limit;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$used / $limit',
            style: theme.textTheme.bodySmall?.copyWith(
              color: over
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurfaceVariant,
              fontWeight: over ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _quiet(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 0, 6, 0),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}
