// lib/features/media/services/image_display_loader.dart
//
// Display copies of encrypted pictures (CHAT-236).
//
// A chat tile or a media grid tile is a few hundred pixels wide, but the
// stored picture is up to 1920 px. Before this file every tile got the full
// decrypted picture: on every app start it read (or downloaded and
// decrypted) the whole file and decoded all of it, and the media grid made
// its thumbnail with the pure-Dart `image` package (~150 ms per photo).
//
// Now a tile asks for the size it draws at ([ImageDisplaySize], in device
// pixels). It gets a JPEG/PNG whose short side is the first bucket of
// [ImageDiskCache.displaySides] at or above the need, so it stays sharp at
// the shown size times the device pixel ratio. The copy is made once with
// the engine's own decoder (scaled JPEG decode, off the UI isolate), kept on
// disk next to the full picture and in a memory LRU. The LRU returns the
// same Uint8List object every time, so Flutter's ImageCache (keyed by that
// object) has the decoded picture ready in the first frame of a rebuilt
// tile: no spinner, no decode.
//
// Order of lookups: memory copy, disk copy, full picture (memory, disk,
// network + decrypt) and then the shrink. A picture already small enough,
// an animated one, or one the engine cannot decode is shown in full, as
// before.
//
// Plaintext on disk follows the chat cache (CLAUDE.md, "Local Cache
// Architecture"); the file names are hashes of the bucket path, and the
// bucket path starts with the user id. Web has no disk: memory only.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'package:chuk_chat/features/media/services/image_disk_cache.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/core/data/lru_byte_cache.dart';

/// The size a picture is drawn at, in device pixels. Turns the picture's own
/// pixel size into the short side a display copy needs.
@immutable
abstract class ImageDisplaySize {
  const ImageDisplaySize();

  /// [BoxFit.cover] in a [width] x [height] box.
  const factory ImageDisplaySize.cover(double width, double height) =
      _CoverSize;

  /// [BoxFit.contain] in a [width] x [height] box.
  const factory ImageDisplaySize.contain(double width, double height) =
      _ContainSize;

  /// The chat's single picture: [maxWidth] wide, its own ratio held to
  /// [minAspect]..[maxAspect], no taller than [maxHeight], filled with
  /// [BoxFit.cover] (see `singleImageBox`).
  const factory ImageDisplaySize.natural({
    required double maxWidth,
    required double maxHeight,
    double minAspect,
    double maxAspect,
  }) = _NaturalSize;

  /// Short side the copy needs for a picture of [width] x [height] pixels.
  double shortSideFor(int width, int height);

  /// A short side that is enough for any picture, for when its pixel size
  /// is not known yet.
  double get upperBound;
}

class _CoverSize extends ImageDisplaySize {
  const _CoverSize(this.width, this.height);
  final double width;
  final double height;

  @override
  double shortSideFor(int w, int h) {
    final double scale = math.max(width / w, height / h);
    return math.min(w, h) * scale;
  }

  @override
  double get upperBound => math.max(width, height);
}

class _ContainSize extends ImageDisplaySize {
  const _ContainSize(this.width, this.height);
  final double width;
  final double height;

  @override
  double shortSideFor(int w, int h) {
    final double scale = math.min(width / w, height / h);
    return math.min(w, h) * scale;
  }

  @override
  double get upperBound => math.min(width, height);
}

class _NaturalSize extends ImageDisplaySize {
  const _NaturalSize({
    required this.maxWidth,
    required this.maxHeight,
    this.minAspect = 1 / 4,
    this.maxAspect = 4,
  });
  final double maxWidth;
  final double maxHeight;
  final double minAspect;
  final double maxAspect;

  @override
  double shortSideFor(int w, int h) {
    final double ratio = (w / h).clamp(minAspect, maxAspect);
    double boxW = maxWidth;
    double boxH = boxW / ratio;
    if (boxH > maxHeight) {
      boxH = maxHeight;
      boxW = boxH * ratio;
    }
    return _CoverSize(boxW, boxH).shortSideFor(w, h);
  }

