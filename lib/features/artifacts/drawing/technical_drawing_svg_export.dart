// lib/features/artifacts/drawing/technical_drawing_svg_export.dart
//
// Converts technical_drawing JSON artifacts into standalone SVG strings
// so users can download their drawings in a universally supported format.

import 'dart:math' as math;

import 'package:chuk_chat/features/artifacts/drawing/technical_drawing_data.dart';

/// Converts a technical_drawing JSON string into an SVG document string.
///
/// Returns null if the JSON cannot be parsed.
String? technicalDrawingToSvg(String jsonString) {
  final TechDrawData? data;
  try {
    data = TechDrawData.fromJson(jsonString);
  } catch (_) {
    return null;
  }
  if (data == null) return null;
  final sheetW = data.sheetW;
  final sheetH = data.sheetH;
  final originX = data.originX;
  final originY = data.originY;

  final sb = StringBuffer()
    ..writeln(
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'viewBox="0 0 ${_f(sheetW)} ${_f(sheetH)}" '
      'width="${_f(sheetW)}mm" height="${_f(sheetH)}mm">',
    )
    ..writeln(
      '<rect width="${_f(sheetW)}" height="${_f(sheetH)}" fill="white"/>',
    )
    ..writeln(
      '<rect x="5" y="5" width="${_f(sheetW - 10)}" height="${_f(sheetH - 10)}" '
      'fill="none" stroke="black" stroke-width="0.5"/>',
    )
    // Content group: all element coordinates get shifted by origin so
    // negative JSON coords (dim text past x=0) land inside the frame.
    ..writeln('<g transform="translate(${_f(originX)},${_f(originY)})">');

  for (final e in data.elements) {
    _writeElement(sb, e);
  }

  sb.writeln('</g>');

  _writeTitleBlock(sb, data.meta, sheetW, sheetH);

  sb.writeln('</svg>');
  return sb.toString();
}

void _writeElement(StringBuffer sb, Map<String, dynamic> e) {
  final type = e['type'] as String? ?? '';
  switch (type) {
    case 'rect':
      _writeRect(sb, e);
    case 'circle':
      _writeCircle(sb, e);
    case 'line':
      _writeLine(sb, e);
    case 'dimension':
      _writeDimension(sb, e);
    case 'note':
      _writeNote(sb, e);
  }
}

String _strokeWidth(String weight) => weight == 'thick' ? '0.7' : '0.25';

String? _dashArray(String lineStyle) {
  if (lineStyle == 'dashed') return '6 3';
  if (lineStyle == 'centerline') return '12 3 3 3';
  return null;
}

String _strokeAttrs(Map<String, dynamic> e) {
  final weight = e['weight'] as String? ?? 'thin';
  final lineStyle = e['lineStyle'] as String? ?? 'solid';
  final dash = _dashArray(lineStyle);
  final sw = _strokeWidth(weight);
  final stroke = _normalizeHex(e['color']) ?? 'black';
  final fill = _normalizeHex(e['fill']) ?? 'none';
  final base = 'stroke="$stroke" stroke-width="$sw" fill="$fill"';
  return dash == null ? base : '$base stroke-dasharray="$dash"';
}

/// Normalize hex (#RGB, #RRGGBB, RGB, RRGGBB) → "#RRGGBB". Returns null
/// on invalid input (caller substitutes default). 'none' / empty → "none".
String? _normalizeHex(dynamic v) {
  if (v is! String) return null;
  final t = v.trim();
  if (t.isEmpty) return null;
  if (t.toLowerCase() == 'none') return 'none';
  var h = t.startsWith('#') ? t.substring(1) : t;
  if (h.length == 3) {
    h = h.split('').map((c) => '$c$c').join();
  }
  if (h.length != 6) return null;
  if (int.tryParse(h, radix: 16) == null) return null;
  return '#${h.toUpperCase()}';
}

void _writeRect(StringBuffer sb, Map<String, dynamic> e) {
  sb.writeln(
    '<rect x="${_f(drawingNumber(e['x']))}" y="${_f(drawingNumber(e['y']))}" '
    'width="${_f(drawingNumber(e['w']))}" height="${_f(drawingNumber(e['h']))}" '
    '${_strokeAttrs(e)}/>',
  );
}

void _writeCircle(StringBuffer sb, Map<String, dynamic> e) {
  sb.writeln(
    '<circle cx="${_f(drawingNumber(e['cx']))}" cy="${_f(drawingNumber(e['cy']))}" '
    'r="${_f(drawingNumber(e['r']))}" ${_strokeAttrs(e)}/>',
  );
}

void _writeLine(StringBuffer sb, Map<String, dynamic> e) {
  sb.writeln(
    '<line x1="${_f(drawingNumber(e['x1']))}" y1="${_f(drawingNumber(e['y1']))}" '
    'x2="${_f(drawingNumber(e['x2']))}" y2="${_f(drawingNumber(e['y2']))}" '
    '${_strokeAttrs(e)}/>',
  );
}

