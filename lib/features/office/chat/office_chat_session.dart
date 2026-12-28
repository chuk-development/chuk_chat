// lib/features/office/chat/office_chat_session.dart
//
// Chuk Office inside a chat (docs/OFFICE.md, "Office in the chat"). One
// [OfficeChatSession] per chat: the page bridge ([OfficeHostController]),
// the document the AI works on, and the AI calls in flight. The page runs
// in the user's own WebView next to the chat (desktop: a tab of the side
// panel; phone: a full-screen sheet). The chat tools
// (office_chat_tools.dart) send `aiExecute` commands through it and wait
// for the page's `aiResult`.
//
// [OfficeChatHub] keeps the sessions and the views that can show them. A
// chat screen binds a view for its chat id ([OfficeChatHub.bindHost]); a
// tool call of another chat finds no view and fails instead of acting on
// the chat in front.
//
// Nothing here logs content, titles, keys or links.

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/office_config.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

/// What one AI step in the page gave back.
class OfficeAiReply {
  const OfficeAiReply({
    required this.ok,
    required this.result,
    this.image,
    this.docId,
    this.app,
    this.title,
    this.file,
  });

  const OfficeAiReply.error(String message) : this(ok: false, result: message);

  final bool ok;

  /// Text for the model (also the error).
  final String result;

  /// A PNG data URL (render tools).
  final String? image;
  final String? docId;
  final OfficeApp? app;
  final String? title;

  /// The exported file (`export`).
  final OfficeSavedFile? file;

  @override
  String toString() => 'OfficeAiReply(ok: $ok, ${result.length} chars)';
}

/// Shows [session]'s page to the user. True when a view is (or will be)
/// up. Bound by a chat screen with [OfficeChatHub.bindHost].
typedef OfficeChatOpener = Future<bool> Function(OfficeChatSession session);

/// The Office page of one chat.
class OfficeChatSession extends ChangeNotifier {
  OfficeChatSession({
    required this.chatId,
    OfficeDocumentIndex? index,
    OfficeHostConfig? config,
  }) {
    controller = OfficeHostController(
      index: index,
      config: config,
      onAiResult: _onAiResult,
      onSaveFile: _onSaveFile,
    );
    controller.addListener(_onControllerChange);
  }

  final String chatId;
  late final OfficeHostController controller;

  String? _docId;
  OfficeApp? _app;
  String? _title;
  final Map<String, Completer<OfficeAiResult>> _calls =
      <String, Completer<OfficeAiResult>>{};
  final Map<String, OfficeSavedFile> _files = <String, OfficeSavedFile>{};
  final Map<String, Completer<OfficeSavedFile>> _fileWaits =
      <String, Completer<OfficeSavedFile>>{};
  int _seq = 0;
  bool _disposed = false;

  /// The document the AI works on in this chat (the one in view once the
  /// user opens another in the panel), null before the first.
  String? get documentId => _docId;
  OfficeApp? get documentApp => _app;

  /// Its title as the page reported it last.
  String? get documentTitle => _title;

  /// Makes [docId] the document the AI works on (after open or create).
  void setCurrent(String docId, {OfficeApp? app, String? title}) {
    _docId = docId;
    _app = app ?? _app;
    if (title != null && title.isNotEmpty) _title = title;
    notifyListeners();
  }

  bool _wasReady = false;

  void _onControllerChange() {
    final bool ready = controller.isReady;
    if (ready && !_wasReady) unawaited(_reopenCurrent());
    _wasReady = ready;
    final String? open = controller.openDocumentId;
    final String? title = controller.title;
    if (open != null && open != _docId) {
      // The user opened another document in the panel: "this document"
      // in the chat now means the one in view.
      _docId = open;
      _app = controller.index?.lookup(open)?.app;
      _title = title;
      notifyListeners();
    } else if (open != null && title != null && title != _title) {
      _title = title;
      notifyListeners();
    }
  }

  /// Opens [ref] in the page (now or once it is ready) and makes it the
  /// current document. The keys come from the index (the strongest set).
  Future<void> open(OfficeDocumentRef ref) async {
    setCurrent(ref.docId, app: ref.app, title: ref.title);
    await controller.openDocument(ref);
  }

