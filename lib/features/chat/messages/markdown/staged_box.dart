// lib/features/chat/messages/markdown/staged_box.dart
//
// A long table does not stop the scroll it comes into view with (CHAT-445).
//
// An answer is one row of the chat list, so all its tables were built in the
// one frame in which its edge came near the view: 224 table rows, about a
// thousand laid out texts. The finger went on and the list stood still until
// that frame was done. A [StagedBox] has its height from the start and gets
// its content in turn, a few boxes per frame, the nearest to the view first.

import 'package:flutter/widgets.dart';

/// A box of a known [height]. Mounted while the list around it moves, it
/// waits for its turn to build; mounted at rest, it builds at once.
class StagedBox extends StatefulWidget {
  const StagedBox({super.key, required this.height, required this.builder});

  /// Boxes built per frame: a table's pinned and panning half of one block.
  static const int perFrame = 2;

  final double height;
  final WidgetBuilder builder;

  @override
  State<StagedBox> createState() => _StagedBoxState();
}

class _StagedBoxState extends State<StagedBox> {
  static final List<_StagedBoxState> _waiting = <_StagedBoxState>[];
  static bool _scheduled = false;

  bool? _ready;

  /// [_distanceToView] of this turn, for the sort.
  double _distance = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready != null) return;
    final bool moving =
        Scrollable.maybeOf(
          context,
          axis: Axis.vertical,
        )?.position.isScrollingNotifier.value ??
        false;
    _ready = !moving;
    if (moving) {
      _waiting.add(this);
      _schedule();
    }
  }

  @override
  void dispose() {
    _waiting.remove(this);
    super.dispose();
  }

  static void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        _buildNext();
      })
      ..ensureVisualUpdate();
  }

  static void _buildNext() {
    if (_waiting.isEmpty) return;
    for (final _StagedBoxState box in _waiting) {
      box._distance = box._distanceToView();
    }
    _waiting.sort(
      (_StagedBoxState a, _StagedBoxState b) =>
          a._distance.compareTo(b._distance),
    );
    final int count = _waiting.length < StagedBox.perFrame
        ? _waiting.length
        : StagedBox.perFrame;
    final List<_StagedBoxState> next = _waiting.sublist(0, count);
    _waiting.removeRange(0, count);
    for (final _StagedBoxState box in next) {
      box._show();
    }
    if (_waiting.isNotEmpty) _schedule();
  }

  void _show() => setState(() => _ready = true);

  /// How far the box is outside the view, in pixels; 0 inside it.
  double _distanceToView() {
    final RenderObject? box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) {
      return double.infinity;
    }
    final double top = box.localToGlobal(Offset.zero).dy;
    final double view = MediaQuery.sizeOf(context).height;
    if (top > view) return top - view;
    final double bottom = top + box.size.height;
    return bottom < 0 ? -bottom : 0;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: _ready ?? true ? widget.builder(context) : null,
  );
}
