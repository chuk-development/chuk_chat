// The landscape on screen: the cached still image (cross-faded when the
// look changes) and a light animated layer on top (rain, snow, ripples,
// twinkling stars, glitter, birds, lightning).
//
// The animated layer runs on one clock at ~11 frames a second (pixel art
// moves in steps). It only repaints its own layer, pauses while the card is
// off screen or its route is hidden (TickerMode), and does not run at all
// when the platform asks for reduced motion: then it shows one still frame.
// It also stops by itself after [kEffectBudgetMs] of screen time and starts
// again when the look changes (docs/DESIGN.md §8: nothing moves forever).

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_renderer.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';

/// Milliseconds per animation frame.
const int kEffectFrameMs = 90;

/// How long the layer moves (on screen) before it rests on a still frame.
const int kEffectBudgetMs = 12000;

/// The scene, scaled with hard pixel edges to the widget's width. Shows the
/// rows [top] to [bottom] of the 160 x 165 grid.
class PixelScene extends StatefulWidget {
  const PixelScene({
    super.key,
    required this.spec,
    required this.mood,
    this.top = 0,
    this.bottom = kSceneH,
    this.animate = true,
    this.frame,
  });

  final SceneSpec spec;
  final Mood mood;
  final int top;
  final int bottom;
  final bool animate;

  /// Pins the animation frame (for previews and tests).
  final int? frame;

  @override
  State<PixelScene> createState() => _PixelSceneState();
}

