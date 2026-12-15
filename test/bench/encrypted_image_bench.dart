// Benchmark: showing pictures that live encrypted in the storage bucket
// (CHAT-236).
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/encrypted_image_bench.dart
//
// What it times, per case, as the median of several runs:
// - "before": a faithful copy of the pipeline at the commit before CHAT-236
//   (ImageStorageService.downloadAndDecryptImage with a UTF-8 isolate hop
//   and `cryptography`'s AesGcm; the media manager's `_loadTileBytes` with
//   the `image` package thumbnail; widgets drawing the full picture with
//   `cacheWidth`).
// - "after": the real code of this commit (ImageDisplayLoader and
//   ImageStorageService), with two test seams: the bucket download and the
//   key lookup (no Supabase user in a test).
// "Visible" means Flutter's ImageCache delivered the decoded frame for the
// provider a widget builds (Image.memory -> ResizeImage(MemoryImage)), the
// same thing a frame then paints.
//
// The network is SIMULATED: each request waits a round trip, then its bytes
// go over one shared link (requests in parallel share the bandwidth). The
// values are below (`_rttMs`, `_bytesPerSecond`).
//
// `flutter test` runs Dart in JIT mode. The pure-Dart parts (AES-GCM, JSON,
// base64, the `image` package) run faster in a release (AOT) build; the
// component section prints both where it matters (AOT numbers come from
// `_scratch/chat236/probe*.dart` compiled with `dart compile exe`).
@Timeout(Duration(minutes: 30))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/media/services/image_disk_cache.dart';
import 'package:chuk_chat/features/media/services/image_display_loader.dart';
import 'package:chuk_chat/features/media/services/image_storage_service.dart';
import 'package:chuk_chat/core/encryption/aes_gcm_fast.dart';
import 'package:chuk_chat/core/platform/io_helper.dart' as ioh;
import 'package:chuk_chat/core/data/lru_byte_cache.dart';
import 'package:chuk_chat/features/media/widgets/encrypted_image_widget.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

// --- Simulated network -----------------------------------------------------

const int _rttMs = 60;
const double _bytesPerSecond = 5 * 1000 * 1000; // 40 Mbit/s

class _SimLink {
  DateTime _freeAt = DateTime.fromMillisecondsSinceEpoch(0);
  int requests = 0;
  int bytes = 0;

  Future<Uint8List> fetch(Uint8List payload) async {
    requests++;
    bytes += payload.length;
    await Future<void>.delayed(const Duration(milliseconds: _rttMs));
    final DateTime now = DateTime.now();
    final DateTime start = now.isAfter(_freeAt) ? now : _freeAt;
    final Duration transfer = Duration(
      microseconds: (payload.length / _bytesPerSecond * 1e6).round(),
    );
    _freeAt = start.add(transfer);
    final Duration wait = _freeAt.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    return Uint8List.fromList(payload); // the client gets its own copy
  }
}

// --- Test pictures ---------------------------------------------------------

/// A photo-like JPEG: smooth gradients plus sensor-like noise, so it
/// compresses like a real photo (~1.7 MB at 1920x1440, quality 85: what the
/// upload's compressor produces for a camera picture).
Uint8List _photo(int w, int h, int seed) {
  final Random r = Random(seed);
  final img.Image im = img.Image(width: w, height: h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int n = r.nextInt(40);
      im.setPixelRgb(
        x,
        y,
        (x * 255 ~/ w + n) & 255,
        (y * 255 ~/ h + n) & 255,
        ((x + y) * 127 ~/ (w + h) + n) & 255,
      );
    }
  }
  return img.encodeJpg(im, quality: 85);
}

final List<int> _key = List<int>.generate(32, (i) => (i * 7 + 3) & 255);

/// The bucket object exactly as `EncryptionService.encryptBytes` +
/// `_encryptAndUpload` write it: UTF-8 bytes of the JSON envelope.
Future<Uint8List> _seal(Uint8List clear) async {
  final SecretBox box = await AesGcm.with256bits().encrypt(
    clear,
    secretKey: SecretKey(_key),
    nonce: List<int>.generate(12, (i) => i * 11 & 255),
  );
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode(<String, dynamic>{
        'v': '1',
        'kv': 1,
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      }),
    ),
  );
}

