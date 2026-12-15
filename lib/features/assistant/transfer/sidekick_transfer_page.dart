/// Import and export for one Sidekick (CHAT-267).
///
/// Import: the official export file of another assistant (read on this
/// device, on a background isolate), or the copy-paste prompt. Then an
/// optional distil step with the Sidekick's own model, a review of every
/// line, and the save to the host (`memory_import`).
///
/// Export: the Sidekick's memory (`memory_export`), optionally its chats, as
/// a ZIP in the documented `chuk-sidekick-export` format, plus a prompt the
/// user can paste into another assistant.
///
/// Research and formats: docs/agents/IMPORT_FROM_OTHER_ASSISTANTS.md.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/features/assistant/transfer/export_reader.dart';
import 'package:chuk_chat/features/assistant/transfer/memory_prompt.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_export_format.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_import_controller.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_memory_transfer.dart';
import 'package:chuk_chat/features/assistant/transfer/transfer_models.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/shared/expressive/motion.dart';
import 'package:chuk_chat/shared/theme/chat_font_resolver.dart'
    show kFontFamilyJetBrainsMono;
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:chuk_chat/features/settings/widgets/settings_surface.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_import_review.dart';

enum SidekickTransferMode { home, file, prompt, export }

/// Loads the chats of the export. Tests pass their own.
typedef SidekickChatsLoader = Future<List<SidekickExportChat>> Function(
  List<String> threadKeys,
);

class SidekickTransferPage extends StatefulWidget {
  const SidekickTransferPage({
    super.key,
    required this.agentId,
    required this.agentName,
    this.threadKeys = const <String>[],
    this.controller,
    this.transfer,
    this.initialMode = SidekickTransferMode.home,
    this.pickFile,
    this.saveFile,
    this.loadChats,
  });

  final String agentId;
  final String agentName;

  /// The Sidekick's chats on this device (for the optional chats export).
  /// The first one is the key its own model is stored under.
  final List<String> threadKeys;
  final SidekickImportController? controller;
  final SidekickMemoryTransfer? transfer;
  final SidekickTransferMode initialMode;

  /// Picks the export file; returns its path. Tests pass their own.
  final Future<String?> Function()? pickFile;

  /// Saves the export ZIP; returns where, or null when cancelled.
  final Future<String?> Function(Uint8List bytes, String name)? saveFile;
  final SidekickChatsLoader? loadChats;

  static Future<void> open(
    BuildContext context, {
    required String agentId,
    required String agentName,
    List<String> threadKeys = const <String>[],
  }) => openSettingsSurface(
    context,
    (_) => SidekickTransferPage(
      agentId: agentId,
      agentName: agentName,
      threadKeys: threadKeys,
    ),
  );

  @override
  State<SidekickTransferPage> createState() => _SidekickTransferPageState();
}

class _SidekickTransferPageState extends State<SidekickTransferPage> {
  late final SidekickImportController _c =
      widget.controller ??
      SidekickImportController(
        agentId: widget.agentId,
        agentName: widget.agentName,
        threadKey: widget.threadKeys.isEmpty ? null : widget.threadKeys.first,
        transfer: widget.transfer,
      );
  late SidekickTransferMode _mode = widget.initialMode;
  final TextEditingController _answer = TextEditingController();

  // Export.
  bool _exportChats = false;
  bool _exporting = false;
  String? _exportError;
  SidekickExport? _exported;

  SidekickMemoryTransfer get _transfer =>
      widget.transfer ?? SidekickMemoryTransfer.instance;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    if (widget.controller == null) _c.dispose();
    _answer.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _go(SidekickTransferMode mode) {
    _c.reset();
    setState(() => _mode = mode);
  }

  String get _title => switch (_mode) {
    SidekickTransferMode.home => 'Import & export',
    SidekickTransferMode.file => 'Import from a file',
    SidekickTransferMode.prompt => 'Import with a prompt',
    SidekickTransferMode.export => 'Export ${widget.agentName}',
  };

