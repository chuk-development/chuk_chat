import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_tabs.dart';

/// Where a message can open its code in the current thread's side pane.
class WebPreviewScope extends InheritedWidget {
  const WebPreviewScope({
    super.key,
    required this.openHtml,
    this.openBrowser,
    this.openDocument,
    this.openMedia,
    this.openMediaBytes,
    this.openOffice,
    required super.child,
  });

  factory WebPreviewScope.tabs({
    required PreviewTabs tabs,
    required String chatId,
    required VoidCallback? openBrowser,
    required Widget child,
  }) => WebPreviewScope(
    openHtml: tabs.html,
    openBrowser: openBrowser,
    openDocument: (doc) =>
        tabs.document(doc.copyWith(chatId: chatId), local: true),
    openMedia: tabs.media,
    openMediaBytes: tabs.data,
    openOffice: (chat, title) => tabs.office(chat, title: title),
    child: child,
  );

  final ValueChanged<String> openHtml;
  final VoidCallback? openBrowser;
  final ValueChanged<ArtifactDocument>? openDocument;
  final void Function(Uri url, {required bool pdf, String? title})? openMedia;
  final void Function(
    Uint8List bytes, {
    required bool pdf,
    required String title,
  })?
  openMediaBytes;

  /// Shows a chat's Office page as a tab of this pane.
  final void Function(String chatId, String title)? openOffice;

  static WebPreviewScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WebPreviewScope>();

  @override
  bool updateShouldNotify(WebPreviewScope oldWidget) =>
      openHtml != oldWidget.openHtml ||
      openBrowser != oldWidget.openBrowser ||
      openDocument != oldWidget.openDocument ||
      openMedia != oldWidget.openMedia ||
      openMediaBytes != oldWidget.openMediaBytes ||
      openOffice != oldWidget.openOffice;
}
