/// The state of one Sidekick import (CHAT-267): pick, read, (distil),
/// review, save. The page draws it; tests drive it with fakes.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/models/chat_stream_event.dart';
import 'package:chuk_chat/services/agents/agent_model.dart';
import 'package:chuk_chat/services/assistant_transfer/export_reader.dart';
import 'package:chuk_chat/services/assistant_transfer/import_distiller.dart';
import 'package:chuk_chat/services/assistant_transfer/memory_prompt.dart';
import 'package:chuk_chat/services/assistant_transfer/sidekick_memory_transfer.dart';
import 'package:chuk_chat/services/assistant_transfer/transfer_models.dart';
import 'package:chuk_chat/services/supabase_service.dart';
import 'package:chuk_chat/services/websocket_chat_service.dart';

enum ImportStage { choose, reading, found, distilling, review, saving, done }

typedef ExportFileParser = Future<ParsedExport> Function(
  String path, {
  AssistantSource? expected,
  bool includeArchive,
});

/// The model the distil step uses: the Sidekick's own model.
@immutable
class DistillModel {
  const DistillModel(this.modelId, this.providerSlug);
  final String modelId;
  final String providerSlug;
}

class SidekickImportController extends ChangeNotifier {
  SidekickImportController({
    required this.agentId,
    required this.agentName,
    this.threadKey,
    ExportFileParser? parseFile,
    DistillModelCall Function(DistillModel model)? modelCall,
    Future<DistillModel> Function()? resolveModel,
    SidekickMemoryTransfer? transfer,
    this.plan = const DistillPlan(),
  }) : _parseFile = parseFile ?? _defaultParse,
       _modelCall = modelCall ?? hostedModelCall,
       _resolveModel = resolveModel,
       _transfer = transfer;

  final String agentId;
  final String agentName;

  /// The Sidekick's chat key: its own model is stored under it.
  final String? threadKey;
  final DistillPlan plan;
  final ExportFileParser _parseFile;
  final DistillModelCall Function(DistillModel model) _modelCall;
  final Future<DistillModel> Function()? _resolveModel;
  final SidekickMemoryTransfer? _transfer;

  SidekickMemoryTransfer get transfer =>
      _transfer ?? SidekickMemoryTransfer.instance;

  ImportStage stage = ImportStage.choose;
  AssistantSource source = AssistantSource.chatgpt;
  bool includeArchive = false;
  ParsedExport? parsed;
  String? error;
  (int, int) progress = (0, 0);
  DistillModel? model;
  bool _cancelled = false;

  // The review.
  String profile = '';
  String instructions = '';
  final List<ImportItem> notes = <ImportItem>[];
  List<ArchivedChat> archive = const <ArchivedChat>[];
  MemoryImportOutcome? outcome;

  static Future<ParsedExport> _defaultParse(
    String path, {
    AssistantSource? expected,
    bool includeArchive = false,
  }) => parseExportFileInBackground(
    path,
    expected: expected,
    includeArchive: includeArchive,
  );

  void setSource(AssistantSource s) {
    source = s;
    notifyListeners();
  }

  void setIncludeArchive(bool on) {
    includeArchive = on;
    notifyListeners();
  }

  /// Back to the start; nothing is kept.
  void reset() {
    stage = ImportStage.choose;
    parsed = null;
    error = null;
    notes.clear();
    profile = '';
    instructions = '';
    archive = const <ArchivedChat>[];
    outcome = null;
    notifyListeners();
  }

  /// Reads the export file at [path] on a background isolate.
  Future<void> readFile(String path) async {
    stage = ImportStage.reading;
    error = null;
    notifyListeners();
    try {
      final ParsedExport result = await _parseFile(
        path,
        expected: source,
        includeArchive: includeArchive,
      );
      parsed = result;
      source = result.source == AssistantSource.other ? source : result.source;
      if (result.isEmpty) {
        error = 'Nothing to import was found in this file.';
        stage = ImportStage.choose;
      } else {
        _fillReview(result, const <ImportItem>[]);
        // With no memory in the export, the user decides about the distil
        // step first; with memory, the review comes at once (the distil step
        // stays on offer there).
        stage = hasExportMemory || result.userLines.isEmpty
            ? ImportStage.review
            : ImportStage.found;
      }
    } catch (e) {
      error = e is FormatException
          ? 'This file could not be read: ${e.message}'
          : 'This file could not be read.';
      stage = ImportStage.choose;
      if (kDebugMode) {
        debugPrint('[sidekick-import] read failed: ${e.runtimeType}');
      }
    }
    notifyListeners();
  }