  // Width-limited box: the drawn short side never passes the width, except
  // for a clamped extreme panorama; cover then needs up to maxWidth too.
  @override
  double get upperBound => maxWidth;
}

/// Loads pictures in the size they are drawn at. See the file comment.
abstract final class ImageDisplayLoader {
  /// Short side of the display copy kept encrypted in the bucket next to
  /// each picture (`<id>.thm`). One of [ImageDiskCache.displaySides]. It
  /// covers a media tile at any density and a chat picture up to about
  /// DPR 2.6; a larger need downloads the full picture as before.
  static const int remoteSide = 640;

  /// Display copies in memory, keyed `<side>|<path>`.
  static final LruByteCache _copies = LruByteCache(
    maxSizeBytes: 48 * 1024 * 1024,
  );

  /// Marks the byte objects this loader made or read as display copies.
  static final Expando<bool> _copyMark = Expando<bool>('displayCopy');

  /// Pixel size of the full picture, by path. Only numbers.
  static final Map<String, ({int width, int height})> _dims = {};
  static const int _dimsMax = 4096;

  /// Paths whose bucket has no display copy (older uploads), this session.
  static final Set<String> _remoteMissing = <String>{};

  static final Map<String, _PendingLoad> _pending = {};

  /// The bucket of [ImageDiskCache.displaySides] for [size] and a picture of
  /// [dims], or null when the full picture is the right one (it is no
  /// larger than the bucket, or no bucket is large enough).
  @visibleForTesting
  static int? bucketFor(
    ImageDisplaySize size,
    ({int width, int height})? dims,
  ) {
    final double need = dims == null
        ? size.upperBound
        : size.shortSideFor(dims.width, dims.height);
    int? bucket;
    for (final int side in ImageDiskCache.displaySides) {
      if (side >= need - 0.5) {
        bucket = side;
        break;
      }
    }
    if (bucket == null) return null;
    if (dims != null && bucket >= math.min(dims.width, dims.height)) {
      return null;
    }
    return bucket;
  }

  /// Whether [bytes] are a display copy (already near the drawn size) rather
  /// than the full picture. A widget decodes a full picture with a
  /// `cacheWidth`, a copy as it is.
  static bool isDisplayCopy(Uint8List bytes) => _copyMark[bytes] ?? false;

  static Uint8List _mark(Uint8List bytes) {
    _copyMark[bytes] = true;
    return bytes;
  }

  /// A copy in memory for [bucket] or any larger bucket.
  static Uint8List? _copyInMemory(String path, int bucket) {
    for (final int side in ImageDiskCache.displaySides) {
      if (side < bucket) continue;
      final Uint8List? hit = _copies.get('$side|$path');
      if (hit != null) return hit;
    }
    return null;
  }

  /// The bytes to draw [path] at [size] when they are in memory already, so
  /// a rebuilt tile shows the picture in its first frame. Null otherwise.
  static Uint8List? peek(String path, ImageDisplaySize size) {
    final dims = _dims[path];
    final int? bucket = bucketFor(size, dims);
    if (bucket == null) {
      return dims == null ? null : ImageStorageService.getCached(path);
    }
    return _copyInMemory(path, bucket);
  }

  /// The pixel size of the full picture of [path], when known in memory.
  static ({int width, int height})? dimsOf(String path) => _dims[path];

  /// The bytes to draw [path] at [size]: a display copy, or the full picture
  /// when that is the right size. Throws what
  /// [ImageStorageService.downloadAndDecryptImage] throws.
  static Future<Uint8List> load(
    String path,
    ImageDisplaySize size, {
    ValueChanged<Uint8List>? onPreview,
  }) {
    final Uint8List? ready = peek(path, size);
    if (ready != null) return SynchronousFuture<Uint8List>(ready);
    final String key = '${bucketFor(size, _dims[path])}|$path';
    _PendingLoad? pending = _pending[key];
    if (pending == null) {
      final _PendingLoad created = _PendingLoad();
      created.future = _load(path, size, created.deliver).whenComplete(() {
        if (identical(_pending[key], created)) _pending.remove(key);
      });
      _pending[key] = created;
      pending = created;
    }
    if (onPreview != null) pending.listen(onPreview);
    return pending.future;
  }