void _writeDimension(StringBuffer sb, Map<String, dynamic> e) {
  final subtype = e['subtype'] as String? ?? '';
  final value = e['value'] as String? ?? '';
  const thinStroke = 'stroke="black" stroke-width="0.25" fill="none"';

  switch (subtype) {
    case 'linear_h':
      {
        final x1 = drawingNumber(e['x1']);
        final x2 = drawingNumber(e['x2']);
        final y = drawingNumber(e['y']);
        final offset = drawingNumber(e['offset']);
        final dimY = y + offset;
        final sign = offset >= 0 ? 1.0 : -1.0;
        final extStart = y + 1.0 * sign; // DIN gap from part edge
        final extEnd = dimY + 2.0 * sign;
        sb
          ..writeln(
            '<line x1="${_f(x1)}" y1="${_f(extStart)}" x2="${_f(x1)}" y2="${_f(extEnd)}" $thinStroke/>',
          )
          ..writeln(
            '<line x1="${_f(x2)}" y1="${_f(extStart)}" x2="${_f(x2)}" y2="${_f(extEnd)}" $thinStroke/>',
          )
          ..writeln(
            '<line x1="${_f(x1)}" y1="${_f(dimY)}" x2="${_f(x2)}" y2="${_f(dimY)}" $thinStroke/>',
          );
        _writeArrow(sb, x1, dimY, x2, dimY);
        _writeArrow(sb, x2, dimY, x1, dimY);
        final midX = (x1 + x2) / 2;
        _writeDimTextAbove(sb, value, midX, dimY - 1.8, rotate: false);
      }
    case 'linear_v':
      {
        final y1 = drawingNumber(e['y1']);
        final y2 = drawingNumber(e['y2']);
        final x = drawingNumber(e['x']);
        final offset = drawingNumber(e['offset']);
        final dimX = x + offset;
        final sign = offset >= 0 ? 1.0 : -1.0;
        final extStart = x + 1.0 * sign;
        final extEnd = dimX + 2.0 * sign;
        sb
          ..writeln(
            '<line x1="${_f(extStart)}" y1="${_f(y1)}" x2="${_f(extEnd)}" y2="${_f(y1)}" $thinStroke/>',
          )
          ..writeln(
            '<line x1="${_f(extStart)}" y1="${_f(y2)}" x2="${_f(extEnd)}" y2="${_f(y2)}" $thinStroke/>',
          )
          ..writeln(
            '<line x1="${_f(dimX)}" y1="${_f(y1)}" x2="${_f(dimX)}" y2="${_f(y2)}" $thinStroke/>',
          );
        _writeArrow(sb, dimX, y1, dimX, y2);
        _writeArrow(sb, dimX, y2, dimX, y1);
        final midY = (y1 + y2) / 2;
        _writeDimTextAbove(sb, value, dimX - 1.8, midY, rotate: true);
      }
    case 'diameter':
      {
        final cx = drawingNumber(e['cx']);
        final cy = drawingNumber(e['cy']);
        final r = drawingNumber(e['r']);
        final angle = drawingNumber(e['angle']) * math.pi / 180;
        final dx = r * math.cos(angle);
        final dy = r * math.sin(angle);
        final p1x = cx - dx;
        final p1y = cy - dy;
        final p2x = cx + dx;
        final p2y = cy + dy;
        sb.writeln(
          '<line x1="${_f(p1x)}" y1="${_f(p1y)}" x2="${_f(p2x)}" y2="${_f(p2y)}" $thinStroke/>',
        );
        _writeArrow(sb, p1x, p1y, p2x, p2y);
        _writeArrow(sb, p2x, p2y, p1x, p1y);
        // Offset text perpendicular to leader.
        final tx = cx + -math.sin(angle) * 3.0;
        final ty = cy + math.cos(angle) * 3.0;
        _writeDimText(sb, value, tx, ty, rotate: false);
      }
  }
}

void _writeArrow(
  StringBuffer sb,
  double tipX,
  double tipY,
  double fromX,
  double fromY,
) {
  const arrowLen = 3.2;
  const arrowHalfW = 0.6;
  final dx = tipX - fromX;
  final dy = tipY - fromY;
  final len = math.sqrt(dx * dx + dy * dy);
  if (len < 1) return;
  final ux = dx / len;
  final uy = dy / len;
  final bx = tipX - ux * arrowLen;
  final by = tipY - uy * arrowLen;
  final px = -uy * arrowHalfW;
  final py = ux * arrowHalfW;
  sb.writeln(
    '<polygon points="${_f(tipX)},${_f(tipY)} '
    '${_f(bx + px)},${_f(by + py)} '
    '${_f(bx - px)},${_f(by - py)}" fill="black"/>',
  );
}

