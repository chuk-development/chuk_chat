import 'dart:typed_data';

import 'package:flutter/foundation.dart' show VoidCallback;

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';

enum PreviewKind { artifact, html, site, image, pdf, sidekick, office }

/// One tab lives only in this window. IDs are local handles, never database
/// keys or URLs. A tab's identity survives document edits and focus changes.
class PreviewTab {
  PreviewTab._(
    this.id,
    this.kind,
    this.title, {
    this.html,
    this.url,
    this.bytes,
    this.request,
    this.local = false,
    this.officeChatId,
  });

  final String id;
  final PreviewKind kind;
  String title;
  ArtifactDocument? document;
  final String? html;
  Uri? url;
  Uint8List? bytes;
  final PreviewOpen? request;
  final bool local;

  /// [PreviewKind.office]: the chat whose Office session the tab shows.
  final String? officeChatId;

  Map<String, Object> describe() => {
    'tab_id': id,
    'kind': document?.type.value ?? kind.name,
    'title': title,
    if (document case final page? when !local) 'artifact_id': page.id,
    if (url ?? request?.url case final address?) 'url': address.toString(),
  };
}

/// Browser state belongs to a conversation. Closing a tab only removes a
/// view, including when the page itself is saved and versioned.
class PreviewTabs {
  PreviewTabs(this._changed);
  final VoidCallback _changed;
  final _tabs = <PreviewTab>[];
  int _next = 0;
  PreviewTab? _selected;
  String? _browserAlias;

  Iterable<PreviewTab> get all => _tabs;
  PreviewTab? get selected => _selected;
  String _newId() => 'tab-${++_next}';

  PreviewTab? byId(String id) => _tabs
      .where(
        (tab) =>
            tab.id == id ||
            (tab.kind == PreviewKind.sidekick && id == _browserAlias),
      )
      .firstOrNull;

  PreviewTab? _documentTab(ArtifactDocument doc, bool local) => _tabs
      .where(
        (tab) =>
            tab.local == local &&
            tab.document?.id == doc.id &&
            tab.document?.chatId == doc.chatId,
      )
      .firstOrNull;

  void refresh(ArtifactDocument doc) {
    final tab = _documentTab(doc, false);
    if (tab == null || identical(tab.document, doc)) return;
    tab.document = doc;
    tab.title = doc.title;
    _changed();
  }

  PreviewTab document(ArtifactDocument doc, {bool local = false}) {
    final tab =
        _documentTab(doc, local) ??
        PreviewTab._(_newId(), PreviewKind.artifact, doc.title, local: local);
    tab.document = doc;
    tab.title = doc.title;
    return _show(tab);
  }

  PreviewTab html(String source, {String? title, String? id}) {
    final match = id == null
        ? _tabs.where((t) => t.html == source).firstOrNull
        : byId(id);
    if (match != null && match.html == source) return _show(match);
    final heading = RegExp(
      r'<title(?:\s[^>]*)?>([^<]{1,160})</title>',
      caseSensitive: false,
    ).firstMatch(source)?.group(1)?.trim();
    return _show(
      PreviewTab._(
        id ?? _newId(),
        PreviewKind.html,
        title ?? (heading == null || heading.isEmpty ? 'HTML' : heading),
        html: source,
      ),
    );
  }

  PreviewTab site({PreviewOpen? request, String? id}) => _show(
    PreviewTab._(
      id ?? _newId(),
      PreviewKind.site,
      request?.title ?? request?.url.host ?? '',
      request: request,
    ),
  );

  PreviewTab media(
    Uri url, {
    required bool pdf,
    String? title,
    PreviewOpen? request,
    String? id,
  }) {
    final name = url.pathSegments.lastOrNull ?? '';
    return _show(
      PreviewTab._(
        id ?? _newId(),
        pdf ? PreviewKind.pdf : PreviewKind.image,
        title ?? (name.trim().isEmpty ? url.host : name),
        url: url,
        request: request,
      ),
    );
  }