  static Future<Uint8List> _load(
    String path,
    ImageDisplaySize size,
    ValueChanged<Uint8List> preview,
  ) async {
    var dims = _dims[path];
    if (dims == null) {
      dims = await ImageDiskCache.readDims(path);
      if (dims != null) _rememberDims(path, dims);
    }
    int? wanted = bucketFor(size, dims);
    if (wanted != null) {
      final Uint8List? inMemory = _copyInMemory(path, wanted);
      if (inMemory != null) return inMemory;
      if (dims != null) {
        for (final int side in <int>[
          wanted,
          if (wanted < remoteSide) remoteSide,
        ]) {
          final Uint8List? onDisk = await ImageDiskCache.readSized(path, side);
          if (onDisk != null) {
            _copies.put('$side|$path', _mark(onDisk));
            return onDisk;
          }
        }
      }
    }

    final bool fullHere =
        ImageStorageService.getCached(path) != null ||
        await ImageDiskCache.hasFull(path);
    if (!fullHere) {
      // The full picture has to come over the network. A smaller copy goes
      // first: the bucket's display copy is a fraction of the bytes. When
      // it is enough it is the answer, otherwise the widget shows it until
      // the full picture is there.
      Uint8List? lower = _copyInMemory(path, 0);
      if (lower == null && dims != null) {
        lower = await ImageDiskCache.readSized(path, remoteSide);
        if (lower != null) _copies.put('$remoteSide|$path', _mark(lower));
      }
      if (lower == null) {
        lower = await _fetchRemoteCopy(path);
        if (lower != null) {
          dims = _dims[path];
          wanted = bucketFor(size, dims);
          if (wanted != null && wanted <= remoteSide) return lower;
        }
      }
      if (lower != null) preview(lower);
    }

    final Uint8List full = await ImageStorageService.downloadAndDecryptImage(
      path,
    );
    final _Shrunk? shrunk = await _shrink(
      full,
      (w, h) => bucketFor(size, (width: w, height: h)),
    );
    if (shrunk == null) return full; // not a picture the engine reads
    _storeDims(path, shrunk.width, shrunk.height);
    if (_remoteMissing.remove(path)) {
      ImageDiskCache.inBackground(publishRemoteCopy(path, full));
    }
    final Uint8List? copy = shrunk.bytes;
    final int? bucket = shrunk.bucket;
    if (copy == null || bucket == null) return full;
    _copies.put('$bucket|$path', _mark(copy));
    ImageDiskCache.inBackground(ImageDiskCache.writeSized(path, bucket, copy));
    return copy;
  }

  /// The bucket's display copy of [path]. Null when there is none (an
  /// upload from before CHAT-236) or the download failed; the full picture
  /// is then loaded and the copy published for the next time.
  static Future<Uint8List?> _fetchRemoteCopy(String path) async {
    if (ImageStorageService.displayCopyPathOf(path) == null) return null;
    if (_remoteMissing.contains(path)) return null;
    final Uint8List? plain = await ImageStorageService.downloadDisplayCopy(
      path,
    );
    final _RemoteCopy? copy = plain == null ? null : _RemoteCopy.parse(plain);
    if (copy == null) {
      _remoteMissing.add(path);
      return null;
    }
    _storeDims(path, copy.width, copy.height);
    _copies.put('$remoteSide|$path', _mark(copy.bytes));
    ImageDiskCache.inBackground(
      ImageDiskCache.writeSized(path, remoteSide, copy.bytes),
    );
    return copy.bytes;
  }

