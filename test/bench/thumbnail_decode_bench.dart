// Benchmark: decoded pixels of small pictures (CHAT-246, audit item 12).
//
// Before CHAT-246 these sites decoded the full picture: a 4000x3000 photo is
// 48 MB of RGBA for a 40 px chip. Now `DisplaySizeImage.forBox` decodes for
// the box at the screen's density (cover: the short side fills the box).
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/thumbnail_decode_bench.dart
//
// It prints, per site, the decoded size and bytes before and after for a
// 4000x3000 photo on a desktop (dpr 1, 1440 px wide) and on a Pixel 7 Pro
// (dpr 2.625, 412 px wide), checks that the decode still covers the box's
// device pixels (as sharp as before), and times one real decode of a
// 4000x3000 PNG, full and for the 40 px chip.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:chuk_chat/features/media/widgets/display_size_image.dart';

class _Site {
  const _Site(this.name, this.w, this.h, {this.cover = false});
  final String name;
  final double? Function(double screenW) w;
  final double? Function(double screenW) h;
  final bool cover;
}

final List<_Site> _sites = <_Site>[
  _Site('agents chip 40x40', (_) => 40, (_) => 40, cover: true),
  _Site('workspace avatar 32x32', (_) => 32, (_) => 32, cover: true),
  _Site('news card thumb 96x96', (_) => 96, (_) => 96, cover: true),
  _Site(
    'markdown image <=540x320',
    (double s) => s < 540 ? s : 540,
    (_) => 320,
  ),
  _Site('web image (fitWidth)', (double s) => s, (_) => null),
  _Site('agents run image <=320 h', (double s) => s, (_) => 320),
  _Site('product card 300x165', (_) => 300, (_) => 165, cover: true),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('decoded bytes per site, 4000x3000 photo', () async {
    const int iw = 4000;
    const int ih = 3000;
    const int full = iw * ih * 4;
    final StringBuffer out = StringBuffer();
    for (final (String device, double dpr, double screenW)
        in <(String, double, double)>[
          ('desktop dpr 1', 1, 1440),
          ('Pixel 7 Pro dpr 2.625', 2.625, 412),
        ]) {
      out.writeln('[thumbs] $device');
      for (final _Site site in _sites) {
        final double? lw = site.w(screenW);
        final double? lh = site.h(screenW);
        final DisplaySizeImage p = DisplaySizeImage.forBox(
          MemoryImage(Uint8List(0)),
          logicalWidth: lw,
          logicalHeight: lh,
          devicePixelRatio: dpr,
          cover: site.cover,
        ) as DisplaySizeImage;
        final ui.TargetImageSize t = DisplaySizeImage.targetSize(
          iw,
          ih,
          width: p.width,
          height: p.height,
          cover: site.cover,
        );
        final int bytes = t.width! * t.height! * 4;
        // Sharp: the decode covers what the box shows in device pixels.
        if (site.cover) {
          expect(t.width! >= (lw! * dpr).floor(), isTrue);
          expect(t.height! >= (lh! * dpr).floor(), isTrue);
        } else {
          final double shown = <double>[
            if (lw != null) lw / iw,
            if (lh != null) lh / ih,
          ].reduce((a, b) => a < b ? a : b);
          expect(t.width! >= (iw * shown * dpr).floor(), isTrue);
        }
        out.writeln(
          '[thumbs]   ${site.name.padRight(26)} 4000x3000 '
          '${(full / 1048576).toStringAsFixed(1)} MB -> '
          '${t.width}x${t.height} ${(bytes / 1024).toStringAsFixed(0)} KB '
          '(${(full / bytes).toStringAsFixed(0)}x less)',
        );
      }
    }

    // One real decode, full and for the chip at dpr 2.625.
    final Uint8List png = img.encodePng(
      img.Image(width: iw, height: ih),
      level: 1,
    );
    Future<double> decodeMs(ui.TargetImageSize Function(int, int)? size) async {
      final List<double> ms = <double>[];
      for (int i = 0; i < 5; i++) {
        final Stopwatch w = Stopwatch()..start();
        final ui.ImmutableBuffer buf = await ui.ImmutableBuffer.fromUint8List(
          png,
        );
        final ui.Codec codec = await ui.instantiateImageCodecWithSize(
          buf,
          getTargetSize: size,
        );
        final ui.FrameInfo f = await codec.getNextFrame();
        f.image.dispose();
        codec.dispose();
        ms.add(w.elapsedMicroseconds / 1000.0);
      }
      ms.sort();
      return ms[ms.length ~/ 2];
    }

    final double fullMs = await decodeMs(null);
    final double chipMs = await decodeMs(
      (int w, int h) => DisplaySizeImage.targetSize(
        w,
        h,
        width: 128,
        height: 128,
        cover: true,
      ),
    );
    out.writeln(
      '[thumbs] real PNG decode 4000x3000: full ${fullMs.toStringAsFixed(1)} ms '
      '-> chip ${chipMs.toStringAsFixed(1)} ms (same file read; the saving is '
      'memory and upload, the codec still reads every pixel)',
    );
    // ignore: avoid_print
    print(out.toString().trimRight());
  });
}
