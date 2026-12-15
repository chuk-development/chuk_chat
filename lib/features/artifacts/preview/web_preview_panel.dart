import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';
import 'package:chuk_chat/shared/layout/pane_header.dart';
import 'package:chuk_chat/features/artifacts/preview/site_preview_stub.dart'
    if (dart.library.io) 'package:chuk_chat/features/artifacts/preview/site_preview_io.dart';

/// Kept tabs and offstage routes retain their widgets. Never let a model act
/// on one of those background views.
bool previewInFront(BuildContext context) =>
    context.mounted &&
    TickerMode.valuesOf(context).enabled &&
    (ModalRoute.of(context)?.isCurrent ?? true);

void referenceElement(
  BuildContext context,
  String chatId,
  ArtifactElement element, {
  String? page,
}) {
  final reference = page == null
      ? element.promptText
      : 'Page [$page] ${element.promptText}';
  if (PreviewActions.appendToDraft(
    chatId,
    reference,
    selector: element.selector,
  )) {
    // A native WebKit input can still own GTK focus after the Flutter
    // composer has requested it. Never send page data across this channel.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      const channel = OptionalMethodChannel('dev.chuk.chat/webview_focus');
      unawaited(channel.invokeMethod<void>('focusComposer'));
    }
    return;
  }
  AppNotifications.show(
    context,
    Localizations.localeOf(context).languageCode == 'de'
        ? 'Öffne den zugehörigen Chat, um dieses Element zu markieren.'
        : 'Open the associated chat to reference this element.',
  );
}

/// One sandboxed preview, bound to its chat only while the panel is present.
class InteractiveHtml extends StatefulWidget {
  const InteractiveHtml({
    super.key,
    required this.chatId,
    required this.html,
    this.page,
    this.captureKey,
    this.controller,
  });
  final String chatId;
  final String html;
  final String? page;
  final GlobalKey? captureKey;
  final ArtifactPreviewController? controller;

  @override
  State<InteractiveHtml> createState() => _InteractiveHtmlState();
}

class _InteractiveHtmlState extends State<InteractiveHtml> {
  final _ownPreview = ArtifactPreviewController();
  ArtifactPreviewController get _preview => widget.controller ?? _ownPreview;
  late VoidCallback _unbind;

  @override
  void initState() {
    super.initState();
    _unbind = PreviewActions.bindPane(
      widget.chatId,
      _run,
      visible: () => mounted && previewInFront(context),
    );
  }

  @override
  void didUpdateWidget(InteractiveHtml oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chatId != oldWidget.chatId) {
      _unbind();
      _unbind = PreviewActions.bindPane(
        widget.chatId,
        _run,
        visible: () => mounted && previewInFront(context),
      );
    }
  }

  Future<PreviewResult> _run(
    String action, {
    String? selector,
    String? text,
  }) async {
    if (!mounted || !previewInFront(context)) {
      return previewError('Preview hidden.');
    }
    return _preview.run(action, selector: selector, text: text);
  }

  @override
  void dispose() {
    _unbind();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlArtifactView(
    key: ValueKey((widget.chatId, widget.page)),
    html: widget.html,
    controller: _preview,
    captureKey: widget.captureKey,
    onElementSelected: widget.controller != null
        ? null
        : (element) => referenceElement(
            context,
            widget.chatId,
            element,
            page: widget.page,
          ),
  );
}

/// A temporary page opened from a message or the address bar. Stored
/// artifacts continue to use ArtifactPanel for edits and version history.
class WebPreviewPanel extends StatelessWidget {
  const WebPreviewPanel({
    super.key,
    required this.chatId,
    this.html,
    this.request,
    this.onNavigate,
    this.restoredUrl,
    required this.onClose,
  });
  final String chatId;
  final String? html;
  final PreviewOpen? request;
  final ValueChanged<Uri>? onNavigate;
  final Uri? restoredUrl;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final source = html;
    if (source == null) {
      return SitePreview(
        chatId: chatId,
        request: request,
        onClose: onClose,
        restoredUrl: restoredUrl,
        onNavigate: onNavigate,
      );
    }
    final de = Localizations.localeOf(context).languageCode == 'de';
    return Column(
      children: [
        PaneHeader.text(
          icon: Icons.web_rounded,
          text: de ? 'Webvorschau' : 'Web preview',
          actions: [
            FloatingHeaderButton(
              icon: Icons.close,
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: onClose,
            ),
          ],
        ),
        Expanded(
          child: InteractiveHtml(chatId: chatId, html: source),
        ),
      ],
    );
  }
}
