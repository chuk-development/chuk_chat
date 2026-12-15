// CHAT-236: the fast AES-256-GCM decrypt must return exactly what the
// `cryptography` package returns, and refuse anything changed.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:chuk_chat/core/encryption/aes_gcm_fast.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(Random r, int n) =>
    Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final AesGcm reference = AesGcm.with256bits();

  test('NIST GCM test case 16 (AES-256, 96-bit IV, no AAD part)', () async {
    // Test case 15 of the GCM spec (AES-256, no AAD), 64-byte plaintext.
    List<int> h(String s) => List<int>.generate(
      s.length ~/ 2,
      (i) => int.parse(s.substring(2 * i, 2 * i + 2), radix: 16),
    );
    final key = h(
      'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
    );
    final iv = h('cafebabefacedbaddecaf888');
    final pt = h(
      'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
      '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255',
    );
    final ct = h(
      '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
      '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662898015ad',
    );
    final tag = h('b094dac5d93471bdec1a502270e3cc6c');
    final out = AesGcmFast.decrypt(
      key: key,
      nonce: iv,
      cipherText: Uint8List.fromList(ct),
      mac: tag,
    );
    expect(_hex(out), _hex(pt));
  });

  test('matches cryptography on random keys, nonces and lengths', () async {
    final Random r = Random(236);
    final lengths = <int>[0, 1, 15, 16, 17, 31, 32, 33, 255, 4096, 100003];
    for (final int n in lengths) {
      for (int round = 0; round < 3; round++) {
        final key = _bytes(r, 32);
        final nonce = _bytes(r, 12);
        final clear = _bytes(r, n);
        final box = await reference.encrypt(
          clear,
          secretKey: SecretKey(key),
          nonce: nonce,
        );
        final out = AesGcmFast.decrypt(
          key: key,
          nonce: nonce,
          cipherText: Uint8List.fromList(box.cipherText),
          mac: box.mac.bytes,
        );
        expect(out, clear, reason: 'length $n');
      }
    }
  });

  test('refuses a changed byte, a changed tag and a wrong key', () async {
    final Random r = Random(7);
    final key = _bytes(r, 32);
    final nonce = _bytes(r, 12);
    final clear = _bytes(r, 1000);
    final box = await reference.encrypt(
      clear,
      secretKey: SecretKey(key),
      nonce: nonce,
    );
    final ct = Uint8List.fromList(box.cipherText);
    ct[500] ^= 1;
    expect(
      () => AesGcmFast.decrypt(
        key: key,
        nonce: nonce,
        cipherText: ct,
        mac: box.mac.bytes,
      ),
      throwsA(isA<AesGcmAuthError>()),
    );
    final mac = List<int>.of(box.mac.bytes)..[0] ^= 0x80;
    expect(
      () => AesGcmFast.decrypt(
        key: key,
        nonce: nonce,
        cipherText: Uint8List.fromList(box.cipherText),
        mac: mac,
      ),
      throwsA(isA<AesGcmAuthError>()),
    );
    final other = List<int>.of(key)..[3] ^= 1;
    expect(
      () => AesGcmFast.decrypt(
        key: other,
        nonce: nonce,
        cipherText: Uint8List.fromList(box.cipherText),
        mac: box.mac.bytes,
      ),
      throwsA(isA<AesGcmAuthError>()),
    );
  });

  group('openEnvelope', () {
    Future<(List<int>, Uint8List, Uint8List)> sealed(int n) async {
      final Random r = Random(n);
      final key = _bytes(r, 32);
      final clear = _bytes(r, n);
      final box = await reference.encrypt(
        clear,
        secretKey: SecretKey(key),
        nonce: _bytes(r, 12),
      );
      // The exact shape EncryptionService.encryptBytes writes.
      final json = jsonEncode(<String, dynamic>{
        'v': '1',
        'kv': 3,
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      });
      return (key, clear, Uint8List.fromList(utf8.encode(json)));
    }

    test('opens the encryptBytes envelope for every base64 padding', () async {
      for (final int n in <int>[0, 1, 2, 3, 4, 5, 6, 1000, 1001, 1002]) {
        final (key, clear, raw) = await sealed(n);
        expect(AesGcmFast.openEnvelope(raw, key), clear, reason: 'n=$n');
      }
    });

    test('field order and spacing do not matter (JSON fallback)', () async {
      final (key, clear, raw) = await sealed(777);
      final Map<String, dynamic> map =
          jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      final reordered = utf8.encode(
        const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
          'mac': map['mac'],
          'ciphertext': map['ciphertext'],
          'kv': map['kv'],
          'nonce': map['nonce'],
          'v': map['v'],
        }),
      );
      expect(
        AesGcmFast.openEnvelope(Uint8List.fromList(reordered), key),
        clear,
      );
    });

    test('refuses another version', () async {
      final (key, _, raw) = await sealed(64);
      final String text = utf8.decode(raw).replaceFirst('"v":"1"', '"v":"9"');
      expect(
        () =>
            AesGcmFast.openEnvelope(Uint8List.fromList(utf8.encode(text)), key),
        throwsA(isA<StateError>()),
      );
    });
  });
}
