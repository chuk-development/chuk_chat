import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/services/headless_turn_scope.dart';

typedef PreviewResult = Map<String, dynamic>;
typedef DraftTarget = bool Function(
  String chatId,
  String text, {
  String? selector,
});
typedef PreviewTarget = Future<PreviewResult> Function(
  String action, {
  String? selector,
  String? text,
});
typedef BrowserTarget = bool Function(String chatId, PreviewOpen request);
typedef TabTarget = Future<PreviewResult>? Function(
  String chatId,
  String action,
  String? target,
);

PreviewResult previewError(String message) => {'ok': false, 'error': message};

/// Explicit HTTP(S) only for the tool. A person may also type a hostname or
/// a loopback development address into the address bar.
Uri? previewAddress(String input, {bool typed = false}) {
  String value = input.trim();
  if (value.isEmpty ||
      value.length > 4096 ||
      RegExp(r'[\s\\\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]')
          .hasMatch(value)) {
    return null;
  }
  if (typed && !value.contains('://')) {
    final bool local = RegExp(
      r'^(?:localhost|127\.0\.0\.1|\[::1\])(?:[:/?#]|$)',
      caseSensitive: false,
    ).hasMatch(value);
    if (!local &&
        RegExp(r'^[a-zA-Z][\w+.-]*:(?![0-9]+(?:[/?#]|$))').hasMatch(value)) {
      return null;
    }
    value = '${local ? 'http' : 'https'}://$value';
  }
  final Uri? uri = Uri.tryParse(value);
  if (uri == null ||
      !(uri.isScheme('https') || uri.isScheme('http')) ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.userInfo.isNotEmpty ||
      uri.host.contains('%') ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return uri;
}

/// A proposed navigation cannot make a request until the user accepts it in
/// the pane. Expiry or a chat switch makes late approvals ineffective.
class PreviewOpen {
  PreviewOpen(this.url, {this.kind = 'site', this.title});
  final Uri url;
  final String kind;
  final String? title;
  String? tabId;
  bool approved = false;
  final _result = Completer<PreviewResult>();
  bool get pending => !_result.isCompleted;
  Future<PreviewResult> get result => _result.future;

  void finish(PreviewResult value) {
    if (!pending) return;
    approved = value['ok'] == true;
    _result.complete({...value, if (tabId != null) 'tab_id': tabId});
  }

  void cancel() => finish(
    previewError('Navigation was not approved or the preview closed.'),
  );
}

/// Connections only live as long as their UI. No look-up by global selected
/// chat: a background tool call must never act on the foreground thread.
abstract final class PreviewActions {
  static final _drafts = <DraftTarget>[];
  static final _browsers = <BrowserTarget>[];
  static final _tabs = <TabTarget>[];
  static final _panes = <String, Map<PreviewTarget, bool Function()?>>{};

  static VoidCallback bindDraft(DraftTarget callback) {
    _drafts.add(callback);
    return () => _drafts.remove(callback);
  }

  static VoidCallback bindBrowser(BrowserTarget callback) {
    _browsers.add(callback);
    return () => _browsers.remove(callback);
  }

  static VoidCallback bindTabs(TabTarget callback) {
    _tabs.add(callback);
    return () => _tabs.remove(callback);
  }

  static VoidCallback bindPane(
    String chatId,
    PreviewTarget target, {
    bool Function()? visible,
  }) {
    (_panes[chatId] ??= {})[target] = visible;
    return () {
      _panes[chatId]?.remove(target);
      if (_panes[chatId]?.isEmpty ?? false) _panes.remove(chatId);
    };
  }

  static bool appendToDraft(String chatId, String text, {String? selector}) =>
      text.trim().isNotEmpty &&
      _drafts.reversed.toList().any(
        (target) => target(chatId, text, selector: selector),
      );

  static Future<PreviewResult> execute(
    String? chatId,
    Map<String, dynamic> args,
  ) async {
    if (HeadlessTurnScope.isActive || chatId == null || chatId.isEmpty) {
      return previewError('Open this chat on the desktop first.');
    }
    final action = args['action'];
    if (action == 'list_tabs' ||
        action == 'switch_tab' ||
        action == 'close_tab' ||
        action == 'show_artifact') {
      final target = args[action == 'show_artifact' ? 'artifact_id' : 'tab_id'];
      if (action != 'list_tabs' &&
          (target is! String || target.trim().isEmpty)) {
        return previewError(
          'Provide the artifact_id or tab_id for this action.',
        );
      }
      for (final handle in _tabs.reversed.toList()) {
        final result = handle(
          chatId,
          action as String,
          target is String ? target : null,
        );
        if (result != null) return result;
      }
      return previewError('This desktop chat must be visible to use tabs.');
    }
    if (action == 'open') {
      final raw = args['url'];
      final url = raw is String ? previewAddress(raw) : null;
      if (url == null) return previewError('Use a full HTTP or HTTPS address.');
      final kind = args['kind'] ?? 'auto';
      if (!const ['auto', 'site', 'image', 'pdf'].contains(kind)) {
        return previewError('Use site, image or pdf.');
      }
      final title = args['title'];
      final request = PreviewOpen(
        url,
        kind: kind as String,
        title: title is String && title.trim().isNotEmpty && title.length <= 120
            ? title.trim()
            : null,
      );
      if (!_browsers.reversed.toList().any((open) => open(chatId, request))) {
        return previewError('The desktop chat must be visible to open a page.');
      }
      final timer = Timer(const Duration(seconds: 90), request.cancel);
      try {
        return await request.result;
      } finally {
        timer.cancel();
      }
    }
    if (action != 'snapshot' && action != 'click' && action != 'type') {
      return previewError('Unknown preview action.');
    }
    final selector = args['selector'];
    if (action != 'snapshot' &&
        (selector is! String ||
            selector.trim().isEmpty ||
            selector.length > 512 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]')
                .hasMatch(selector))) {
      return previewError('Use a CSS selector from the current snapshot.');
    }
    final text = args['text'];
    if (action == 'type' && (text is! String || text.length > 4096)) {
      return previewError('Provide text up to 4096 characters.');
    }
    final panes = _panes[chatId];
    final run = panes?.entries
        .toList()
        .reversed
        .where((entry) => entry.value?.call() ?? true)
        .firstOrNull
        ?.key;
    if (run == null) {
      if (panes != null) return previewError('Preview hidden.');
      return previewError('No web preview is open in this chat.');
    }
    return run(
      action as String,
      selector: action == 'snapshot' ? null : selector as String,
      text: action == 'type' ? text as String : null,
    );
  }
}
