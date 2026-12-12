import 'package:flutter/widgets.dart';

/// Where a message can open its code in the current thread's side pane.
class WebPreviewScope extends InheritedWidget {
  const WebPreviewScope({
    super.key,
    required this.openHtml,
    this.openBrowser,
    required super.child,
  });

  final ValueChanged<String> openHtml;
  final VoidCallback? openBrowser;

  static WebPreviewScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WebPreviewScope>();

  @override
  bool updateShouldNotify(WebPreviewScope oldWidget) =>
      openHtml != oldWidget.openHtml || openBrowser != oldWidget.openBrowser;
}