  PreviewTab data(
    Uint8List bytes, {
    required bool pdf,
    required String title,
  }) => _show(
    PreviewTab._(
      _newId(),
      pdf ? PreviewKind.pdf : PreviewKind.image,
      title,
      bytes: bytes,
    ),
  );

  /// The chat's Office page (docs/OFFICE.md, "Office in the chat"). One
  /// tab per chat: a second call selects it and takes the new [title].
  PreviewTab office(String chatId, {required String title}) {
    final PreviewTab? open = _tabs
        .where((t) => t.kind == PreviewKind.office && t.officeChatId == chatId)
        .firstOrNull;
    if (open != null) {
      open.title = title;
      return _show(open);
    }
    return _show(
      PreviewTab._(_newId(), PreviewKind.office, title, officeChatId: chatId),
    );
  }

  // Each Sidekick has only one live remote desktop stream.
  PreviewTab sidekick({String? id}) {
    if (id != null) {
      final previous = byId(id);
      if (previous != null && previous.kind != PreviewKind.sidekick) close(id);
      _browserAlias = id;
    }
    return _show(
      _tabs.where((t) => t.kind == PreviewKind.sidekick).firstOrNull ??
          PreviewTab._(_newId(), PreviewKind.sidekick, 'Sidekick'),
    );
  }

  PreviewTab _show(PreviewTab tab) {
    final existing = byId(tab.id);
    if (existing == null) {
      _tabs.add(tab);
    } else if (existing != tab) {
      if (existing.kind == PreviewKind.sidekick) _browserAlias = null;
      existing.request?.cancel();
      _tabs[_tabs.indexOf(existing)] = tab;
    }
    tab.request?.tabId = tab.id;
    _selected = tab;
    _changed();
    return tab;
  }

  bool select(String id) {
    final target = byId(id);
    if (target == null) return false;
    _show(target);
    return true;
  }

  bool close(String id) {
    final target = byId(id);
    if (target == null) return false;
    final index = _tabs.indexOf(target);
    if (index < 0) return false;
    final removed = _tabs.removeAt(index);
    if (removed.kind == PreviewKind.sidekick) _browserAlias = null;
    removed.request?.cancel();
    if (_selected == removed) {
      _selected = _tabs.isEmpty
          ? null
          : _tabs[index.clamp(0, _tabs.length - 1)];
    }
    _changed();
    return true;
  }

  void cancelPending() {
    for (final tab in _tabs) {
      tab.request?.cancel();
    }
  }

  int get retainedBytes => _tabs.fold(
    0,
    (total, tab) =>
        total +
        (tab.bytes?.length ?? 0) +
        2 * (tab.html?.length ?? tab.document?.content.length ?? 0),
  );

  PreviewResult summary() => {
    'ok': true,
    'active_tab_id': _selected?.id,
    'tabs': [for (final tab in _tabs) tab.describe()],
  };
}

/// Only the foreground conversation mounts viewers. Keep a bounded set of
/// recent tab lists so returning to a thread restores its own selection.
class PreviewSessions {
  PreviewSessions(this._changed);
  final VoidCallback _changed;
  final _recent = <String, PreviewTabs>{};

  PreviewTabs forChat(String id) {
    final tabs = _recent.remove(id) ?? PreviewTabs(_changed);
    _recent[id] = tabs;
    var bytes = _recent.values.fold<int>(0, (sum, p) => sum + p.retainedBytes);
    while (_recent.length > 1 &&
        (_recent.length > 12 || bytes > 64 * 1024 * 1024)) {
      bytes -= _recent.values.first.retainedBytes;
      forget(_recent.keys.first);
    }
    return tabs;
  }

  PreviewTabs? lookup(String id) => _recent[id];

  void assignFirstChat(String chatId) {
    final draft = _recent.remove('');
    if (draft != null) {
      if (_recent.containsKey(chatId)) {
        draft.cancelPending();
      } else {
        _recent[chatId] = draft;
      }
    }
  }

  void forget(String id) => _recent.remove(id)?.cancelPending();

  void clear() {
    for (final tabs in _recent.values) {
      tabs.cancelPending();
    }
    _recent.clear();
  }
}