  /// Makes the bucket's display copy of [path] from the [full] picture and
  /// uploads it, encrypted. Called right after an upload, and once for an
  /// older picture that has none. Failures are ignored: the copy only saves
  /// download time.
  static Future<void> publishRemoteCopy(String path, Uint8List full) async {
    if (ImageStorageService.displayCopyPathOf(path) == null) return;
    await _publishGate.run(() async {
      try {
        final _Shrunk? shrunk = await _shrink(
          full,
          (w, h) => math.min(w, h) > remoteSide ? remoteSide : null,
        );
        if (shrunk == null) return;
        _storeDims(path, shrunk.width, shrunk.height);
        final Uint8List? copy = shrunk.bytes;
        if (copy == null) return; // small picture: the full one is the copy
        _copies.put('$remoteSide|$path', _mark(copy));
        ImageDiskCache.inBackground(
          ImageDiskCache.writeSized(path, remoteSide, copy),
        );
        await ImageStorageService.uploadDisplayCopy(
          path,
          _RemoteCopy(shrunk.width, shrunk.height, copy).encode(),
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint(
            '[ImageDisplayLoader] copy not published: '
            '${e.runtimeType}',
          );
        }
      }
    });
  }

  static final _Gate _publishGate = _Gate(2);

  static void _storeDims(String path, int width, int height) {
    if (_dims[path] == (width: width, height: height)) return;
    _rememberDims(path, (width: width, height: height));
    ImageDiskCache.inBackground(ImageDiskCache.writeDims(path, width, height));
  }

  static void _rememberDims(String path, ({int width, int height}) dims) {
    _dims.remove(path);
    if (_dims.length >= _dimsMax) _dims.remove(_dims.keys.first);
    _dims[path] = dims;
  }

  /// Drops what is held in memory for [path] (the picture was deleted).
  static void forget(String path) {
    _dims.remove(path);
    _remoteMissing.remove(path);
    for (final int side in ImageDiskCache.displaySides) {
      _copies.remove('$side|$path');
    }
  }

  /// Drops everything held in memory (sign-out).
  static void clear() {
    _copies.clear();
    _dims.clear();
    _pending.clear();
    _remoteMissing.clear();
  }

  /// Reads the pixel size of [full] from its header and, when [sideFor]
  /// names a short side for that size, decodes it straight at that size
  /// with the engine and encodes the copy (JPEG, PNG when it has
  /// transparency). Null when the engine cannot read [full].
  static Future<_Shrunk?> _shrink(
    Uint8List full,
    int? Function(int width, int height) sideFor,
  ) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(full);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final int width = descriptor.width;
      final int height = descriptor.height;
      final int? side = sideFor(width, height);
      if (side == null) return _Shrunk(width, height, null, null);
      final double scale = side / math.min(width, height);
      final int targetW = math.max(1, (width * scale).round());
      final int targetH = math.max(1, (height * scale).round());
      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      // An animated picture keeps its animation: shown in full.
      if (codec.frameCount > 1) return _Shrunk(width, height, null, null);
      final ui.FrameInfo frame = await codec.getNextFrame();
      final ui.Image image = frame.image;
      try {
        final ByteData? rgba = await image.toByteData();
        if (rgba == null) return _Shrunk(width, height, null, null);
        final Uint8List encoded = await compute(
          _encodeCopy,
          _EncodeJob(
            rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
            image.width,
            image.height,
          ),
        );
        return _Shrunk(width, height, encoded, side);
      } finally {
        image.dispose();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[ImageDisplayLoader] no display copy: ${e.runtimeType}');
      }
      return null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// Test seam: the plaintext of a bucket display copy for [full], as an
  /// upload publishes it. Null for a picture no larger than [remoteSide].
  @visibleForTesting
  static Future<Uint8List?> remoteCopyPlaintextFor(Uint8List full) async {
    final _Shrunk? shrunk = await _shrink(
      full,
      (w, h) => math.min(w, h) > remoteSide ? remoteSide : null,
    );
    final Uint8List? copy = shrunk?.bytes;
    if (shrunk == null || copy == null) return null;
    return _RemoteCopy(shrunk.width, shrunk.height, copy).encode();
  }

