import 'package:flutter/widgets.dart';

/// One mark for picking an element and for its reference in the composer.
class ElementInspectIcon extends StatelessWidget {
  const ElementInspectIcon({super.key, required this.color, this.size = 16});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _ElementInspectPainter(color),
  );
}

class _ElementInspectPainter extends CustomPainter {
  const _ElementInspectPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Leave the bottom right corner of the frame open for the pointer.
    final outline = Path()
      ..moveTo(9, 18)
      ..lineTo(4, 18)
      ..quadraticBezierTo(2, 18, 2, 16)
      ..lineTo(2, 5)
      ..quadraticBezierTo(2, 3, 4, 3)
      ..lineTo(19, 3)
      ..quadraticBezierTo(21, 3, 21, 5)
      ..lineTo(21, 11)
      ..moveTo(12, 10)
      ..lineTo(22, 16)
      ..lineTo(17, 17)
      ..lineTo(14, 22)
      ..close();
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = size.width < 16 ? 2 : 1.65,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ElementInspectPainter oldDelegate) =>
      color != oldDelegate.color;
}
