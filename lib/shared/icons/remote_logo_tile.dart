// lib/shared/icons/remote_logo_tile.dart
//
// A logo from the network (a provider, a model) in one rounded tile.
//
// The logo files come from everywhere: black glyphs on nothing, white glyphs
// on nothing, app icons with their own background, wide marks with a wide
// margin. Drawn as they are, a black one is invisible on a dark page and no
// two have the same size. Here every logo sits in a tile of one size. The
// tile reads the picture once: an app icon fills it, a bare mark is trimmed
// to its ink, scaled to one size and put on the light or the dark fill,
// whichever it can be read on.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:chuk_chat/shared/icons/icon_map.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// The fill under a dark or coloured mark.
const Color kLogoTileLight = Color(0xFFF1F2F4);

/// The fill under a mark that is almost white.
const Color kLogoTileDark = Color(0xFF202124);

/// The longest side of a bare mark, as a share of the tile.
const double _kMarkShare = 0.68;

/// The side the logo is decoded at. Enough for a 42 px tile at 3x.
const int _kDecodeSize = 128;

/// What the tile needs to know about the pixels of a logo.
@immutable
class LogoReading {
  const LogoReading({
    required this.ink,
    required this.ownBackground,
    required this.light,
  });

  /// The box around everything that is not transparent, in pixels.
  final Rect ink;

  /// The picture covers its square: an app icon with its own background.
  final bool ownBackground;

  /// The mark is almost white, so it needs the dark fill.
  final bool light;
}

/// Reads straight RGBA [pixels] of a [width] x [height] picture. Null when
/// nothing in it is visible.
LogoReading? readLogo(Uint8List pixels, int width, int height) {
  int left = width, top = height, right = -1, bottom = -1;
  int solid = 0;
  double weight = 0, luminance = 0;
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final int i = (y * width + x) * 4;
      final int a = pixels[i + 3];
      if (a < 24) continue;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
      if (a > 200) solid++;
      weight += a;
      luminance +=
          a *
          (0.299 * pixels[i] + 0.587 * pixels[i + 1] + 0.114 * pixels[i + 2]) /
          255;
    }
  }
  if (right < left || weight == 0) return null;
  final Rect ink = Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    right + 1,
    bottom + 1,
  );
  final double aspect = ink.width / ink.height;
  return LogoReading(
    ink: ink,
    ownBackground:
        aspect > 0.9 && aspect < 1.1 && solid / (ink.width * ink.height) > 0.9,
    light: luminance / weight > 0.72,
  );
}

class _Logo {
  const _Logo(this.image, this.reading);

  final ui.Image image;
  final LogoReading reading;
}

class RemoteLogoTile extends StatefulWidget {
  const RemoteLogoTile({
    super.key,
    required this.url,
    required this.fallbackIcon,
    this.size = 24,
  });

  final String? url;

  /// The glyph while there is no logo.
  final IconData fallbackIcon;
  final double size;

  /// Replaces the network, for tests: the bytes of the logo at a URL.
  @visibleForTesting
  static Future<Uint8List> Function(String url)? debugLoadBytes;

  @visibleForTesting
  static void debugClearCache() {
    _RemoteLogoTileState._ready.clear();
    _RemoteLogoTileState._loading.clear();
  }

  @override
  State<RemoteLogoTile> createState() => _RemoteLogoTileState();
}

class _RemoteLogoTileState extends State<RemoteLogoTile> {
  /// A catalogue has about a hundred logos of at most 64 KB each. They stay
  /// for the life of the app, so a list never flashes its fallback glyphs.
  static final Map<String, _Logo> _ready = <String, _Logo>{};
  static final Map<String, Future<_Logo?>> _loading =
      <String, Future<_Logo?>>{};

  _Logo? _logo;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(RemoteLogoTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _resolve();
  }

  void _resolve() {
    final String? url = widget.url;
    _logo = url == null ? null : _ready[url];
    if (url == null || url.isEmpty || _logo != null) return;
    unawaited(
      _loading.putIfAbsent(url, () => _load(url)).then((_Logo? logo) {
        // A failed load is tried again when the tile is built the next time.
        unawaited(_loading.remove(url));
        if (logo == null) return;
        _ready[url] = logo;
        if (mounted && widget.url == url) setState(() => _logo = logo);
      }),
    );
  }

  static Future<_Logo?> _load(String url) async {
    try {
      final ui.Image image = Uri.parse(url).path.toLowerCase().endsWith('.svg')
          ? await _svg(url)
          : await _raster(url);
      final ByteData? data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) return null;
      final LogoReading? reading = readLogo(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        image.width,
        image.height,
      );
      return reading == null ? null : _Logo(image, reading);
    } catch (error) {
      if (kDebugMode) debugPrint('Logo not loaded from $url: $error');
      return null;
    }
  }

  static Future<ui.Image> _raster(String url) async {
    final Future<Uint8List> Function(String)? bytes =
        RemoteLogoTile.debugLoadBytes;
    final ImageProvider source = ResizeImage(
      bytes == null ? NetworkImage(url) : MemoryImage(await bytes(url)),
      width: _kDecodeSize,
      height: _kDecodeSize,
      policy: ResizeImagePolicy.fit,
    );
    final Completer<ui.Image> done = Completer<ui.Image>();
    final ImageStream stream = source.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        if (!done.isCompleted) done.complete(info.image.clone());
        info.dispose();
        stream.removeListener(listener);
      },
      onError: (Object error, StackTrace? stack) {
        if (!done.isCompleted) done.completeError(error, stack);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    return done.future;
  }

  static Future<ui.Image> _svg(String url) async {
    final Future<Uint8List> Function(String)? bytes =
        RemoteLogoTile.debugLoadBytes;
    final PictureInfo info = await vg.loadPicture(
      bytes == null ? SvgNetworkLoader(url) : SvgBytesLoader(await bytes(url)),
      null,
    );
    final double scale =
        _kDecodeSize / math.max(info.size.width, info.size.height);
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..scale(scale)
      ..drawPicture(info.picture);
    final ui.Picture scaled = recorder.endRecording();
    final ui.Image image = await scaled.toImage(
      math.max(1, (info.size.width * scale).round()),
      math.max(1, (info.size.height * scale).round()),
    );
    scaled.dispose();
    info.picture.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final MaterialYouTokens m3 = Theme.of(context).m3;
    final double size = widget.size;
    final _Logo? logo = _logo;
    final BorderRadius corner = BorderRadius.circular(size * 0.3);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: logo == null
            ? m3.surfaceContainerHighest
            : logo.reading.light && !logo.reading.ownBackground
            ? kLogoTileDark
            : kLogoTileLight,
        borderRadius: corner,
      ),
      // The hairline keeps a black tile visible on a dark page and a white
      // one on a light page.
      foregroundDecoration: BoxDecoration(
        borderRadius: corner,
        border: Border.all(color: m3.outlineVariant, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: logo == null
          ? AppIcon(
              widget.fallbackIcon,
              size: size * 0.62,
              color: m3.onSurfaceVariant,
            )
          : CustomPaint(size: Size.square(size), painter: _LogoPainter(logo)),
    );
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.logo);

  final _Logo logo;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect ink = logo.reading.ink;
    final double side = logo.reading.ownBackground
        ? size.width
        : size.width * _kMarkShare;
    final double scale = side / math.max(ink.width, ink.height);
    canvas.drawImageRect(
      logo.image,
      ink,
      Rect.fromCenter(
        center: size.center(Offset.zero),
        width: ink.width * scale,
        height: ink.height * scale,
      ),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => oldDelegate.logo != logo;
}