  /// Test seam: encodes RGBA pixels as the copies are encoded, here.
  @visibleForTesting
  static Uint8List encodeCopyForTest(Uint8List rgba, int width, int height) =>
      _encodeCopy(_EncodeJob(rgba, width, height));
}

/// The plaintext of a bucket display copy: `CCP1`, the full picture's width
/// and height (big-endian u32 each), then the encoded copy. The full size
/// lets a reader pick the right copy without the full picture.
class _RemoteCopy {
  const _RemoteCopy(this.width, this.height, this.bytes);
  final int width;
  final int height;
  final Uint8List bytes;

  static const List<int> _magic = <int>[0x43, 0x43, 0x50, 0x31]; // CCP1

  Uint8List encode() {
    final Uint8List out = Uint8List(12 + bytes.length);
    out.setRange(0, 4, _magic);
    ByteData.sublistView(out)
      ..setUint32(4, width)
      ..setUint32(8, height);
    out.setRange(12, out.length, bytes);
    return out;
  }

  static _RemoteCopy? parse(Uint8List plain) {
    if (plain.length <= 12) return null;
    for (int i = 0; i < 4; i++) {
      if (plain[i] != _magic[i]) return null;
    }
    final ByteData data = ByteData.sublistView(plain);
    final int width = data.getUint32(4);
    final int height = data.getUint32(8);
    if (width <= 0 || height <= 0) return null;
    return _RemoteCopy(width, height, Uint8List.sublistView(plain, 12));
  }
}

/// One load in flight, shared by every widget that asks for the same copy.
class _PendingLoad {
  late final Future<Uint8List> future;
  Uint8List? _preview;
  final List<ValueChanged<Uint8List>> _listeners = <ValueChanged<Uint8List>>[];

  void deliver(Uint8List bytes) {
    _preview = bytes;
    for (final ValueChanged<Uint8List> listener in List.of(_listeners)) {
      listener(bytes);
    }
  }

  void listen(ValueChanged<Uint8List> listener) {
    _listeners.add(listener);
    final Uint8List? preview = _preview;
    if (preview != null) listener(preview);
  }
}

/// At most [max] tasks at once; the rest wait their turn.
class _Gate {
  _Gate(this.max);
  final int max;
  int _running = 0;
  final List<Completer<void>> _waiting = <Completer<void>>[];

  Future<void> run(Future<void> Function() task) async {
    if (_running >= max) {
      final Completer<void> turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _running++;
    try {
      await task();
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }
}

class _Shrunk {
  const _Shrunk(this.width, this.height, this.bytes, this.bucket);

  /// Pixel size of the full picture.
  final int width;
  final int height;

  /// The display copy, or null when the full picture is shown.
  final Uint8List? bytes;
  final int? bucket;
}

class _EncodeJob {
  const _EncodeJob(this.rgba, this.width, this.height);
  final Uint8List rgba;
  final int width;
  final int height;
}

/// JPEG (quality 90) for opaque pixels, PNG when any pixel is transparent:
/// JPEG has no alpha, a transparent logo would turn black.
Uint8List _encodeCopy(_EncodeJob job) {
  final img.Image image = img.Image.fromBytes(
    width: job.width,
    height: job.height,
    bytes: job.rgba.buffer,
    bytesOffset: job.rgba.offsetInBytes,
    numChannels: 4,
  );
  bool opaque = true;
  final Uint8List px = job.rgba;
  for (int i = 3; i < px.length; i += 4) {
    if (px[i] != 255) {
      opaque = false;
      break;
    }
  }
  if (!opaque) return img.encodePng(image, level: 6);
  return img.encodeJpg(image, quality: 90);
}
