import 'package:flutter/widgets.dart';

import '../tokens.dart';

/*
 * Slide content, drawn on a fixed 960 x 540 stage and scaled to fit.
 * Colors are fixed (the slide stays white in dark mode).
 */

const stageW = 960.0;
const stageH = 540.0;
const _accent = Color(0xFFEA580C);
const _ink = Color(0xFF09090B);
const _muted = Color(0xFF71717A);
const _line = Color(0xFFE4E4E7);
const _zinc300 = Color(0xFFD4D4D8);

const slideCount = 6;

TextStyle _t(
  double size, {
  int weight = 400,
  Color color = _ink,
  double? lh,
  double tracking = 0,
}) => ts(size, lh: lh, weight: weight, color: color, letterSpacing: tracking);

Widget _box(
  double l,
  double t,
  double w,
  double h,
  Color c, {
  bool round = false,
  Border? border,
}) => Positioned(
  left: l,
  top: t,
  width: w,
  height: h,
  child: DecoratedBox(
    decoration: round
        ? ShapeDecoration(
            color: c,
            shape: CircleBorder(side: border?.top ?? BorderSide.none),
          )
        : BoxDecoration(color: c, border: border),
  ),
);

class _Title extends StatelessWidget {
  const _Title(this.text, {this.selected = false});

  final String text;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 64,
      top: 64,
      width: 832,
      height: 76,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  text,
                  style: _t(44, weight: 600, tracking: -44 * 0.025),
                ),
              ),
            ),
          ),
          if (selected) const _SelectionFrame(),
        ],
      ),
    );
  }
}

/// 1px accent border with 8 square 8x8 handles (white fill, accent border).
class _SelectionFrame extends StatelessWidget {
  const _SelectionFrame();

  @override
  Widget build(BuildContext context) {
    const w = 832.0;
    const h = 76.0;
    const pos = [
      (0.0, 0.0),
      (.5, 0.0),
      (1.0, 0.0),
      (0.0, .5),
      (1.0, .5),
      (0.0, 1.0),
      (.5, 1.0),
      (1.0, 1.0),
    ];
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(border: Border.all(color: _accent)),
            ),
          ),
          // Handles are placed relative to the padding box (inside the 1px border).
          for (final (x, y) in pos)
            Positioned(
              left: 1 + x * (w - 2) - 4,
              top: 1 + y * (h - 2) - 4,
              width: 8,
              height: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  border: Border.all(color: _accent),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Widget _kicker(String text) => Positioned(
  left: 76,
  top: 30,
  child: Text(text, style: _t(15, weight: 500, color: _muted)),
);

List<Widget> _roadmap(bool selected) {
  const cols = [
    ('Q1', ['Neue Website live', 'Kundenportal Beta', 'Team auf 12 Personen']),
    ('Q2', ['App für iOS und Android', 'Zahlung per Rechnung']),
    ('Q3/Q4', ['Ausbau Österreich', 'Partnerprogramm', 'Version 2.0']),
  ];
  return [
    _kicker('Chuk Development · 2027'),
    _Title('Roadmap 2027', selected: selected),
    _box(76, 184, 808, 2, _line),
    for (var i = 0; i < cols.length; i++)
      Positioned(
        left: 76.0 + i * 280,
        top: 176,
        width: 248,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(cols[i].$1, style: _t(28, weight: 600)),
            const SizedBox(height: 12),
            const SizedBox(
              width: 40,
              height: 3,
              child: ColoredBox(color: _accent),
            ),
            const SizedBox(height: 20),
            for (var j = 0; j < cols[i].$2.length; j++) ...[
              if (j > 0) const SizedBox(height: 12),
              Row(
                children: [
                  const SizedBox(
                    width: 6,
                    height: 6,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _muted,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(cols[i].$2[j], style: _t(19)),
                ],
              ),
            ],
          ],
        ),
      ),
    Positioned(
      left: 76,
      bottom: 28,
      child: Text('Stand Dezember 2026', style: _t(13, color: _muted)),
    ),
  ];
}