  /// A new page came up (the panel was shown again): it starts on its
  /// start page, so the current document is opened in it again.
  Future<void> _reopenCurrent() async {
    final String? id = _docId;
    if (id == null || controller.requestedDocumentId == id) return;
    if (controller.openDocumentId == id) return;
    final OfficeDocumentIndex? index = controller.index;
    await index?.load();
    final OfficeDocumentRef? ref = index?.lookup(id);
    if (ref == null || _disposed) return;
    if (controller.openDocumentId == id ||
        controller.requestedDocumentId == id) {
      return;
    }
    await controller.openDocument(ref);
  }

  /// Waits until the page is up and ready for commands.
  /// A cold start (bundle server, WebView, 17 MB of page) can take more
  /// than half a minute on a busy phone.
  Future<bool> waitReady({Duration timeout = const Duration(seconds: 75)}) {
    if (controller.isReady) return Future<bool>.value(true);
    final Completer<bool> done = Completer<bool>();
    late final VoidCallback listener;
    Timer? timer;
    void finish(bool ok) {
      if (done.isCompleted) return;
      timer?.cancel();
      controller.removeListener(listener);
      done.complete(ok);
    }

    listener = () {
      if (controller.isReady) finish(true);
    };
    controller.addListener(listener);
    timer = Timer(timeout, () => finish(controller.isReady));
    return done.future;
  }

  /// Runs one AI step in the page ([OfficeCommand.aiExecute]) and waits
  /// for its answer.
  Future<OfficeAiReply> run(
    String op, {
    String? docId,
    Map<String, Object?> args = const <String, Object?>{},
    Duration timeout = const Duration(seconds: 90),
  }) async {
    if (_disposed) return const OfficeAiReply.error('Office was closed.');
    final String callId =
        'ai-${DateTime.now().microsecondsSinceEpoch}-${++_seq}';
    final Completer<OfficeAiResult> answer = Completer<OfficeAiResult>();
    _calls[callId] = answer;
    final bool sent = await controller.sendNow(
      OfficeCommand.aiExecute(callId: callId, op: op, docId: docId, args: args),
    );
    if (!sent) {
      _calls.remove(callId);
      return const OfficeAiReply.error(
        'Error: the Office page is not ready (it may still be loading). '
        'Try again in a moment.',
      );
    }
    final OfficeAiResult result;
    try {
      result = await answer.future.timeout(timeout);
    } on TimeoutException {
      _calls.remove(callId);
      return OfficeAiReply.error(
        'Error: Office did not answer within ${timeout.inSeconds} s.',
      );
    }
    OfficeSavedFile? file;
    final String? transfer = result.fileTransferId;
    if (result.ok && transfer != null) {
      file = await _takeFile(transfer);
      if (file == null) {
        return const OfficeAiReply.error(
          'Error: the exported file did not arrive from Office.',
        );
      }
    }
    final String? id = result.docId;
    if (result.ok && id != null) {
      setCurrent(id, app: result.app, title: result.title);
    }
    return OfficeAiReply(
      ok: result.ok,
      result: result.result,
      image: result.image,
      docId: id,
      app: result.app,
      title: result.title,
      file: file,
    );
  }

  void _onAiResult(OfficeAiResult result) {
    final Completer<OfficeAiResult>? waiting = _calls.remove(result.callId);
    if (waiting != null && !waiting.isCompleted) waiting.complete(result);
  }

  /// Exports of an AI call come here; the user's own exports go to the
  /// view in front (the save dialog).
  void _onSaveFile(OfficeSavedFile file) {
    final String? transfer = file.transferId;
    if (transfer != null && transfer.startsWith('ai-')) {
      final Completer<OfficeSavedFile>? wait = _fileWaits.remove(transfer);
      if (wait != null && !wait.isCompleted) {
        wait.complete(file);
      } else {
        // The file is complete before the page sends its aiResult.
        if (_files.length >= 4) _files.remove(_files.keys.first);
        _files[transfer] = file;
      }
      return;
    }
    controller.view?.onSaveFile?.call(file);
  }