// --- The "before" pipeline (copy of the code before CHAT-236) --------------

String _beforeUtf8(Uint8List bytes) => utf8.decode(bytes);

class _BeforeDecrypt {
  const _BeforeDecrypt(this.encrypted, this.keyBytes);
  final String encrypted;
  final List<int> keyBytes;
}

// encryption_service.dart `_decryptBytesInBackground` before CHAT-236.
Future<Uint8List> _beforeDecryptInBackground(_BeforeDecrypt params) async {
  final cipher = AesGcm.with256bits();
  final secretKey = SecretKey(params.keyBytes);
  final Map<String, dynamic> payload = jsonDecode(params.encrypted);
  if (payload['v'] != '1') throw StateError('version');
  final nonce = base64Decode(payload['nonce'] as String);
  final cipherText = base64Decode(payload['ciphertext'] as String);
  final mac = Mac(base64Decode(payload['mac'] as String));
  final secretBox = SecretBox(cipherText, nonce: nonce, mac: mac);
  final cleartextBytes = await cipher.decrypt(secretBox, secretKey: secretKey);
  return Uint8List.fromList(cleartextBytes);
}

class _Before {
  _Before(this.link, this.objects);
  final _SimLink link;
  final Map<String, Uint8List> objects;
  final LruByteCache memory = LruByteCache(maxSizeBytes: 50 * 1024 * 1024);
  final Map<String, Future<Uint8List>> pending = {};

  // image_storage_service.dart downloadAndDecryptImage before CHAT-236.
  Future<Uint8List> downloadAndDecrypt(String path) async {
    final Uint8List? hit = memory.get(path);
    if (hit != null) return hit;
    final Future<Uint8List>? running = pending[path];
    if (running != null) return running;
    final Future<Uint8List> f = _internal(path);
    pending[path] = f;
    try {
      return await f;
    } finally {
      pending.remove(path);
    }
  }

  Future<Uint8List> _internal(String path) async {
    final Uint8List? onDisk = await ImageDiskCache.read(path);
    if (onDisk != null) {
      memory.put(path, onDisk);
      return onDisk;
    }
    final Uint8List raw = await link.fetch(objects[path]!);
    final String json = await compute(_beforeUtf8, raw);
    final Uint8List clear = await compute(
      _beforeDecryptInBackground,
      _BeforeDecrypt(json, _key),
    );
    memory.put(path, clear);
    unawaited(ImageDiskCache.write(path, clear));
    return clear;
  }

  // media_manager_page.dart `_loadTileBytes` before CHAT-236.
  Future<Uint8List> galleryTile(String path) async {
    final Uint8List? cached = await ImageDiskCache.readThumb(path);
    if (cached != null) return cached;
    final Uint8List full = await downloadAndDecrypt(path);
    Uint8List? thumb;
    try {
      thumb = await ImageDiskCache.makeThumbnail(full);
    } catch (_) {
      thumb = null;
    }
    if (thumb == null) return full;
    unawaited(ImageDiskCache.writeThumb(path, thumb));
    return thumb;
  }
}

/// encrypted_image_widget.dart before CHAT-236, reduced to its load path:
/// a spinner, then `downloadAndDecryptImage` and a setState, then
/// Image.memory of the full picture (no cache size when the box is not
/// given, as in the media grid of mobile_media_page.dart).
class _BeforeEncryptedImage extends StatefulWidget {
  const _BeforeEncryptedImage(this.before, this.path);
  final _Before before;
  final String path;

  @override
  State<_BeforeEncryptedImage> createState() => _BeforeEncryptedImageState();
}

class _BeforeEncryptedImageState extends State<_BeforeEncryptedImage> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final Uint8List bytes = await widget.before.downloadAndDecrypt(widget.path);
    if (mounted) setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _bytes;
    if (bytes == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return Image.memory(bytes, fit: BoxFit.cover);
  }
}

// --- Display: what Image.memory(bytes, cacheWidth: w) resolves -----------