List<Widget> _cover() => [
  _box(76, 76, 56, 6, _accent),
  Positioned(
    left: 72,
    top: 200,
    child: Text(
      'Roadmap 2027',
      style: _t(64, weight: 600, lh: 64 * 1.05, tracking: -64 * 0.025),
    ),
  ),
  Positioned(
    left: 76,
    top: 290,
    child: Text('Was wir im nächsten Jahr bauen', style: _t(24, color: _muted)),
  ),
  Positioned(
    left: 76,
    bottom: 56,
    child: Text(
      'Chuk Development · Dezember 2026',
      style: _t(15, color: _muted),
    ),
  ),
  // Drawn on a full-stage canvas: a scaled box that sticks out of the stage
  // left render artifacts in the small thumbnails.
  const Positioned.fill(
    child: CustomPaint(
      painter: _Ring(
        _line,
        2,
        Rect.fromLTWH(stageW + 120 - 420, 120, 420, 420),
      ),
    ),
  ),
  _box(stageW - 60 - 28, 300, 28, 28, _accent, round: true),
];

List<Widget> _goals() {
  const goals = [
    ('3', 'neue Produkte'),
    ('40 %', 'mehr Umsatz'),
    ('12', 'Personen im Team'),
  ];
  return [
    const _Title('Ziele'),
    for (var i = 0; i < goals.length; i++)
      Positioned(
        left: 76.0 + i * 280,
        top: 210,
        width: 240,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              goals[i].$1,
              style: _t(
                72,
                weight: 600,
                lh: 72,
                tracking: -72 * 0.025,
                color: i == 1 ? _accent : _ink,
              ),
            ),
            const SizedBox(height: 16),
            Text(goals[i].$2, style: _t(22, color: _muted)),
          ],
        ),
      ),
  ];
}

List<Widget> _team() => [
  const _Title('Team'),
  for (var i = 0; i < 4; i++)
    Positioned(
      left: 96.0 + i * 200,
      top: 200,
      width: 160,
      child: Column(
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              color: const Color(0xFFF4F4F5),
              shape: BoxShape.circle,
              border: Border.all(color: _line, width: 2),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            width: 110,
            height: 12,
            decoration: BoxDecoration(
              color: _zinc300,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: 80,
            height: 10,
            decoration: BoxDecoration(
              color: _line,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ],
      ),
    ),
];

List<Widget> _budget() {
  const bars = [140.0, 180.0, 220.0, 260.0];
  return [
    const _Title('Budget'),
    _box(96, 440, 560, 2, _line),
    for (var i = 0; i < bars.length; i++)
      _box(
        128.0 + i * 130,
        440 - bars[i],
        72,
        bars[i],
        i == 3 ? _accent : _zinc300,
      ),
    Positioned(
      left: 720,
      top: 220,
      width: 200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('412.300 €', style: _t(20)),
          const SizedBox(height: 8),
          Text('Umsatzziel 2027', style: _t(15, color: _muted)),
        ],
      ),
    ),
  ];
}

List<Widget> _nextSteps() {
  const steps = ['Budget freigeben', 'Team einstellen', 'Kick-off im Januar'];
  return [
    const _Title('Nächste Schritte'),
    for (var i = 0; i < steps.length; i++)
      Positioned(
        left: 88,
        top: 200.0 + i * 80,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == 0 ? _accent : _ink,
                shape: BoxShape.circle,
              ),
              child: Text(
                '${i + 1}',
                style: _t(18, weight: 600, color: const Color(0xFFFFFFFF)),
              ),
            ),
            const SizedBox(width: 20),
            Text(steps[i], style: _t(26)),
          ],
        ),
      ),
  ];
}

List<Widget> _slide(int index, bool selected) => switch (index) {
  0 => _cover(),
  1 => _roadmap(selected),
  2 => _goals(),
  3 => _team(),
  4 => _budget(),
  _ => _nextSteps(),
};

/// A slide rendered at the given width (16:9).
class SlideRender extends StatelessWidget {
  const SlideRender({
    super.key,
    required this.index,
    required this.width,
    this.selected = false,
  });

  final int index;
  final double width;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scale = width / stageW;
    return SizedBox(
      width: width,
      height: width * 9 / 16,
      child: ClipRect(
        child: ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: stageW,
            maxWidth: stageW,
            minHeight: stageH,
            maxHeight: stageH,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: stageW,
                height: stageH,
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  children: _slide(index, selected),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A circle outline (border-box like CSS: the stroke sits inside the box).
class _Ring extends CustomPainter {
  const _Ring(this.color, this.width, this.box);

  final Color color;
  final double width;
  final Rect box;

  @override
  void paint(Canvas canvas, Size size) {
    // A filled even-odd ring, not a stroked circle: the software rasterizer
    // drew a hairline stroke at thumbnail scale with stray coverage.
    canvas.clipRect(Offset.zero & size);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(box)
        ..addOval(box.deflate(width)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Ring old) =>
      old.color != color || old.width != width || old.box != box;
}