  @override
  Widget build(BuildContext context) {
    final bool atHome = _mode == SidekickTransferMode.home;
    return PopScope(
      canPop: atHome || widget.initialMode != SidekickTransferMode.home,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _go(SidekickTransferMode.home);
      },
      child: FloatingPageScaffold(
        appBar: FloatingAppBar(title: Text(_title)),
        body: Builder(
          builder: (BuildContext context) => SettingsListView(
            key: ValueKey<String>('sidekick-transfer-${_mode.name}'),
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: switch (_mode) {
              SidekickTransferMode.home => _home(context),
              SidekickTransferMode.file => _file(context),
              SidekickTransferMode.prompt => _prompt(context),
              SidekickTransferMode.export => _export(context),
            },
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ home --

  List<Widget> _home(BuildContext context) => <Widget>[
    _lead(
      context,
      'Bring what another assistant knows about you to ${widget.agentName}, '
      'or take ${widget.agentName}\'s memory with you.',
    ),
    const ExpressiveSectionHeader('Import'),
    ExpressiveGroup(
      children: <Widget>[
        if (kExportFilesSupported)
          ExpressiveRow(
            key: const ValueKey<String>('transfer-file'),
            icon: Icons.insert_drive_file_outlined,
            title: 'From an export file',
            titleMaxLines: 2,
            subtitle:
                'ChatGPT, Claude, Grok, Gemini, DeepSeek or a Sidekick ZIP',
            onTap: () => _go(SidekickTransferMode.file),
          ),
        ExpressiveRow(
          key: const ValueKey<String>('transfer-prompt'),
          icon: Icons.content_paste_rounded,
          title: 'Copy a prompt, paste the answer',
          titleMaxLines: 2,
          subtitle: 'Fast, and works with any assistant',
          onTap: () => _go(SidekickTransferMode.prompt),
        ),
      ],
    ),
    const ExpressiveSectionHeader('Export'),
    ExpressiveGroup(
      children: <Widget>[
        ExpressiveRow(
          key: const ValueKey<String>('transfer-export'),
          icon: Icons.ios_share_rounded,
          title: 'Export ${widget.agentName}',
          titleMaxLines: 2,
          subtitle:
              'A ZIP with memory and instructions, and a prompt for '
              'another assistant',
          onTap: () => _go(SidekickTransferMode.export),
        ),
      ],
    ),
    const SizedBox(height: 16),
    const ExpressiveInfoCard(
      icon: Icons.verified_rounded,
      text:
          'The file is read on this device. Only the lines you keep go to '
          'your computer, sealed like every chat. Reading your old chats '
          'with the Sidekick\'s model is optional and costs tokens.',
    ),
  ];

  Widget _lead(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  /// The assistant picker, one row each, the picked one with a check.
  Widget _sources({required bool fileMode}) {
    final List<AssistantSource> list = <AssistantSource>[
      AssistantSource.chatgpt,
      AssistantSource.claude,
      AssistantSource.gemini,
      AssistantSource.grok,
      AssistantSource.deepseek,
      if (fileMode) AssistantSource.sidekick else AssistantSource.other,
    ];
    return ExpressiveGroup(
      children: <Widget>[
        for (final AssistantSource s in list)
          ExpressiveRow(
            key: ValueKey<String>('transfer-source-${s.name}'),
            title: s.label,
            trailing: _c.source == s
                ? AppIcon(
                    Icons.check_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  )
                : null,
            onTap: () => _c.setSource(s),
          ),
      ],
    );
  }

  // ------------------------------------------------------------ file --

  List<Widget> _file(BuildContext context) {
    final ImportStage stage = _c.stage;
    if (stage != ImportStage.choose) return _flow(context);
    final String? steps = _c.source.exportSteps;
    return <Widget>[
      _lead(context, 'Which assistant is the export from?'),
      const ExpressiveSectionHeader('Assistant'),
      _sources(fileMode: true),
      if (steps != null) ...<Widget>[
        const ExpressiveSectionHeader('Get the file'),
        ExpressiveInfoCard(icon: Icons.file_download_outlined, text: steps),
      ],
      const SizedBox(height: 8),
      ExpressiveGroup(
        children: <Widget>[
          ExpressiveSwitchRow(
            key: const ValueKey<String>('transfer-archive'),
            icon: Icons.archive_outlined,
            title: 'Also keep the old chats',
            subtitle:
                'As a searchable archive in the Sidekick\'s files, '
                'marked as imported',
            value: _c.includeArchive,
            onChanged: _c.setIncludeArchive,
          ),
        ],
      ),
      if (_c.error case final String error) ...<Widget>[
        const SizedBox(height: 12),
        _errorCard(context, error),
      ],
      const SizedBox(height: 24),
      Center(
        child: ExpressiveButton(
          key: const ValueKey<String>('transfer-pick'),
          icon: Icons.folder_open_rounded,
          label: 'Choose the file',
          onTap: () => unawaited(_pick()),
        ),
      ),
    ];
  }

  Future<void> _pick() async {
    final String? path = await (widget.pickFile ?? _pickWithPicker)();
    if (path == null) return;
    await _c.readFile(path);
  }

  static Future<String?> _pickWithPicker() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['zip', 'json'],
    );
    if (result.isEmpty) return null;
    return result.first.path;
  }

  /// The stages after the start, the same for file and prompt.
  List<Widget> _flow(BuildContext context) {
    final ParsedExport? p = _c.parsed;
    switch (_c.stage) {
      case ImportStage.choose:
        return const <Widget>[];
      case ImportStage.reading:
        return <Widget>[
          _busy(context, 'Reading the export on this device…', null),
        ];
      case ImportStage.found:
        return <Widget>[
          if (p != null) _summary(context, p),
          const SizedBox(height: 8),
          _distillCard(context),
          const SizedBox(height: 24),
          Center(
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: <Widget>[
                ExpressiveButton(
                  key: const ValueKey<String>('transfer-distill'),
                  icon: Icons.auto_awesome_outlined,
                  label: 'Find facts',
                  onTap: () => unawaited(_c.distill()),
                ),
                ExpressiveButton(
                  key: const ValueKey<String>('transfer-skip-distill'),
                  label: 'Skip',
                  tonal: true,
                  onTap: _c.skipDistill,
                ),
              ],
            ),
          ),
        ];
      case ImportStage.distilling:
        final (int done, int total) = _c.progress;
        return <Widget>[
          _busy(
            context,
            'Reading part ${done + 1 > total ? total : done + 1} of $total '
            'with ${_c.model?.modelId ?? 'the Sidekick\'s model'}…',
            total == 0 ? null : done / total,
          ),
          const SizedBox(height: 16),
          Center(
            child: ExpressiveButton(
              label: 'Stop',
              tonal: true,
              onTap: _c.cancelDistill,
            ),
          ),
        ];
      case ImportStage.review:
        return <Widget>[
          if (p != null &&
              (p.conversationCount > 0 || p.warnings.isNotEmpty)) ...<Widget>[
            _summary(context, p),
            const SizedBox(height: 16),
          ],
          if (p != null &&
              _c.canDistill &&
              _c.model == null &&
              !_c.notes.any(
                (ImportItem i) => i.origin == ImportOrigin.distilled,
              )) ...<Widget>[
            ExpressiveGroup(
              children: <Widget>[
                ExpressiveRow(
                  key: const ValueKey<String>('transfer-distill-more'),
                  icon: Icons.auto_awesome_outlined,
                  title: 'Find more facts in your old chats',
                  titleMaxLines: 2,
                  subtitle: _distillCost(),
                  onTap: () => unawaited(_c.distill()),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          SidekickImportReview(controller: _c),
        ];
      case ImportStage.saving:
        final (int done, int total) = _c.progress;
        return <Widget>[
          _busy(
            context,
            'Saving to ${widget.agentName} on your computer…',
            total <= 1 ? null : done / total,
          ),
        ];
      case ImportStage.done:
        return _done(context);
    }
  }

  Widget _summary(BuildContext context, ParsedExport p) {
    final List<String> found = <String>[
      if (p.conversationCount > 0) '${p.conversationCount} chats',
      if (p.userLines.isNotEmpty) '${p.userLines.length} of your messages',
      if (p.memoryItems.isNotEmpty) '${p.memoryItems.length} memory entries',
      if ((p.instructions ?? '').isNotEmpty || (p.profile ?? '').isNotEmpty)
        'custom instructions',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ExpressiveInfoCard(
          key: const ValueKey<String>('transfer-summary'),
          icon: Icons.check_circle_outline,
          text: found.isEmpty
              ? 'The ${p.source.label} export was read.'
              : 'From ${p.source.label}: ${found.join(', ')}.',
        ),
        for (final String w in p.warnings) ...<Widget>[
          const SizedBox(height: 8),
          ExpressiveInfoCard(icon: Icons.info_outline, text: w),
        ],
      ],
    );
  }

  String _distillCost() =>
      'Sends up to ${_fmt(_c.distillChars)} characters of your own messages '
      '(not the answers) to the Sidekick\'s model, about '
      '${_fmt(_c.distillTokens)} tokens. This costs tokens.';

  Widget _distillCard(BuildContext context) => ExpressiveInfoCard(
    key: const ValueKey<String>('transfer-distill-cost'),
    icon: Icons.auto_awesome_outlined,
    text:
        'This export has no saved memory. ${widget.agentName}\'s model can '
        'read your own messages and list lasting facts about you for you to '
        'check. ${_distillCost()}',
  );

  static String _joinAnd(List<String> parts) => parts.length < 2
      ? parts.join()
      : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

  static String _fmt(int n) {
    final String s = n.toString();
    final StringBuffer b = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
      b.write(s[i]);
    }
    return b.toString();
  }

  Widget _busy(BuildContext context, String text, double? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Column(
      children: <Widget>[
        SizedBox(
          width: 220,
          child: LinearProgressIndicator(
            value: value,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    ),
  );

  Widget _errorCard(BuildContext context, String text) => ExpressiveInfoCard(
    icon: Icons.error_outline,
    tone: Theme.of(context).colorScheme.error,
    text: text,
  );

  List<Widget> _done(BuildContext context) {
    final MemoryImportOutcome? o = _c.outcome;
    final List<String> saved = <String>[
      if (o != null && o.notesAdded > 0) '${o.notesAdded} notes',
      if (o != null && o.sections.contains('profile')) 'the profile',
      if (o != null && o.sections.contains('standing_orders'))
        'the instructions',
      if (o != null && o.archiveFiles > 0) '${o.archiveFiles} archived chats',
    ];
    return <Widget>[
      ExpressiveInfoCard(
        key: const ValueKey<String>('transfer-done'),
        icon: Icons.check_circle_outline,
        text: saved.isEmpty
            ? 'Nothing new was saved: ${widget.agentName} already knew it.'
            : 'Saved ${_joinAnd(saved)} to ${widget.agentName}. '
                  'It applies from the next chat.',
      ),
      const SizedBox(height: 24),
      Center(
        child: ExpressiveButton(
          label: 'Done',
          icon: Icons.check,
          onTap: () => Navigator.of(context).maybePop(),
        ),
      ),
    ];
  }

  // ---------------------------------------------------------- prompt --

  List<Widget> _prompt(BuildContext context) {
    if (_c.stage != ImportStage.choose) return _flow(context);
    final ThemeData theme = Theme.of(context);
    final String prompt = memoryDumpPrompt(_c.source);
    return <Widget>[
      _lead(context, 'Which assistant knows you?'),
      const ExpressiveSectionHeader('Assistant'),
      _sources(fileMode: false),
      const ExpressiveSectionHeader('1. Copy this prompt into it'),
      Container(
        key: const ValueKey<String>('transfer-prompt-text'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        constraints: const BoxConstraints(maxHeight: 220),
        child: SingleChildScrollView(
          child: SelectableText(
            prompt,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: kFontFamilyJetBrainsMono,
              height: 1.4,
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Center(
        child: ExpressiveButton(
          key: const ValueKey<String>('transfer-copy-prompt'),
          icon: Icons.copy_rounded,
          label: 'Copy prompt',
          tonal: true,
          onTap: () {
            unawaited(Clipboard.setData(ClipboardData(text: prompt)));
            AppNotifications.show(context, 'Prompt copied');
          },
        ),
      ),
      const ExpressiveSectionHeader('2. Paste its answer here'),
      ExpressiveField(
        child: TextField(
          key: const ValueKey<String>('transfer-answer'),
          controller: _answer,
          minLines: 4,
          maxLines: 12,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'The whole answer, with the code block',
            border: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ),
      if (_c.error case final String error) ...<Widget>[
        const SizedBox(height: 12),
        _errorCard(context, error),
      ],
      const SizedBox(height: 24),
      Center(
        child: ExpressiveButton(
          key: const ValueKey<String>('transfer-read-answer'),
          icon: Icons.arrow_forward_rounded,
          label: 'Read the answer',
          onTap: () {
            if (_answer.text.trim().isEmpty) return;
            _c.readAnswer(_answer.text);
          },
        ),
      ),
    ];
  }

  // ---------------------------------------------------------- export --

  List<Widget> _export(BuildContext context) {
    final SidekickExport? done = _exported;
    return <Widget>[
      _lead(
        context,
        'A ZIP with ${widget.agentName}\'s profile of you, its instructions '
        'and notes, in a simple JSON format (sidekick.json). It also holds '
        'load_prompt.txt: paste it into another assistant to give it the '
        'same memory.',
      ),
      const SizedBox(height: 16),
      ExpressiveGroup(
        children: <Widget>[
          ExpressiveSwitchRow(
            key: const ValueKey<String>('transfer-export-chats'),
            icon: Icons.forum_outlined,
            title: 'Include the chats',
            subtitle: 'The chats with ${widget.agentName} on this device',
            value: _exportChats,
            onChanged: (bool v) => setState(() => _exportChats = v),
          ),
        ],
      ),
      if (_exportError case final String exportError) ...<Widget>[
        const SizedBox(height: 12),
        _errorCard(context, exportError),
      ],
      if (done != null) ...<Widget>[
        const SizedBox(height: 12),
        ExpressiveInfoCard(
          key: const ValueKey<String>('transfer-export-done'),
          icon: Icons.check_circle_outline,
          text:
              'Exported ${done.memories.length} notes'
              '${done.chats.isEmpty ? '' : ' and ${done.chats.length} chats'}.',
        ),
      ],
      const SizedBox(height: 24),
      if (_exporting)
        _busy(context, 'Reading ${widget.agentName}\'s memory…', null)
      else
        Center(
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: <Widget>[
              ExpressiveButton(
                key: const ValueKey<String>('transfer-export-zip'),
                icon: Icons.download_rounded,
                label: 'Save ZIP',
                onTap: () => unawaited(_runExport()),
              ),
              if (done != null)
                ExpressiveButton(
                  key: const ValueKey<String>('transfer-export-prompt'),
                  icon: Icons.copy_rounded,
                  label: 'Copy load prompt',
                  tonal: true,
                  onTap: () {
                    unawaited(
                      Clipboard.setData(
                        ClipboardData(text: sidekickLoadPrompt(done)),
                      ),
                    );
                    AppNotifications.show(context, 'Load prompt copied');
                  },
                ),
            ],
          ),
        ),
    ];
  }

  Future<void> _runExport() async {
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      SidekickExport export = await _transfer.exportMemory(
        agentId: widget.agentId,
        name: widget.agentName,
      );
      if (_exportChats) {
        final List<SidekickExportChat> chats =
            await (widget.loadChats ?? _loadChats)(widget.threadKeys);
        export = SidekickExport(
          id: export.id,
          name: export.name,
          persona: export.persona,
          profile: export.profile,
          instructions: export.instructions,
          writingStyle: export.writingStyle,
          memories: export.memories,
          chats: chats,
          exportedAt: export.exportedAt,
        );
      }
      final Uint8List zip = buildSidekickExportZip(export);
      final String slug = widget.agentName
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      final String name =
          'sidekick-${slug.isEmpty ? 'export' : slug}-'
          '${DateTime.now().toIso8601String().substring(0, 10)}.zip';
      final String? where = await (widget.saveFile ?? _saveWithPicker)(
        zip,
        name,
      );
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exported = export;
      });
      if (where != null) AppNotifications.show(context, 'Saved $name');
    } on MemoryTransferException catch (e) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportError = 'The export failed. Try again.';
      });
    }
  }

  static Future<String?> _saveWithPicker(Uint8List bytes, String name) async {
    final Uri? saved = await FilePicker.saveFile(
      dialogTitle: 'Save the Sidekick export',
      fileName: name,
      bytes: bytes,
    );
    return saved?.toString();
  }

  static Future<List<SidekickExportChat>> _loadChats(List<String> keys) async {
    final List<SidekickExportChat> out = <SidekickExportChat>[];
    for (final String key in keys) {
      final StoredChat? chat = await ChatStorageService.loadFullChat(key);
      final List<ChatMessage>? messages = chat?.messagesOrNull;
      if (messages == null || messages.isEmpty) continue;
      out.add(
        SidekickExportChat(
          id: key,
          title: chat?.title ?? '',
          createdAt: chat?.createdAt.toUtc().toIso8601String(),
          messages: <Map<String, String>>[
            for (final ChatMessage m in messages)
              if ((m.role == 'user' || m.role == 'assistant') &&
                  m.text.trim().isNotEmpty)
                <String, String>{
                  'role': m.role,
                  'text': m.text,
                  if (m.sentAt case final String at) 'at': at,
                },
          ],
        ),
      );
    }
    return out;
  }
}
