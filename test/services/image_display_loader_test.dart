// CHAT-236: pictures from the encrypted bucket are loaded in the size they
// are drawn at. These tests pin the rules: sharp at the drawn size, the same
// bytes object on every hit (Flutter's ImageCache keys on it), disk and
// bucket copies before the full picture, nothing kept after sign-out.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chuk_chat/services/encryption_service.dart';
import 'package:chuk_chat/services/image_disk_cache.dart';
import 'package:chuk_chat/services/image_display_loader.dart';
import 'package:chuk_chat/services/image_storage_service.dart';
// image_disk_cache.dart takes io_helper's Directory; wrap the dart:io path.
import 'package:chuk_chat/utils/io_helper.dart' as ioh;
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' hide Hash, Sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const String _user = '0a1b2c3d-0000-4000-8000-00000000c236';
final List<int> _key = List<int>.generate(32, (i) => (i * 13 + 5) & 255);

Uint8List _jpeg(int w, int h) {
  final img.Image im = img.Image(width: w, height: h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      im.setPixelRgb(x, y, x & 255, y & 255, (x + y) & 255);
    }
  }
  return img.encodeJpg(im, quality: 85);
}

Future<Uint8List> _sealJson(Uint8List clear) async {
  final SecretBox box = await AesGcm.with256bits().encrypt(
    clear,
    secretKey: SecretKey(_key),
    nonce: List<int>.generate(12, (i) => i),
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

Future<({int width, int height})> _size(Uint8List bytes) async {
  final ui.Codec codec = await ui.instantiateImageCodec(bytes);
  final ui.FrameInfo frame = await codec.getNextFrame();
  final result = (width: frame.image.width, height: frame.image.height);
  frame.image.dispose();
  codec.dispose();
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  final Map<String, Uint8List> bucket = <String, Uint8List>{};
  final List<String> downloads = <String>[];
  late Uint8List photo; // 1600x1200
  int seq = 0;

  setUpAll(() {
    photo = _jpeg(1600, 1200);
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('image_display_loader_test');
    ImageDiskCache.debugRootOverride = ioh.Directory(dir.path);
    bucket.clear();
    downloads.clear();
    ImageStorageService.downloadOverride = (String path) async {
      downloads.add(path);
      final Uint8List? object = bucket[path];
      if (object == null) throw Exception('Object not found (404)');
      return object;
    };
    ImageStorageService.decryptOverride = (Uint8List raw) =>
        EncryptionService.decryptStoredBytesWithKey(raw, _key);
    ImageStorageService.clearCache();
  });

  tearDown(() async {
    // Let unawaited cache writes land before the directory goes.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    ImageStorageService.downloadOverride = null;
    ImageStorageService.decryptOverride = null;
    ImageStorageService.clearCache();
    ImageDiskCache.debugRootOverride = null;
    ImageDiskCache.debugReset();
    dir.deleteSync(recursive: true);
  });

  Future<String> upload(Uint8List clear, {bool withCopy = false}) async {
    final String path = '$_user/${seq++}.enc';
    bucket[path] = await _sealJson(clear);
    if (withCopy) {
      final Uint8List? plain = await ImageDisplayLoader.remoteCopyPlaintextFor(
        clear,
      );
      bucket[ImageStorageService.displayCopyPathOf(path)!] =
          await EncryptionService.encryptBytesCompactWithKey(plain!, _key, 1);
    }
    return path;
  }

  group('bucketFor', () {
    const dims = (width: 1600, height: 1200);

    test('cover: the copy covers the box on both sides', () {
      // 420 x 420 box, 4:3 picture: the height is the short side, 420.
      expect(
        ImageDisplayLoader.bucketFor(
          const ImageDisplaySize.cover(420, 420),
          dims,
        ),
        480,
      );
    });

    test('contain and natural follow the drawn short side', () {
      // 4:3 in 800 x 800 contain: drawn 800 x 600 -> 640.
      expect(
        ImageDisplayLoader.bucketFor(
          const ImageDisplaySize.contain(800, 800),
          dims,
        ),
        640,
      );
      // Chat picture 787 px wide: 787 x 590 -> 640.
      expect(
        ImageDisplayLoader.bucketFor(
          const ImageDisplaySize.natural(maxWidth: 787, maxHeight: 1496),
          dims,
        ),
        640,
      );
    });

    test('the full picture when no copy would be smaller', () {
      expect(
        ImageDisplayLoader.bucketFor(
          const ImageDisplaySize.cover(1500, 1500),
          dims,
        ),
        isNull,
      );
      expect(
        ImageDisplayLoader.bucketFor(const ImageDisplaySize.cover(100, 100), (
          width: 150,
          height: 150,
        )),
        isNull,
      );
    });

    test('every bucket is at least the need, for many sizes', () {
      final Random r = Random(236);
      for (int i = 0; i < 500; i++) {
        final int w = 50 + r.nextInt(4000);
        final int h = 50 + r.nextInt(4000);
        final double bw = 20 + r.nextDouble() * 1500;
        final double bh = 20 + r.nextDouble() * 1500;
        for (final ImageDisplaySize size in <ImageDisplaySize>[
          ImageDisplaySize.cover(bw, bh),
          ImageDisplaySize.contain(bw, bh),
          ImageDisplaySize.natural(maxWidth: bw, maxHeight: bh * 2),
        ]) {
          final int? bucket = ImageDisplayLoader.bucketFor(size, (
            width: w,
            height: h,
          ));
          if (bucket == null) continue;
          expect(bucket, greaterThanOrEqualTo(size.shortSideFor(w, h) - 0.5));
          expect(bucket, lessThan(min(w, h)));
          // Without the size known, the bound is never below the need.
          expect(
            size.upperBound,
            greaterThanOrEqualTo(size.shortSideFor(w, h) - 0.5),
          );
        }
      }
    });
  });

  test('a copy is sharp at the drawn size and keeps the ratio', () async {
    final String path = await upload(photo);
    const ImageDisplaySize tile = ImageDisplaySize.cover(420, 420);
    final Uint8List bytes = await ImageDisplayLoader.load(path, tile);
    expect(ImageDisplayLoader.isDisplayCopy(bytes), isTrue);
    final size = await _size(bytes);
    expect(size.height, 480); // short side = bucket >= 420
    expect(size.width, 640); // 4:3 kept
    expect(bytes.length, lessThan(photo.length));
  });

  test('a second load is the same object, and peek has it at once', () async {
    final String path = await upload(photo);
    const ImageDisplaySize tile = ImageDisplaySize.cover(300, 300);
    final Uint8List first = await ImageDisplayLoader.load(path, tile);
    expect(identical(ImageDisplayLoader.peek(path, tile), first), isTrue);
    expect(identical(await ImageDisplayLoader.load(path, tile), first), isTrue);
    // One look for the bucket copy (none), one download of the picture.
    expect(downloads.where((p) => p == path), hasLength(1));
    expect(downloads, hasLength(2));
  });

  test('after a restart the copy comes from disk, no network', () async {
    final String path = await upload(photo);
    const ImageDisplaySize tile = ImageDisplaySize.cover(420, 420);
    await ImageDisplayLoader.load(path, tile);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    ImageStorageService.clearCache(); // memory gone, as after a restart
    expect(ImageDisplayLoader.peek(path, tile), isNull);
    downloads.clear();
    final Uint8List again = await ImageDisplayLoader.load(path, tile);
    expect(downloads, isEmpty);
    expect((await _size(again)).height, 480);
  });

  test('the bucket copy is used instead of the full picture', () async {
    final String path = await upload(photo, withCopy: true);
    const ImageDisplaySize tile = ImageDisplaySize.cover(420, 420);
    final Uint8List bytes = await ImageDisplayLoader.load(path, tile);
    expect(downloads, <String>[ImageStorageService.displayCopyPathOf(path)!]);
    expect(ImageDisplayLoader.dimsOf(path), (width: 1600, height: 1200));
    final size = await _size(bytes);
    expect(size.height, ImageDisplayLoader.remoteSide);
  });

  test(
    'an upload without a bucket copy falls back to the full picture',
    () async {
      final String path = await upload(photo);
      final Uint8List bytes = await ImageDisplayLoader.load(
        path,
        const ImageDisplaySize.cover(420, 420),
      );
      expect(downloads, <String>[
        ImageStorageService.displayCopyPathOf(path)!,
        path,
      ]);
      expect((await _size(bytes)).height, 480);
    },
  );

  test('a larger need shows the bucket copy first, then the full', () async {
    final String path = await upload(photo, withCopy: true);
    final List<Uint8List> previews = <Uint8List>[];
    final Uint8List bytes = await ImageDisplayLoader.load(
      path,
      const ImageDisplaySize.cover(1000, 1000),
      onPreview: previews.add,
    );
    expect(previews, hasLength(1));
    expect(
      (await _size(previews.single)).height,
      ImageDisplayLoader.remoteSide,
    );
    expect((await _size(bytes)).height, greaterThanOrEqualTo(1000));
    expect(downloads.last, path);
  });

  test('sign-out and delete drop what is held in memory', () async {
    final String a = await upload(photo);
    final String b = await upload(photo);
    const ImageDisplaySize tile = ImageDisplaySize.cover(200, 200);
    await ImageDisplayLoader.load(a, tile);
    await ImageDisplayLoader.load(b, tile);
    ImageDisplayLoader.forget(a);
    expect(ImageDisplayLoader.peek(a, tile), isNull);
    expect(ImageDisplayLoader.peek(b, tile), isNotNull);
    ImageStorageService.clearCache();
    expect(ImageDisplayLoader.peek(b, tile), isNull);
    expect(ImageDisplayLoader.dimsOf(b), isNull);
  });

  test(
    'disk files of a picture are named by hash and removed together',
    () async {
      final String path = await upload(photo);
      await ImageDisplayLoader.load(
        path,
        const ImageDisplaySize.cover(420, 420),
      );
      // The cache writes run unawaited; wait until all of them landed (a
      // loaded machine can take a while) instead of a fixed sleep.
      List<String> names = <String>[];
      for (int i = 0; i < 1000; i++) {
        names = dir.listSync().map((e) => e.path.split('/').last).toList();
        final bool done =
            names.any((n) => n.endsWith('.s480')) &&
            names.any((n) => n.endsWith('.dim')) &&
            names.any((n) => n.endsWith('.img')) &&
            // The copy made for the bucket (no copy there yet) is kept too.
            names.any((n) => n.endsWith('.s640')) &&
            !names.any((n) => n.endsWith('.part'));
        if (done) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(names.any((n) => n.endsWith('.s480')), isTrue);
      expect(names.any((n) => n.endsWith('.dim')), isTrue);
      expect(names.join(' '), isNot(contains(_user)));
      await ImageDiskCache.remove(path);
      // Only this picture's files (a late write of another test may land).
      final String hash = sha256.convert(utf8.encode(path)).toString();
      expect(
        dir.listSync().where((e) => e.path.split('/').last.startsWith(hash)),
        isEmpty,
      );
    },
  );

  test('a transparent picture keeps its alpha (PNG copy)', () async {
    final img.Image im = img.Image(width: 1000, height: 1000, numChannels: 4);
    for (int y = 0; y < 1000; y++) {
      for (int x = 0; x < 1000; x++) {
        im.setPixelRgba(x, y, 200, 10, 10, x < 500 ? 0 : 255);
      }
    }
    final String path = await upload(img.encodePng(im));
    final Uint8List bytes = await ImageDisplayLoader.load(
      path,
      const ImageDisplaySize.cover(300, 300),
    );
    expect(ImageDisplayLoader.isDisplayCopy(bytes), isTrue);
    expect(bytes.sublist(1, 4), utf8.encode('PNG'));
    final img.Image decoded = img.decodePng(bytes)!;
    expect(decoded.getPixel(10, 10).a, 0);
    expect(decoded.getPixel(decoded.width - 10, 10).a, 255);
  });

  test('an animated GIF is shown in full, animation kept', () async {
    final img.Image a = img.Image(width: 800, height: 800);
    final img.Image b = img.Image(width: 800, height: 800);
    img.fill(a, color: img.ColorRgb8(255, 0, 0));
    img.fill(b, color: img.ColorRgb8(0, 0, 255));
    a.addFrame(b);
    final Uint8List gif = img.encodeGif(a);
    final String path = await upload(gif);
    final Uint8List bytes = await ImageDisplayLoader.load(
      path,
      const ImageDisplaySize.cover(200, 200),
    );
    expect(ImageDisplayLoader.isDisplayCopy(bytes), isFalse);
    expect(bytes, gif);
  });

  test('display copy paths: only bucket pictures have one', () {
    expect(
      ImageStorageService.displayCopyPathOf('$_user/a.enc'),
      '$_user/a.thm',
    );
    expect(ImageStorageService.displayCopyPathOf('$_user/a.file.enc'), isNull);
    expect(ImageStorageService.displayCopyPathOf('cowork://blob/x'), isNull);
    expect(
      ImageStorageService.displayCopyPathOf('offline://img/$_user/x'),
      isNull,
    );
    // The media library lists `.enc` only: a copy never shows as a picture.
    expect('$_user/a.thm'.endsWith('.enc'), isFalse);
  });

  group('stored envelopes', () {
    test('compact envelope round trip, a quarter smaller than JSON', () async {
      final Uint8List clear = Uint8List.fromList(
        List<int>.generate(30000, (i) => (i * 7) & 255),
      );
      final Uint8List compact =
          await EncryptionService.encryptBytesCompactWithKey(clear, _key, 4);
      expect(
        await EncryptionService.decryptStoredBytesWithKey(compact, _key),
        clear,
      );
      final Uint8List json = await _sealJson(clear);
      expect(compact.length, lessThan(json.length * 0.8));
      expect(
        await EncryptionService.decryptStoredBytesWithKey(json, _key),
        clear,
      );
    });

    test('a changed byte or another key is refused', () async {
      final Uint8List clear = Uint8List.fromList(List<int>.filled(500, 9));
      final Uint8List compact =
          await EncryptionService.encryptBytesCompactWithKey(clear, _key, 1);
      final Uint8List changed = Uint8List.fromList(compact)..[100] ^= 1;
      await expectLater(
        EncryptionService.decryptStoredBytesWithKey(changed, _key),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
      final List<int> other = List<int>.of(_key)..[0] ^= 1;
      await expectLater(
        EncryptionService.decryptStoredBytesWithKey(
          await _sealJson(clear),
          other,
        ),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });
  });
}
