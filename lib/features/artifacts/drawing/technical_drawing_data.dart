import 'dart:convert';

import 'package:chuk_chat/features/artifacts/drawing/technical_drawing_layers.dart';

/// Sheet dimensions, origin and paint order shared by the canvas and SVG.
class TechDrawData {
  TechDrawData({
    required this.meta,
    required this.elements,
    required this.sheetW,
    required this.sheetH,
    required this.originX,
    required this.originY,
  });

  final Map<String, dynamic> meta;
  final List<Map<String, dynamic>> elements;
  final double sheetW; // mm
  final double sheetH; // mm
  final double originX; // mm offset added to every content coordinate
  final double originY;

  static TechDrawData? fromJson(String raw) {
    final parsed = jsonDecode(raw.trim());
    if (parsed is! Map<String, dynamic>) return null;

    final meta = (parsed['meta'] as Map<String, dynamic>?) ?? {};
    final rawElems = parsed['elements'] as List? ?? [];
    final elems = rawElems.whereType<Map<String, dynamic>>().toList();

    double minX = double.infinity, minY = double.infinity;
    double maxX = double.negativeInfinity, maxY = double.negativeInfinity;

    void include(double x, double y) {
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    // Expansion to cover dim overshoot + text (~4mm each side of dim line).
    const dimPad = 6.0;
    // Rough note text bounds.
    const notePadAbove = 4.0;
    const noteCharW = 2.0;

    for (final e in elems) {
      final t = e['type'] as String? ?? '';
      switch (t) {
        case 'rect':
          include(drawingNumber(e['x']), drawingNumber(e['y']));
          include(
            drawingNumber(e['x']) + drawingNumber(e['w']),
            drawingNumber(e['y']) + drawingNumber(e['h']),
          );
        case 'circle':
          final cx = drawingNumber(e['cx']);
          final cy = drawingNumber(e['cy']);
          final r = drawingNumber(e['r']);
          include(cx - r, cy - r);
          include(cx + r, cy + r);
        case 'line':
          include(drawingNumber(e['x1']), drawingNumber(e['y1']));
          include(drawingNumber(e['x2']), drawingNumber(e['y2']));
        case 'dimension':
          final sub = e['subtype'] as String? ?? '';
          if (sub == 'linear_h') {
            final y = drawingNumber(e['y']);
            final off = drawingNumber(e['offset']);
            final dimY = y + off;
            final sign = off >= 0 ? 1.0 : -1.0;
            final extY = dimY + sign * dimPad;
            include(drawingNumber(e['x1']), y);
            include(drawingNumber(e['x2']), y);
            include(drawingNumber(e['x1']), extY);
            include(drawingNumber(e['x2']), extY);
          } else if (sub == 'linear_v') {
            final x = drawingNumber(e['x']);
            final off = drawingNumber(e['offset']);
            final dimX = x + off;
            final sign = off >= 0 ? 1.0 : -1.0;
            final extX = dimX + sign * dimPad;
            include(x, drawingNumber(e['y1']));
            include(x, drawingNumber(e['y2']));
            include(extX, drawingNumber(e['y1']));
            include(extX, drawingNumber(e['y2']));
          } else if (sub == 'diameter') {
            final cx = drawingNumber(e['cx']);
            final cy = drawingNumber(e['cy']);
            final r = drawingNumber(e['r']);
            include(cx - r, cy - r);
            include(cx + r, cy + r);
          }
        case 'note':
          final x = drawingNumber(e['x']);
          final y = drawingNumber(e['y']);
          final text = e['text'] as String? ?? '';
          include(x, y - notePadAbove);
          include(x + text.length * noteCharW, y);
      }
    }

    if (!minX.isFinite) {
      minX = 0;
      minY = 0;
      maxX = 297;
      maxY = 210;
    }

    // Margins: DIN A4 style — 20mm left/top, 15mm right, 10mm bottom above
    // title block. Title block: 40mm reserved at sheet bottom for the frame.
    const leftMargin = 20.0;
    const topMargin = 15.0;
    const rightMargin = 15.0;
    const bottomMargin = 10.0;
    const titleBlockH = 40.0;

    final contentW = maxX - minX;
    final contentH = maxY - minY;

    var sheetW = contentW + leftMargin + rightMargin;
    var sheetH = contentH + topMargin + bottomMargin + titleBlockH;

    // Ensure reasonable minimums so single-element drawings still look OK.
    if (sheetW < 210) sheetW = 210;
    if (sheetH < 150) sheetH = 150;

    final originX = leftMargin - minX;
    final originY = topMargin - minY;

    return TechDrawData(
      meta: meta,
      elements: elems
        ..sort(
          (a, b) =>
              technicalDrawingLayerPriority(a)
                  .compareTo(technicalDrawingLayerPriority(b)),
        ),
      sheetW: sheetW,
      sheetH: sheetH,
      originX: originX,
      originY: originY,
    );
  }
}

double drawingNumber(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? 0.0;
  return 0.0;
}