/// Resolves the provider `Image.memory(bytes, cacheWidth: w)` builds through
/// Flutter's ImageCache and returns when the decoded frame is there. Also
/// returns whether it was already decoded (a synchronous cache hit).
Future<bool> _show(Uint8List bytes, {int? cacheWidth}) {
  final ImageProvider provider = ResizeImage.resizeIfNeeded(
    cacheWidth,
    null,
    MemoryImage(bytes),
  );
  final ImageStream stream = provider.resolve(ImageConfiguration.empty);
  final Completer<bool> done = Completer<bool>();
  bool sync = true;
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool synchronousCall) {
      stream.removeListener(listener);
      info.dispose();
      if (!done.isCompleted) done.complete(sync && synchronousCall);
    },
    onError: (Object e, StackTrace? s) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.completeError(e, s);
    },
  );
  stream.addListener(listener);
  sync = false;
  return done.future;
}

// --- Measuring -------------------------------------------------------------

double _median(List<double> xs) {
  final List<double> s = List<double>.of(xs)..sort();
  final int n = s.length;
  return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
}

/// Longest gap of a 1 ms heartbeat on the main (UI) isolate while [body]
/// runs: the worst frame stall the work causes.
Future<({double wallMs, double stallMs})> _timed(
  Future<void> Function() body,
) async {
  final Stopwatch beat = Stopwatch()..start();
  int last = 0;
  int worst = 0;
  final Timer timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final int now = beat.elapsedMicroseconds;
    worst = max(worst, now - last);
    last = now;
  });
  final Stopwatch sw = Stopwatch()..start();
  await body();
  sw.stop();
  timer.cancel();
  worst = max(worst, beat.elapsedMicroseconds - last);
  return (wallMs: sw.elapsedMicroseconds / 1000, stallMs: worst / 1000);
}

final List<String> _rows = <String>[];

void _row(
  String name,
  List<double> before,
  List<double> after,
  List<double> beforeStall,
  List<double> afterStall,
) {
  final double b = _median(before);
  final double a = _median(after);
  final String line =
      '${name.padRight(44)} before ${b.toStringAsFixed(1).padLeft(8)} ms'
      '   after ${a.toStringAsFixed(2).padLeft(8)} ms'
      '   x${(b / a).toStringAsFixed(1).padLeft(6)}'
      '   | UI stall ${_median(beforeStall).toStringAsFixed(1)}'
      ' -> ${_median(afterStall).toStringAsFixed(1)} ms';
  _rows.add(line);
  // ignore: avoid_print
  print(line);
}

// --- Setup -----------------------------------------------------------------

late Directory _cacheDir;
late _SimLink _link;
final Map<String, Uint8List> _objects = <String, Uint8List>{};

Future<void> _resetDisk() async {
  // Let unawaited cache writes of the last run land first.
  await Future<void>.delayed(const Duration(milliseconds: 300));
  ImageDiskCache.debugReset();
  if (_cacheDir.existsSync()) _cacheDir.deleteSync(recursive: true);
  _cacheDir.createSync(recursive: true);
  ImageDiskCache.debugRootOverride = ioh.Directory(_cacheDir.path);
}

