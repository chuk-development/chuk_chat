import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keeps the chat mounted while the reader covers everything beside its roster.
/// The roster remains interactive, so changing conversations closes the reader.
class DesktopDocumentHost extends StatefulWidget {
  const DesktopDocumentHost({
    super.key,
    required this.conversation,
    required this.left,
    required this.child,
  });

  final Object? conversation;
  final double left;
  final Widget child;

  /// Null outside a desktop chat, where callers use their normal route.
  static Future<T?>? open<T>(BuildContext context, WidgetBuilder builder) {
    final host = context.findAncestorStateOfType<_DesktopDocumentHostState>();
    if (host == null) return null;
    return host._show(builder).then<T?>((_) => null);
  }

  static VoidCallback? closeAction(BuildContext context) =>
      context.findAncestorStateOfType<_DesktopDocumentHostState>()?._close;

  @override
  State<DesktopDocumentHost> createState() => _DesktopDocumentHostState();
}

class _DesktopDocumentHostState extends State<DesktopDocumentHost> {
  WidgetBuilder? _reader;
  Completer<void>? _done;

  Future<void> _show(WidgetBuilder builder) {
    final done = Completer<void>();
    setState(() {
      _clear();
      _reader = builder;
      _done = done;
    });
    return done.future;
  }

  void _clear() {
    _reader = null;
    _done?.complete();
    _done = null;
  }

  void _close() => setState(_clear);

  @override
  void didUpdateWidget(DesktopDocumentHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.conversation != oldWidget.conversation) _clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_reader case final builder?)
        Positioned.fill(
          left: widget.left,
          child: Material(
            key: ObjectKey(_done),
            color: Theme.of(context).scaffoldBackgroundColor,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _close,
              },
              child: FocusScope(
                autofocus: true,
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
    ],
  );
}