  /// The answer the user pasted from the old assistant.
  void readAnswer(String answer) {
    final PromptAnswerParse parse = parsePromptAnswer(answer);
    if (parse.items.isEmpty) {
      error =
          'No entries were found in the answer. Paste the whole answer, '
          'including the code block.';
      notifyListeners();
      return;
    }
    error = null;
    final ParsedExport empty = ParsedExport(source: source);
    parsed = empty;
    _fillReview(empty, parse.items);
    stage = ImportStage.review;
    notifyListeners();
  }

  bool get hasExportMemory {
    final ParsedExport? p = parsed;
    if (p == null) return false;
    return p.memoryItems.isNotEmpty ||
        (p.profile ?? '').trim().isNotEmpty ||
        (p.instructions ?? '').trim().isNotEmpty;
  }

  bool get canDistill => (parsed?.userLines.isNotEmpty ?? false);

  /// Characters of the user's own messages the distil step would send.
  int get distillChars =>
      plan.sentChars(parsed?.userLines ?? const <UserLine>[]);

  /// About 4 characters per token.
  int get distillTokens => (distillChars / 4).ceil();

  Future<DistillModel> loadModel() async {
    final DistillModel m =
        await (_resolveModel?.call() ??
            _resolveAgentModel(threadKey ?? agentId));
    model = m;
    notifyListeners();
    return m;
  }

  static Future<DistillModel> _resolveAgentModel(String key) async {
    final AgentModelState state = await AgentModel.resolveOrFallback(key);
    return DistillModel(state.modelId, state.providerSlug);
  }

  /// Reads facts out of the user's own messages with the Sidekick's model.
  Future<void> distill() async {
    final ParsedExport? p = parsed;
    if (p == null) return;
    stage = ImportStage.distilling;
    error = null;
    _cancelled = false;
    progress = (0, plan.chunks(p.userLines).length);
    notifyListeners();
    try {
      final DistillModel m = model ?? await loadModel();
      final List<ImportItem> found = await distillUserLines(
        p.userLines,
        call: _modelCall(m),
        plan: plan,
        cancelled: () => _cancelled,
        onProgress: (int done, int total) {
          progress = (done, total);
          notifyListeners();
        },
      );
      _merge(found);
    } catch (e) {
      error =
          'The model could not read the chats. What was found so far is below.';
      if (kDebugMode) {
        debugPrint('[sidekick-import] distil failed: ${e.runtimeType}');
      }
    }
    stage = ImportStage.review;
    notifyListeners();
  }

  void cancelDistill() {
    _cancelled = true;
  }

  void skipDistill() {
    stage = ImportStage.review;
    notifyListeners();
  }

  void _fillReview(ParsedExport p, List<ImportItem> extra) {
    final List<ImportItem> all = <ImportItem>[...p.memoryItems, ...extra];
    final List<String> profileLines = <String>[
      if ((p.profile ?? '').trim().isNotEmpty) (p.profile ?? '').trim(),
    ];
    final List<String> instructionLines = <String>[
      if ((p.instructions ?? '').trim().isNotEmpty)
        (p.instructions ?? '').trim(),
    ];
    notes.clear();
    _sortInto(all, profileLines, instructionLines);
    profile = profileLines.join('\n');
    instructions = instructionLines.join('\n');
    archive = p.archive;
  }

  void _merge(List<ImportItem> found) {
    final List<String> profileLines = <String>[
      if (profile.trim().isNotEmpty) profile.trim(),
    ];
    final List<String> instructionLines = <String>[
      if (instructions.trim().isNotEmpty) instructions.trim(),
    ];
    _sortInto(found, profileLines, instructionLines);
    profile = profileLines.join('\n');
    instructions = instructionLines.join('\n');
  }