  Future<OfficeSavedFile?> _takeFile(String transfer) async {
    final OfficeSavedFile? ready = _files.remove(transfer);
    if (ready != null) return ready;
    final Completer<OfficeSavedFile> wait = Completer<OfficeSavedFile>();
    _fileWaits[transfer] = wait;
    try {
      return await wait.future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      _fileWaits.remove(transfer);
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final Completer<OfficeAiResult> c in _calls.values) {
      if (!c.isCompleted) {
        c.complete(
          OfficeAiResult(
            callId: '',
            ok: false,
            result: 'Error: Office was closed.',
          ),
        );
      }
    }
    _calls.clear();
    _files.clear();
    _fileWaits.clear();
    controller.removeListener(_onControllerChange);
    controller.dispose();
    super.dispose();
  }
}

/// The chats' Office sessions and the views that can show them.
class OfficeChatHub {
  /// [index] gives the user's index (default: the signed-in user's).
  OfficeChatHub({
    this._index,
    this.config = defaultChatOfficeConfig,
    this.maxSessions = 4,
  });

  /// The app's hub.
  static OfficeChatHub instance = OfficeChatHub();

  /// The settings every chat page gets.
  static const OfficeHostConfig defaultChatOfficeConfig = OfficeHostConfig(
    syncUrl: kOfficeSyncUrl,
    assetBaseUrl: kOfficeAssetBaseUrl,
    linkBase: kOfficeLinkBase,
  );

  final OfficeDocumentIndex Function()? _index;
  final OfficeHostConfig config;

  /// Sessions kept at most; the oldest one without a view goes first.
  final int maxSessions;

  final LinkedHashMap<String, OfficeChatSession> _sessions =
      LinkedHashMap<String, OfficeChatSession>();
  final Map<String, List<OfficeChatOpener>> _hosts =
      <String, List<OfficeChatOpener>>{};

  /// The index of the signed-in user (one for the whole app).
  OfficeDocumentIndex get index {
    final OfficeDocumentIndex Function()? make = _index;
    if (make != null) return make();
    final String? uid = SupabaseService.isInitialized
        ? SupabaseService.auth.currentUser?.id
        : null;
    return OfficeDocumentIndex.forUser(uid);
  }

  /// The session of [chatId], made on first use.
  OfficeChatSession sessionFor(String chatId) {
    final OfficeChatSession? old = _sessions.remove(chatId);
    if (old != null) {
      _sessions[chatId] = old;
      return old;
    }
    final OfficeChatSession made = OfficeChatSession(
      chatId: chatId,
      index: index,
      config: config,
    );
    _sessions[chatId] = made;
    _trim();
    return made;
  }

  /// The session of [chatId] when there is one.
  OfficeChatSession? lookup(String chatId) => _sessions[chatId];

  void _trim() {
    while (_sessions.length > maxSessions) {
      final String? victim = _sessions.entries
          .where(
            (MapEntry<String, OfficeChatSession> e) =>
                !e.value.controller.isAttached,
          )
          .map((MapEntry<String, OfficeChatSession> e) => e.key)
          .firstOrNull;
      if (victim == null) return;
      _sessions.remove(victim)?.dispose();
    }
  }

  /// A chat screen can show [chatId]'s Office page with [opener]. The last
  /// bound opener wins. Returns the unbind.
  VoidCallback bindHost(String chatId, OfficeChatOpener opener) {
    (_hosts[chatId] ??= <OfficeChatOpener>[]).add(opener);
    return () {
      final List<OfficeChatOpener>? list = _hosts[chatId];
      list?.remove(opener);
      if (list != null && list.isEmpty) _hosts.remove(chatId);
    };
  }

  /// True when a screen of [chatId] is up to show its page.
  bool hasHost(String chatId) => _hosts[chatId]?.isNotEmpty ?? false;

  /// Shows [chatId]'s page (and opens [document] in it). False when no
  /// screen of that chat is up.
  Future<bool> show(String chatId, {OfficeDocumentRef? document}) async {
    final OfficeChatOpener? opener = _hosts[chatId]?.lastOrNull;
    if (opener == null) return false;
    final OfficeChatSession session = sessionFor(chatId);
    if (document != null) await session.open(document);
    return opener(session);
  }

  /// For tests: drops every session and view.
  @visibleForTesting
  void reset() {
    for (final OfficeChatSession s in _sessions.values) {
      s.dispose();
    }
    _sessions.clear();
    _hosts.clear();
  }
}
