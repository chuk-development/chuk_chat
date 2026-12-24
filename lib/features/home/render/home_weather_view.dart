// lib/features/home/render/home_weather_view.dart
//
// The app side of the built-in weather widget (docs/HOME_HTML.md §9): turns
// the stored weather into what the page shows. Every hour of the strip is
// one picture, painted by the renderer of the chat card (pixel_weather/):
// the scene with its rain, snow or birds, the bars and the knob on a grid
// of 160 x 165 pixels, and the big temperature apart. The page scales them.
//
// The pictures go only to the page; they are never stored.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/hour_chart.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_font.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_card.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_renderer.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_view.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_strings.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/services/home_weather.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

/// The frame of the moving layer (rain, birds) the still pictures show.
const int _frame = 5;

/// The rows of the picture without the chart.
const int _sceneRows = 126;

String _css(ui.Color c) =>
    '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// What the page gets instead of the stored state: the texts, and per hour
/// the pictures. [onlySlot] paints that one hour and leaves the other
/// pictures out, for the first frame.
Future<Map<String, dynamic>> buildHomeWeatherView(
  HomeWidget widget, {
  required AppLocalizations strings,
  required bool h12,
  int? onlySlot,
}) async {
  final Map<String, dynamic>? stored = homeWeatherData(widget.state);
  final DateTime? at = homeWeatherFetchedAt(widget.state);
  if (stored == null || at == null) {
    return homeWeatherPlaceholder(widget, strings);
  }
  final PixelWeatherData data = PixelWeatherData.parse(
    stored,
    now: at.toLocal(),
  );
  final bool half = widget.size == HomeSize.half;
  final bool bars = !half && data.hasBars;
  final int rows = bars ? kSceneH : _sceneRows;
  final double minutes = data.hoursOf(0) - data.hoursOf(0).floor();
  final List<Map<String, dynamic>> slots = <Map<String, dynamic>>[];
  for (final HourSlot slot in data.slots) {
    final int i = slot.index;
    final SlotLook look = lookForSlot(data, i, strings, h12: h12);
    final Mood m = look.mood;
    final PixelGlyph glyph = layoutPixelText(look.temp);
    double fp = half ? 1.5 : 1.22;
    if ((glyph.width + 1) * fp > 74) fp = 74 / (glyph.width + 1);
    final bool paint = onlySlot == null || onlySlot == i;
    slots.add(<String, dynamic>{
      'condition': look.condition,
      'temp': look.temp,
      'temp_w': double.parse(((glyph.width + 1) * fp).toStringAsFixed(2)),
      'hour': hourLabel(strings, slot.hour, h12: h12),
      if (slot.hour % 6 == 0)
        'axis_label': hourLabel(strings, slot.hour, h12: h12),
      'ground': _css(m.ground),
      'text': _css(m.text),
      'axis': _css(m.axis),
      'shadow': _css(m.shadow),
      if (paint) ...<String, dynamic>{
        'pic': await _scene(data, look, i, rows: rows, half: half, bars: bars),
        if (glyph.width > 0) 'temp_pic': await _digits(glyph, m),
      },
    });
  }
  return <String, dynamic>{
    'place': shortPlace(
      data.location.isEmpty ? homeWeatherPlace(widget.state) : data.location,
    ),
    'rows': rows,
    'bars': bars,
    'at': at.millisecondsSinceEpoch,
    // The start of slot 0's hour: the page finds the current hour from it.
    'base': at.millisecondsSinceEpoch - (minutes * 3600000).round(),
    'now': strings.pxwNow,
    'as_of': strings.pxwAsOf,
    'h12': h12,
    'slots': slots,
  };
}

/// The widget before its first weather.
Map<String, dynamic> homeWeatherPlaceholder(
  HomeWidget widget,
  AppLocalizations strings,
) => <String, dynamic>{
  'place': shortPlace(homeWeatherPlace(widget.state)),
  'note': strings.pxwNoData,
};

/// The slot of the hour it is [now], as the page counts it.
int homeWeatherNowSlot(Map<String, dynamic> state, DateTime now) {
  final Map<String, dynamic>? data = homeWeatherData(state);
  final DateTime? at = homeWeatherFetchedAt(state);
  if (data == null || at == null) return 0;
  final double hours = parseClock(asJsonMap(data['current'])['time']) ?? 0;
  final double past =
      now.toUtc().difference(at).inSeconds / 3600 + hours - hours.floor();
  return past.floor().clamp(0, 23);
}

Future<String> _scene(
  PixelWeatherData data,
  SlotLook look,
  int slot, {
  required int rows,
  required bool half,
  required bool bars,
}) {
  final SceneSpec spec = half
      ? SceneSpec(
          phase: look.spec.phase,
          kind: look.spec.kind,
          arc: look.spec.arc,
          compact: true,
        )
      : look.spec;
  return _png(kSceneW, rows, (ui.Canvas canvas) {
    canvas.drawImage(SceneCache.image(spec, look.mood), ui.Offset.zero, _hard);
    EffectsPainter(
      spec: spec,
      mood: look.mood,
      frame: null,
      fixedFrame: _frame,
      bottom: rows,
    ).paint(canvas, ui.Size(kSceneW.toDouble(), rows.toDouble()));
    if (!bars) return;
    canvas.translate(0, kChartTop);
    HourBarsPainter(
      slots: data.slots,
      selected: slot,
      unit: 1,
      mood: look.mood,
      knob: look.knob,
    ).paint(canvas, const ui.Size(160, kChartRows));
  });
}

/// The temperature with its drop shadow, one picture pixel per font pixel.
Future<String> _digits(PixelGlyph g, Mood m) =>
    _png(g.width + 1, g.height + 1, (ui.Canvas canvas) {
      for (final (int d, ui.Color c) in <(int, ui.Color)>[
        (1, m.shadow),
        (0, m.text),
      ]) {
        final ui.Path path = ui.Path();
        for (int y = 0; y < g.height; y++) {
          for (int x = 0; x < g.width; x++) {
            if (!g.at(x, y)) continue;
            path.addRect(ui.Rect.fromLTWH(x + d * 1.0, y + d * 1.0, 1, 1));
          }
        }
        canvas.drawPath(path, _hard..color = c);
      }
    });

ui.Paint get _hard => ui.Paint()
  ..isAntiAlias = false
  ..filterQuality = ui.FilterQuality.none;

Future<String> _png(
  int width,
  int height,
  void Function(ui.Canvas canvas) paint,
) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  paint(ui.Canvas(recorder));
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(width, height);
  picture.dispose();
  final ByteData? bytes = await image.toByteData(
    format: ui.ImageByteFormat.png,
  );
  image.dispose();
  if (bytes == null) throw StateError('The weather picture was not encoded.');
  return 'data:image/png;base64,${base64Encode(Uint8List.sublistView(bytes))}';
}