void _resetMemory() {
  ImageStorageService.clearCache();
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String user = '0a1b2c3d-0000-4000-8000-0000000000aa';
  late Uint8List photoClear;
  late Uint8List photoSealed;
  late Uint8List copySealed;

  setUpAll(() async {
    _cacheDir = Directory(
      '${Directory.current.path}/_scratch/chat236/bench_cache',
    );
    photoClear = _photo(1920, 1440, 1);
    photoSealed = await _seal(photoClear);
    // The display copy an upload of this commit publishes next to it.
    copySealed = await EncryptionService.encryptBytesCompactWithKey(
      (await ImageDisplayLoader.remoteCopyPlaintextFor(photoClear))!,
      _key,
      1,
    );
    // ignore: avoid_print
    print(
      'photo: 1920x1440 JPEG ${photoClear.length} B, '
      'bucket object ${photoSealed.length} B; '
      'network: RTT $_rttMs ms, ${_bytesPerSecond / 1e6} MB/s shared',
    );
    _link = _SimLink();
    ImageStorageService.downloadOverride = (String path) async {
      final Uint8List? object = _objects[path];
      if (object == null) {
        // A missing object still costs the round trip of the 404.
        await Future<void>.delayed(const Duration(milliseconds: _rttMs));
        throw Exception('Object not found (404)');
      }
      return _link.fetch(object);
    };
    ImageStorageService.decryptOverride = (Uint8List raw) =>
        EncryptionService.decryptStoredBytesWithKey(raw, _key);
  });

  tearDownAll(() {
    ImageStorageService.downloadOverride = null;
    ImageStorageService.decryptOverride = null;
    ImageDiskCache.debugRootOverride = null;
    if (_cacheDir.existsSync()) _cacheDir.deleteSync(recursive: true);
    // ignore: avoid_print
    print('\n==== CHAT-236 summary (medians) ====\n${_rows.join('\n')}');
  });

  int seq = 0;
  String freshPath() => '$user/${seq++}.enc';
  List<String> freshPaths(int n, {bool withCopy = true}) {
    final List<String> out = <String>[for (int i = 0; i < n; i++) freshPath()];
    for (final String p in out) {
      _objects[p] = photoSealed;
      if (withCopy) {
        _objects[ImageStorageService.displayCopyPathOf(p)!] = copySealed;
      }
    }
    return out;
  }

  // Draw sizes, device pixels. Chat: the single picture of a message,
  // maxWidth 300 logical, maxHeight 1.9x (images.dart), DPR 2.625 (a
  // typical phone; the Pixel 7 Pro is 3.5, desktop 1-1.25). The media
  // manager tile: 420 px cover (media_manager_page.dart).
  const double dpr = 2.625;
  const double chatW = 300 * dpr;
  const ImageDisplaySize chatSize = ImageDisplaySize.natural(
    maxWidth: chatW,
    maxHeight: chatW * 1.9,
  );
  const ImageDisplaySize tileSize = ImageDisplaySize.cover(420, 420);
  const int runs = 7;

  group('components (one 1920x1440 photo)', () {
    test('component costs', () async {
      final Uint8List raw = photoSealed;
      final List<double> net = [], hop = [], oldDec = [], newDec = [];
      final List<double> keyMs = [], fullDec = [], scaledDec = [];
      final List<double> copyDec = [], oldThumb = [], newThumb = [];
      final List<double> diskFull = [], diskCopy = [], diskWrite = [];
      final List<double> warmProvider = [];
      await _resetDisk();
      final Uint8List copy = await ImageDisplayLoader.load(
        (freshPaths(1)).single,
        tileSize,
      );
      for (int i = 0; i < runs; i++) {
        Stopwatch sw = Stopwatch()..start();
        await _SimLink().fetch(raw);
        net.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        await compute((int x) => x, 1);
        hop.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        await SecretKey(_key).extractBytes();
        keyMs.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        final String json = utf8.decode(raw);
        await _beforeDecryptInBackground(_BeforeDecrypt(json, _key));
        oldDec.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        AesGcmFast.openEnvelope(raw, _key);
        newDec.add(sw.elapsedMicroseconds / 1000);

        PaintingBinding.instance.imageCache.clear();
        sw = Stopwatch()..start();
        await _show(photoClear);
        fullDec.add(sw.elapsedMicroseconds / 1000);

        PaintingBinding.instance.imageCache.clear();
        sw = Stopwatch()..start();
        await _show(photoClear, cacheWidth: 420);
        scaledDec.add(sw.elapsedMicroseconds / 1000);

        PaintingBinding.instance.imageCache.clear();
        sw = Stopwatch()..start();
        await _show(copy);
        copyDec.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        await _show(copy); // decoded already: ImageCache hit
        warmProvider.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        await ImageDiskCache.makeThumbnail(photoClear);
        oldThumb.add(sw.elapsedMicroseconds / 1000);

        ImageStorageService.clearCache();
        await ImageDiskCache.write('$user/c$i.enc', photoClear);
        final String p = '$user/c$i.enc';
        _objects[p] = raw;
        sw = Stopwatch()..start();
        await ImageDisplayLoader.load(p, tileSize); // shrink from memory
        newThumb.add(sw.elapsedMicroseconds / 1000);

        sw = Stopwatch()..start();
        await ImageDiskCache.read(p);
        diskFull.add(sw.elapsedMicroseconds / 1000);
        sw = Stopwatch()..start();
        await ImageDiskCache.readSized(p, 480);
        diskCopy.add(sw.elapsedMicroseconds / 1000);
        sw = Stopwatch()..start();
        await ImageDiskCache.write('$user/w$i.enc', photoClear);
        diskWrite.add(sw.elapsedMicroseconds / 1000);
      }
      String m(List<double> xs) => '${_median(xs).toStringAsFixed(2)} ms';
      final List<String> lines = <String>[
        'network fetch (simulated, 1 request)   ${m(net)}',
        'isolate hop (compute, empty)           ${m(hop)}',
        'key lookup (SecretKey.extractBytes)    ${m(keyMs)}',
        'open envelope, before (utf8+json+b64+cryptography AesGcm) ${m(oldDec)}',
        'open envelope, after (byte scan + table AES-GCM)          ${m(newDec)}',
        'engine decode, full 1920x1440          ${m(fullDec)}',
        'engine decode, full at cacheWidth 420  ${m(scaledDec)}',
        'engine decode, display copy (${copy.length} B) ${m(copyDec)}',
        'ImageCache hit (decoded already)       ${m(warmProvider)}',
        'thumbnail, before (image pkg, isolate) ${m(oldThumb)}',
        'display copy, after (engine + JPEG)    ${m(newThumb)}',
        'disk read full picture                 ${m(diskFull)}',
        'disk read display copy                 ${m(diskCopy)}',
        'disk write full picture                ${m(diskWrite)}',
      ];
      for (final String l in lines) {
        _rows.add('  component: $l');
        // ignore: avoid_print
        print(l);
      }
    });
  });

  group('one picture', () {
    test('chat picture: cold (download + decrypt + decode)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      for (int i = 0; i < runs; i++) {
        await _resetDisk();
        _resetMemory();
        final String p1 = freshPaths(1).single;
        final _Before before = _Before(_link, _objects);
        final r1 = await _timed(() async {
          final Uint8List bytes = await before.downloadAndDecrypt(p1);
          await _show(bytes, cacheWidth: (300 * 2).toInt());
        });
        b.add(r1.wallMs);
        bs.add(r1.stallMs);

        await _resetDisk();
        _resetMemory();
        final String p2 = freshPaths(1).single;
        final r2 = await _timed(() async {
          final Uint8List bytes = await ImageDisplayLoader.load(p2, chatSize);
          await _show(bytes);
        });
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('chat picture, cold', b, a, bs, as_);
    });

    test('chat picture: cold, upload from before CHAT-236', () async {
      // No display copy in the bucket: the full picture is downloaded, and
      // the copy is published for the next device (needs a signed-in user;
      // skipped here).
      final List<double> b = [], a = [], bs = [], as_ = [];
      for (int i = 0; i < runs; i++) {
        await _resetDisk();
        _resetMemory();
        final String p1 = freshPaths(1, withCopy: false).single;
        final _Before before = _Before(_link, _objects);
        final r1 = await _timed(() async {
          final Uint8List bytes = await before.downloadAndDecrypt(p1);
          await _show(bytes, cacheWidth: 600);
        });
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        await _resetDisk();
        _resetMemory();
        final String p2 = freshPaths(1, withCopy: false).single;
        final r2 = await _timed(() async {
          final Uint8List bytes = await ImageDisplayLoader.load(p2, chatSize);
          await _show(bytes);
        });
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('chat picture, cold, old upload (no copy)', b, a, bs, as_);
    });

    test('chat picture: app restart (on disk, not in memory)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      await _resetDisk();
      final String p = freshPaths(1).single;
      // Fill the disk the way each version does on first view.
      final _Before warmup = _Before(_link, _objects);
      await warmup.downloadAndDecrypt(p);
      await ImageDisplayLoader.load(p, chatSize);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      for (int i = 0; i < runs; i++) {
        _resetMemory();
        final _Before before = _Before(_link, _objects);
        final r1 = await _timed(() async {
          final Uint8List bytes = await before.downloadAndDecrypt(p);
          await _show(bytes, cacheWidth: 600);
        });
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        _resetMemory();
        final r2 = await _timed(() async {
          final Uint8List bytes = await ImageDisplayLoader.load(p, chatSize);
          await _show(bytes);
        });
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('chat picture, app restart (disk)', b, a, bs, as_);
    });

    test('chat picture: scrolled back (in memory)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      await _resetDisk();
      final String p = freshPaths(1).single;
      final _Before before = _Before(_link, _objects);
      await before.downloadAndDecrypt(p);
      await ImageDisplayLoader.load(p, chatSize);
      for (int i = 0; i < runs; i++) {
        // The decoded frame left Flutter's ImageCache (a long scroll), the
        // bytes are still in the service's memory LRU.
        PaintingBinding.instance.imageCache.clear();
        final r1 = await _timed(() async {
          final Uint8List bytes = await before.downloadAndDecrypt(p);
          await _show(bytes, cacheWidth: 600);
        });
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        PaintingBinding.instance.imageCache.clear();
        final r2 = await _timed(() async {
          final Uint8List bytes = await ImageDisplayLoader.load(p, chatSize);
          await _show(bytes);
        });
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('chat picture, scrolled back (memory)', b, a, bs, as_);
    });
  });

  group('grids', () {
    Future<void> grid(
      List<String> paths,
      Future<Uint8List> Function(String) load, {
      int? cacheWidth,
      int parallel = 6,
    }) async {
      // The media manager's gate: at most 6 loads in flight.
      int next = 0;
      Future<void> worker() async {
        while (next < paths.length) {
          final String p = paths[next++];
          final Uint8List bytes = await load(p);
          await _show(bytes, cacheWidth: cacheWidth);
        }
      }

      await Future.wait(<Future<void>>[
        for (int i = 0; i < parallel; i++) worker(),
      ]);
    }

    test('media grid: 50 pictures, cold (network)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      for (int i = 0; i < 3; i++) {
        await _resetDisk();
        _resetMemory();
        final List<String> p1 = freshPaths(50);
        final _Before before = _Before(_link, _objects);
        final r1 = await _timed(
          () => grid(p1, before.galleryTile, cacheWidth: 420),
        );
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        await _resetDisk();
        _resetMemory();
        final List<String> p2 = freshPaths(50);
        final r2 = await _timed(
          () => grid(p2, (p) => ImageDisplayLoader.load(p, tileSize)),
        );
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('media grid 50, cold (network)', b, a, bs, as_);
    });

    test('media grid: 200 pictures, app restart (disk)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      await _resetDisk();
      final List<String> paths = freshPaths(200);
      // First open fills the disk, each version its own way.
      final _Before warm = _Before(_link, _objects);
      await grid(paths, warm.galleryTile, cacheWidth: 420, parallel: 16);
      await grid(
        paths,
        (p) => ImageDisplayLoader.load(p, tileSize),
        parallel: 16,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (int i = 0; i < 5; i++) {
        _resetMemory();
        final _Before before = _Before(_link, _objects);
        final r1 = await _timed(
          () => grid(paths, before.galleryTile, cacheWidth: 420),
        );
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        _resetMemory();
        final r2 = await _timed(
          () => grid(paths, (p) => ImageDisplayLoader.load(p, tileSize)),
        );
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('media grid 200, app restart (disk)', b, a, bs, as_);
    });

    test('chat with 50 pictures, app restart (disk)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      await _resetDisk();
      final List<String> paths = freshPaths(50);
      final _Before warm = _Before(_link, _objects);
      await grid(paths, warm.downloadAndDecrypt, cacheWidth: 600);
      await grid(paths, (p) => ImageDisplayLoader.load(p, chatSize));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (int i = 0; i < 5; i++) {
        _resetMemory();
        final _Before before = _Before(_link, _objects);
        // A chat loads every visible picture at once (no gate).
        final r1 = await _timed(
          () => grid(
            paths,
            before.downloadAndDecrypt,
            cacheWidth: 600,
            parallel: 50,
          ),
        );
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        _resetMemory();
        final r2 = await _timed(
          () => grid(
            paths,
            (p) => ImageDisplayLoader.load(p, chatSize),
            parallel: 50,
          ),
        );
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('chat 50 pictures, app restart (disk)', b, a, bs, as_);
    });

    test('chat with 50 pictures, scrolled back (memory)', () async {
      final List<double> b = [], a = [], bs = [], as_ = [];
      await _resetDisk();
      final List<String> paths = freshPaths(50);
      final _Before before = _Before(_link, _objects);
      await grid(paths, before.downloadAndDecrypt, cacheWidth: 600);
      await grid(paths, (p) => ImageDisplayLoader.load(p, chatSize));
      for (int i = 0; i < 5; i++) {
        PaintingBinding.instance.imageCache.clear();
        final r1 = await _timed(
          () => grid(
            paths,
            before.downloadAndDecrypt,
            cacheWidth: 600,
            parallel: 50,
          ),
        );
        b.add(r1.wallMs);
        bs.add(r1.stallMs);
        PaintingBinding.instance.imageCache.clear();
        final r2 = await _timed(
          () => grid(
            paths,
            (p) => ImageDisplayLoader.load(p, chatSize),
            parallel: 50,
          ),
        );
        a.add(r2.wallMs);
        as_.add(r2.stallMs);
      }
      _row('chat 50 pictures, scrolled back (memory)', b, a, bs, as_);
    });
  });

  group('widgets', () {
    // A grid of 24 pictures (mobile_media_page.dart draws
    // EncryptedImageWidget in such a grid, 3 columns). "Frames" counts
    // pumped frames until every cell paints its picture; each frame is a
    // vsync (16.7 ms at 60 Hz, 8.3 ms at 120 Hz). "UI work" is the time
    // spent in those pumps on the UI isolate.
    Future<({int frames, double workMs, double wallMs})> pumpGrid(
      WidgetTester tester,
      Widget Function(String path) cell,
      List<String> paths,
    ) async {
      final Stopwatch wall = Stopwatch()..start();
      final Stopwatch work = Stopwatch();
      int frames = 0;
      Future<void> frame() async {
        work.start();
        await tester.pump();
        work.stop();
        frames++;
      }

      work.start();
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              devicePixelRatio: 2.625,
            ),
            child: GridView.count(
              crossAxisCount: 3,
              children: <Widget>[for (final String p in paths) cell(p)],
            ),
          ),
        ),
      );
      work.stop();
      frames++;
      bool painted() {
        final Iterable<RawImage> images = tester.widgetList<RawImage>(
          find.byType(RawImage),
        );
        // GridView builds only the cells in view (plus its cache extent).
        final int built = tester
            .widgetList(
              find.byWidgetPredicate(
                (Widget w) =>
                    w is EncryptedImageWidget || w is _BeforeEncryptedImage,
              ),
            )
            .length;
        return built > 0 &&
            images.length == built &&
            images.every((RawImage r) => r.image != null);
      }

      while (!painted()) {
        // Real time passes for isolates, file reads and image decodes.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await frame();
        if (frames > 5000) throw StateError('grid never painted');
      }
      wall.stop();
      await tester.pumpWidget(const SizedBox());
      return (
        frames: frames,
        workMs: work.elapsedMicroseconds / 1000,
        wallMs: wall.elapsedMicroseconds / 1000,
      );
    }

    testWidgets('grid of 24, opened again (in memory)', (tester) async {
      final List<String> paths = freshPaths(24);
      final _Before before = _Before(_link, _objects);
      await tester.runAsync(() async {
        await _resetDisk();
        for (final String p in paths) {
          await before.downloadAndDecrypt(p);
        }
      });
      // Each version on its own, as in the app: the first open fills its
      // caches, then five more opens are timed. Flutter's ImageCache is
      // emptied between the two versions so neither evicts the other.
      final List<double> bf = [], af = [], bw = [], aw = [];
      await pumpGrid(tester, (p) => _BeforeEncryptedImage(before, p), paths);
      for (int i = 0; i < 5; i++) {
        final b = await pumpGrid(
          tester,
          (p) => _BeforeEncryptedImage(before, p),
          paths,
        );
        bf.add(b.frames.toDouble());
        bw.add(b.workMs);
      }
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      await pumpGrid(
        tester,
        (p) => EncryptedImageWidget(storagePath: p),
        paths,
      );
      for (int i = 0; i < 5; i++) {
        final a = await pumpGrid(
          tester,
          (p) => EncryptedImageWidget(storagePath: p),
          paths,
        );
        af.add(a.frames.toDouble());
        aw.add(a.workMs);
      }
      final String line =
          '${'grid 24 opened again (memory): frames'.padLeft(0).padRight(44)}'
          ' before ${_median(bf).toStringAsFixed(0)}   after '
          '${_median(af).toStringAsFixed(0)}   | UI work '
          '${_median(bw).toStringAsFixed(1)} -> '
          '${_median(aw).toStringAsFixed(1)} ms';
      _rows.add(line);
      // ignore: avoid_print
      print(line);
    });
  });
}
