import 'package:flutter_test/flutter_test.dart';
import 'package:chuk_chat/features/artifacts/drawing/technical_drawing_data.dart';
import 'package:chuk_chat/features/artifacts/drawing/technical_drawing_svg_export.dart';

void main() {
  test('sheet, layer order and negative offsets match the SVG', () {
    const raw =
        '{"elements":[{"type":"note","x":0,"y":0,"text":"A"},{"type":"rect","x":"-25","y":-10,"w":300,"h":200}]}';
    final drawing = TechDrawData.fromJson(raw)!;
    expect(drawing.elements.first['type'], 'rect');
    expect(
      [drawing.sheetW, drawing.sheetH, drawing.originX, drawing.originY],
      [335, 265, 45, 25],
    );
    final svg = technicalDrawingToSvg(raw);
    expect(svg, contains('viewBox="0 0 335 265"'));
    expect(svg, contains('translate(45,25)'));
  });
  test('invalid input has no export', () {
    for (final s in ['[1]', '{', '{"elements":1}']) {
      expect(technicalDrawingToSvg(s), isNull);
    }
  });
}