  void _sortInto(
    List<ImportItem> items,
    List<String> profileLines,
    List<String> instructionLines,
  ) {
    final Set<String> seen = <String>{
      for (final ImportItem n in notes) n.dedupeKey,
      for (final String l in <String>[...profileLines, ...instructionLines])
        for (final String line in l.split('\n')) normalizeForDedupe(line),
    };
    for (final ImportItem item in items) {
      final String t = item.text.trim();
      if (t.isEmpty || !seen.add(item.dedupeKey)) continue;
      switch (item.kind) {
        case ImportItemKind.profile:
          profileLines.add(t);
        case ImportItemKind.instruction:
          instructionLines.add(t);
        case ImportItemKind.preference ||
            ImportItemKind.project ||
            ImportItemKind.fact:
          notes.add(item);
      }
    }
  }

  // ---------------------------------------------------------- review --

  void setProfile(String text) {
    profile = text;
    notifyListeners();
  }

  void setInstructions(String text) {
    instructions = text;
    notifyListeners();
  }

  void removeNote(ImportItem item) {
    notes.remove(item);
    notifyListeners();
  }

  void dropArchive() {
    archive = const <ArchivedChat>[];
    notifyListeners();
  }

  bool get profileTooLong =>
      profile.trim().length > SidekickMemoryLimits.profileChars;
  bool get instructionsTooLong =>
      instructions.trim().length > SidekickMemoryLimits.instructionsChars;
  bool get tooManyNotes => notes.length > SidekickMemoryLimits.importNotes;

  bool get canSave =>
      !profileTooLong &&
      !instructionsTooLong &&
      !tooManyNotes &&
      (profile.trim().isNotEmpty ||
          instructions.trim().isNotEmpty ||
          notes.isNotEmpty ||
          archive.isNotEmpty);

  Future<void> save() async {
    if (!canSave) return;
    stage = ImportStage.saving;
    error = null;
    progress = (0, 1);
    notifyListeners();
    try {
      outcome = await transfer.importReviewed(
        agentId: agentId,
        source: source,
        profile: profile,
        instructions: instructions,
        notes: <String>[
          for (final ImportItem n in notes)
            n.text.length > SidekickMemoryLimits.noteChars
                ? '${n.text.substring(0, SidekickMemoryLimits.noteChars - 1)}…'
                : n.text,
        ],
        archive: archive,
        onProgress: (int done, int total) {
          progress = (done, total);
          notifyListeners();
        },
      );
      stage = ImportStage.done;
    } on MemoryTransferException catch (e) {
      error = e.message;
      stage = ImportStage.review;
    } catch (_) {
      error = 'Saving failed. Nothing was lost: try again.';
      stage = ImportStage.review;
    }
    notifyListeners();
  }
}

/// The distil call over the hosted route (api.chuk.chat), like the title
/// generator: no chat id, so it never lands in a chat. Content is never
/// logged.
DistillModelCall hostedModelCall(DistillModel model) =>
    (String systemPrompt, String userMessage) async {
      final session = SupabaseService.auth.currentSession;
      if (session == null) throw StateError('not signed in');
      final StringBuffer out = StringBuffer();
      await for (final ChatStreamEvent event
          in WebSocketChatService.sendStreamingChat(
            accessToken: session.accessToken,
            message: userMessage,
            modelId: model.modelId,
            providerSlug: model.providerSlug,
            systemPrompt: systemPrompt,
            maxTokens: 2000,
            temperature: 0.2,
            reasoningEffort: 'low',
            chatId: null,
            requestPurpose: 'memory_import',
          )) {
        switch (event) {
          case ContentEvent(:final String text):
            out.write(text);
          case FinalContentEvent(:final String text):
            out
              ..clear()
              ..write(text);
          case ErrorEvent():
            throw StateError('model error');
          default:
            break;
        }
      }
      return out.toString();
    };