class _PixelSceneState extends State<PixelScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  ui.Image? _prev;
  late ui.Image _image = SceneCache.image(widget.spec, widget.mood);
  Timer? _timer;
  final Stopwatch _clock = Stopwatch();
  bool _tickerOn = true;
  bool _reduced = false;
  int _left = kEffectBudgetMs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerOn = TickerMode.valuesOf(context).enabled;
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncClock();
  }

  @override
  void didUpdateWidget(PixelScene old) {
    super.didUpdateWidget(old);
    final ui.Image next = SceneCache.image(widget.spec, widget.mood);
    if (!identical(next, _image)) {
      _prev = _image;
      _image = next;
      _left = kEffectBudgetMs;
      if (_reduced || !widget.animate) {
        _fade.value = 1;
      } else {
        _fade.forward(from: 0);
      }
    }
    _syncClock();
  }

  bool get _moves =>
      widget.animate && widget.frame == null && _tickerOn && !_reduced;

  void _syncClock() {
    if (_moves && _left > 0) {
      if (_timer == null) {
        _clock.start();
        _timer = Timer.periodic(
          const Duration(milliseconds: kEffectFrameMs),
          (_) => _tick(),
        );
      }
    } else {
      _timer?.cancel();
      _timer = null;
      _clock.stop();
    }
  }

  void _tick() {
    if (!mounted || !_onScreen()) return;
    _left -= kEffectFrameMs;
    if (_left <= 0) {
      _timer?.cancel();
      _timer = null;
      _clock.stop();
      return;
    }
    _frame.value = _clock.elapsedMilliseconds ~/ kEffectFrameMs;
  }

  bool _onScreen() {
    final RenderObject? ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return false;
    final Offset o = ro.localToGlobal(Offset.zero);
    final Size screen = MediaQuery.sizeOf(context);
    return o.dy < screen.height &&
        o.dy + ro.size.height > 0 &&
        o.dx < screen.width &&
        o.dx + ro.size.width > 0;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final int rows = widget.bottom - widget.top;
    return AspectRatio(
      aspectRatio: kSceneW / rows,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          RepaintBoundary(
            child: CustomPaint(
              painter: _StillPainter(
                image: _image,
                prev: _prev,
                fade: _fade,
                top: widget.top,
                bottom: widget.bottom,
              ),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              painter: EffectsPainter(
                spec: widget.spec,
                mood: widget.mood,
                frame: widget.frame == null ? _frame : null,
                fixedFrame: widget.frame ?? 0,
                top: widget.top,
                bottom: widget.bottom,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StillPainter extends CustomPainter {
  _StillPainter({
    required this.image,
    required this.prev,
    required this.fade,
    required this.top,
    required this.bottom,
  }) : super(repaint: fade);

  final ui.Image image;
  final ui.Image? prev;
  final Animation<double> fade;
  final int top;
  final int bottom;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect src = Rect.fromLTRB(
      0,
      top.toDouble(),
      kSceneW.toDouble(),
      bottom.toDouble(),
    );
    final Rect dst = Offset.zero & size;
    final Paint p = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false;
    final double t = fade.value;
    final ui.Image? before = prev;
    if (t < 1 && before != null) {
      canvas.drawImageRect(before, src, dst, p);
      p.color = Color.fromRGBO(0, 0, 0, t);
    }
    canvas.drawImageRect(image, src, dst, p);
  }

  @override
  bool shouldRepaint(_StillPainter old) =>
      !identical(old.image, image) ||
      !identical(old.prev, prev) ||
      old.top != top ||
      old.bottom != bottom;
}

/// The moving layer. Paints in grid pixels; one frame per [kEffectFrameMs].
class EffectsPainter extends CustomPainter {
  EffectsPainter({
    required this.spec,
    required this.mood,
    required this.frame,
    this.fixedFrame = 0,
    this.top = 0,
    this.bottom = kSceneH,
  }) : super(repaint: frame);

  final SceneSpec spec;
  final Mood mood;
  final ValueListenable<int>? frame;
  final int fixedFrame;
  final int top;
  final int bottom;

  late Canvas _c;
  final Map<int, Path> _paths = <int, Path>{};

  void _px(double x, double y, Color c, [double w = 1, double h = 1]) {
    final int xi = x.floor();
    final int yi = y.floor();
    if (yi < top - 1 || yi > bottom) return;
    (_paths[c.toARGB32()] ??= Path()).addRect(
      Rect.fromLTWH(xi.toDouble(), yi.toDouble(), w, h),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final int f = frame?.value ?? fixedFrame;
    final double s = size.width / kSceneW;
    _c = canvas;
    _paths.clear();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(s);
    canvas.translate(0, -top.toDouble());
    final WeatherKind k = spec.kind;
    if (spec.discShows && k != WeatherKind.fog) _glitter(f);
    if (k.isWet) {
      _ripples(f);
      _rain(f);
    }
    if (k == WeatherKind.snow) _snow(f);
    if (spec.phase == DayPhase.night && k.showsSky) _twinkle(f);
    if (!spec.night && k.showsSky) _birds(f);
    final Paint paint = Paint()..isAntiAlias = false;
    for (final MapEntry<int, Path> e in _paths.entries) {
      _c.drawPath(e.value, paint..color = Color(e.key));
    }
    if (k == WeatherKind.thunder) _lightning(f, size, s);
    canvas.restore();
  }

  void _glitter(int f) {
    final d = spec.disc;
    final int step = f ~/ 2;
    for (int y = kHorizon + 3; y < kGroundTop - 1; y++) {
      final int dd = y - kHorizon;
      final double half = 2 + dd * 0.34;
      // A dash lights up, another goes dark: the column shimmers.
      for (int i = 0; i < 2; i++) {
        final double r = hash2(y * 3 + i, step, spec.seed + 101);
        final double x = (d.x + (r * 2 - 1) * half * 0.9).roundToDouble();
        final double len = 2 + (hash2(y, step + i, 5) * 3).floorToDouble();
        _px(x, y.toDouble(), i == 0 ? mood.sun : mood.sky[2], len);
      }
    }
  }

  void _rain(int f) {
    final int n = switch (spec.kind) {
      WeatherKind.drizzle => 34,
      WeatherKind.heavyRain => 150,
      WeatherKind.thunder => 130,
      _ => 95,
    };
    final bool short = spec.kind == WeatherKind.drizzle;
    for (int i = 0; i < n; i++) {
      final double speed = 6 + hash2(i, 3, 11) * 4;
      final double y = (hash2(i, 2, 11) * 140 + f * speed) % 140 - 12;
      final double x0 = hash2(i, 1, 11) * 190 - 10;
      final double x = x0 - y * 0.22;
      final int len = short ? 2 : 4 + (hash2(i, 4, 11) * 5).floor();
      final Color c = hash2(i, 5, 11) > 0.55 ? mood.sky[5] : mood.sky[4];
      for (int k = 0; k < len; k++) {
        final double py = y - k;
        if (py > kGroundTop + 1) continue;
        _px(x + k * 0.22, py, c);
      }
    }
  }

  void _ripples(int f) {
    for (int i = 0; i < 14; i++) {
      const int cycle = 14;
      final int age = (f + (hash2(i, 6, 13) * cycle).floor()) % cycle;
      if (age > 10) continue;
      final int gen = (f + (hash2(i, 6, 13) * cycle).floor()) ~/ cycle;
      final double cx = 6 + hash2(i, gen, 14) * 148;
      final double cy = kHorizon + 8 + hash2(i, gen, 15) * 28;
      final double rx = 1.5 + age * 0.6;
      final double ry = math.max(0.8, rx * 0.3);
      final Color c = age < 6 ? mood.sky[4] : mood.sky[3];
      final int steps = (rx * 6).ceil() + 6;
      for (int a = 0; a < steps; a++) {
        final double t = a / steps * 2 * math.pi;
        _px(cx + math.cos(t) * rx, cy + math.sin(t) * ry, c);
      }
    }
  }

  void _snow(int f) {
    for (int i = 0; i < 70; i++) {
      final double speed = 0.7 + hash2(i, 3, 21) * 0.9;
      final double y = (hash2(i, 2, 21) * 135 + f * speed) % 135 - 4;
      final double x =
          hash2(i, 1, 21) * 164 - 2 + math.sin((f + i * 7) * 0.12) * 2.2;
      final bool big = hash2(i, 4, 21) > 0.8;
      _px(x, y, mood.text, big ? 2 : 1, big ? 2 : 1);
    }
  }

  void _twinkle(int f) {
    for (int i = 0; i < 12; i++) {
      final double x = 4 + hash2(i, 1, 31) * 152;
      final double y = 2 + hash2(i, 2, 31) * 60;
      final double on = hash2(i, f ~/ 4, 32);
      final Color c = Color.lerp(mood.text, mood.sky[5], 0.3)!;
      if (on > 0.55) {
        _px(x, y, c);
        if (on > 0.85) {
          _px(x - 1, y, c);
          _px(x + 1, y, c);
          _px(x, y - 1, c);
          _px(x, y + 1, c);
        }
      }
    }
  }

  void _birds(int f) {
    const List<(double, double)> flock = <(double, double)>[
      (0, 0),
      (7, -3),
      (14, 2),
    ];
    // A small flock drifting back and forth beside the peak.
    final double drift = 12 * math.sin(f * 0.012);
    // Keep clear of the sun.
    final double home = spec.disc.x > 56 ? 28 : 74;
    for (int i = 0; i < flock.length; i++) {
      final double x = home + flock[i].$1 + drift;
      final double y = 40 + flock[i].$2 + math.sin((f + i * 5) * 0.2);
      final bool up = ((f ~/ 3) + i).isEven;
      final Color c = Color.lerp(mood.land[0], mood.ground, 0.5)!;
      final List<(int, int)> shape = up
          ? const <(int, int)>[(-2, -1), (-1, 0), (0, 0), (1, 0), (2, -1)]
          : const <(int, int)>[(-2, 0), (-1, -1), (0, 0), (1, -1), (2, 0)];
      for (final (int dx, int dy) in shape) {
        _px(x + dx, y + dy, c);
      }
    }
  }

  void _lightning(int f, Size size, double s) {
    const int period = 56;
    final int phase = f % period;
    if (phase != 40 && phase != 41 && phase != 43) return;
    final int bolt = f ~/ period;
    final Paint p = Paint()..isAntiAlias = false;
    // The flash: the whole scene inverts for a frame.
    if (phase != 41) {
      _c.drawRect(
        Rect.fromLTWH(
          0,
          top.toDouble(),
          kSceneW.toDouble(),
          (bottom - top) * 1.0,
        ),
        Paint()
          ..color = mood.text
          ..blendMode = BlendMode.difference,
      );
    }
    double x = 30 + hash2(bolt, 1, 41) * 50;
    double y = 6;
    final Path path = Path();
    while (y < 62) {
      final double nx = x + (hash2(bolt, y.round(), 42) * 8 - 4);
      final double ny = y + 4 + hash2(bolt, y.round(), 43) * 5;
      final int steps = (ny - y).ceil();
      for (int k = 0; k <= steps; k++) {
        final double t = k / steps;
        path.addRect(
          Rect.fromLTWH(
            (x + (nx - x) * t).floorToDouble(),
            (y + (ny - y) * t).floorToDouble(),
            1,
            1,
          ),
        );
      }
      x = nx;
      y = ny;
    }
    _c.drawPath(path, p..color = phase == 41 ? mood.sun : mood.ground);
  }

  @override
  bool shouldRepaint(EffectsPainter old) =>
      old.spec.key != spec.key ||
      old.mood.key != mood.key ||
      old.frame != frame ||
      old.fixedFrame != fixedFrame ||
      old.top != top ||
      old.bottom != bottom;
}
