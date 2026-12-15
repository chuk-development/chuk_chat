import 'package:flutter/widgets.dart';

/// Hide the native surface as well as Flutter paint, focus and automation.
/// Keeping the element mounted preserves DOM state, selection and scroll.
class RetainedPreview extends StatelessWidget {
  const RetainedPreview({
    super.key,
    required this.visible,
    required this.child,
  });

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !visible,
    child: TickerMode(
      enabled: visible,
      child: ExcludeFocus(excluding: !visible, child: child),
    ),
  );
}