/// Text with opaque white background — used when text must break through
/// geometry (e.g. diameter leader).
void _writeDimText(
  StringBuffer sb,
  String value,
  double cx,
  double cy, {
  required bool rotate,
}) {
  final escaped = _escapeXml(value);
  final estW = value.length * 2.0;
  const h = 4.0;
  if (rotate) {
    sb
      ..writeln(
        '<rect x="${_f(cx - h / 2)}" y="${_f(cy - estW / 2)}" '
        'width="${_f(h)}" height="${_f(estW)}" fill="white"/>',
      )
      ..writeln(
        '<text x="${_f(cx)}" y="${_f(cy)}" font-family="sans-serif" '
        'font-size="3.2" text-anchor="middle" dominant-baseline="middle" '
        'transform="rotate(-90 ${_f(cx)} ${_f(cy)})">$escaped</text>',
      );
  } else {
    sb
      ..writeln(
        '<rect x="${_f(cx - estW / 2)}" y="${_f(cy - h / 2)}" '
        'width="${_f(estW)}" height="${_f(h)}" fill="white"/>',
      )
      ..writeln(
        '<text x="${_f(cx)}" y="${_f(cy)}" font-family="sans-serif" '
        'font-size="3.2" text-anchor="middle" dominant-baseline="middle">'
        '$escaped</text>',
      );
  }
}

/// DIN-style dim text: placed ABOVE the dim line, no background needed since
/// line does not cross text.
void _writeDimTextAbove(
  StringBuffer sb,
  String value,
  double anchorX,
  double anchorY, {
  required bool rotate,
}) {
  final escaped = _escapeXml(value);
  if (rotate) {
    sb.writeln(
      '<text x="${_f(anchorX)}" y="${_f(anchorY)}" font-family="sans-serif" '
      'font-size="3.2" text-anchor="middle" dominant-baseline="alphabetic" '
      'transform="rotate(-90 ${_f(anchorX)} ${_f(anchorY)})">$escaped</text>',
    );
  } else {
    sb.writeln(
      '<text x="${_f(anchorX)}" y="${_f(anchorY)}" font-family="sans-serif" '
      'font-size="3.2" text-anchor="middle" dominant-baseline="alphabetic">'
      '$escaped</text>',
    );
  }
}

void _writeNote(StringBuffer sb, Map<String, dynamic> e) {
  final x = drawingNumber(e['x']);
  final y = drawingNumber(e['y']);
  final text = _escapeXml(e['text'] as String? ?? '');
  final color = _normalizeHex(e['color']) ?? 'black';
  // Rough width estimate (3.2mm font ≈ 1.9mm/char).
  final estW = text.length * 1.9;
  const h = 4.0;
  sb
    ..writeln(
      '<rect x="${_f(x - 0.8)}" y="${_f(y - h + 0.6)}" '
      'width="${_f(estW + 1.6)}" height="${_f(h)}" fill="white"/>',
    )
    ..writeln(
      '<text x="${_f(x)}" y="${_f(y)}" font-family="sans-serif" '
      'font-size="3.2" fill="$color">$text</text>',
    );
}

void _writeTitleBlock(
  StringBuffer sb,
  Map<String, dynamic> meta,
  double sheetW,
  double sheetH,
) {
  const margin = 5.0;
  const blockW = 120.0;
  const blockH = 36.0;
  final bx = sheetW - margin - blockW;
  final by = sheetH - margin - blockH;
  const rowH = 9.0;
  const labelW = 40.0;
  const border = 'stroke="black" stroke-width="0.35" fill="none"';

  // Outer rect + grid.
  sb.writeln(
    '<rect x="${_f(bx)}" y="${_f(by)}" width="${_f(blockW)}" height="${_f(blockH)}" $border/>',
  );
  for (int i = 1; i < 4; i++) {
    final ly = by + rowH * i;
    sb.writeln(
      '<line x1="${_f(bx)}" y1="${_f(ly)}" x2="${_f(bx + blockW)}" y2="${_f(ly)}" $border/>',
    );
  }
  sb.writeln(
    '<line x1="${_f(bx + labelW)}" y1="${_f(by)}" x2="${_f(bx + labelW)}" y2="${_f(by + blockH)}" $border/>',
  );

  final fields = [
    ['Benennung', meta['title']?.toString() ?? ''],
    [
      'Sachnr. / Werkstoff',
      '${meta['partNo'] ?? ''} / ${meta['material'] ?? ''}',
    ],
    [
      'Maßstab / Toleranz',
      '${meta['scale'] ?? ''} / ${meta['tolerance'] ?? ''}',
    ],
    [
      'Ersteller / Datum',
      '${meta['author'] ?? ''} / ${meta['date'] ?? ''}  Bl. ${meta['sheet'] ?? ''}',
    ],
  ];

  for (int i = 0; i < fields.length; i++) {
    final ly = by + rowH * i + rowH / 2;
    sb.writeln(
      '<text x="${_f(bx + 1)}" y="${_f(ly)}" font-family="sans-serif" '
      'font-size="2.5" dominant-baseline="middle">${_escapeXml(fields[i][0])}</text>',
    );
    sb.writeln(
      '<text x="${_f(bx + labelW + 1)}" y="${_f(ly)}" font-family="sans-serif" '
      'font-size="3.2" dominant-baseline="middle">'
      '${_escapeXml(fields[i][1])}</text>',
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────

String _f(double v) {
  if (v == v.truncateToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(2);
}

String _escapeXml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
