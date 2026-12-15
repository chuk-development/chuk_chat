// lib/core/encryption/aes_gcm_fast.dart
//
// AES-256-GCM decryption for the encrypted image envelope, fast enough for
// multi-megabyte pictures (CHAT-236).
//
// The `cryptography` package's pure-Dart AesGcm computes GHASH one bit at a
// time (128 iterations per 16-byte block): a 1.7 MB photo took ~113 ms
// (AOT, desktop) to open, ~75 ms of it in GHASH. This file uses the usual
// table methods instead: AES with four 256-entry T-tables, GHASH with
// Shoup's 4-bit tables (the layout of mbedTLS `gcm_mult`). The same photo
// opens in a fraction of that time. Output is byte-for-byte what
// `AesGcm.with256bits().decrypt` returns; the tests compare both on random
// keys, nonces and lengths, and check that a changed byte is refused.
//
// Decryption only. Encryption stays on `cryptography`.
//
// Native only: the code relies on 64-bit integers (GHASH) and unsigned
// 32-bit table values. On the web, Dart ints are JavaScript numbers, so
// callers keep the `cryptography` path there ([isSupported]).
import 'dart:convert';
import 'dart:typed_data';

/// Thrown when the authentication tag does not match: the data was changed
/// or the key is wrong. Nothing of the plaintext is returned in that case.
class AesGcmAuthError implements Exception {
  const AesGcmAuthError();

  @override
  String toString() => 'AesGcmAuthError: authentication tag mismatch';
}

abstract final class AesGcmFast {
  /// Whether this platform runs the fast path (64-bit integers).
  static const bool isSupported = !identical(0, 0.0);

  /// Decrypts AES-256-GCM [cipherText] with a 12-byte [nonce], no associated
  /// data, and checks the 16-byte [mac]. Throws [AesGcmAuthError] when the
  /// tag does not match, [ArgumentError] for bad sizes.
  static Uint8List decrypt({
    required List<int> key,
    required List<int> nonce,
    required Uint8List cipherText,
    required List<int> mac,
  }) {
    if (key.length != 32) throw ArgumentError('key must be 32 bytes');
    if (nonce.length != 12) throw ArgumentError('nonce must be 12 bytes');
    if (mac.length != 16) throw ArgumentError('mac must be 16 bytes');
    _Tables.ensure();
    final Uint32List rk = _expandKey256(key);

    // H = E(K, 0^128): the GHASH key.
    final Uint32List block = Uint32List(4);
    _encryptBlock(rk, block);
    final int hHi = (block[0] << 32) | block[1];
    final int hLo = (block[2] << 32) | block[3];
    final Int64List hh = Int64List(16);
    final Int64List hl = Int64List(16);
    _genGhashTable(hHi, hLo, hh, hl);

    // J0 = nonce || 0^31 || 1.
    final int n0 =
        (nonce[0] << 24) | (nonce[1] << 16) | (nonce[2] << 8) | nonce[3];
    final int n1 =
        (nonce[4] << 24) | (nonce[5] << 16) | (nonce[6] << 8) | nonce[7];
    final int n2 =
        (nonce[8] << 24) | (nonce[9] << 16) | (nonce[10] << 8) | nonce[11];

    final int length = cipherText.length;
    final Uint8List out = Uint8List(length);
    final ByteData inData = ByteData.sublistView(cipherText);
    final ByteData outData = ByteData.sublistView(out);

    int yHi = 0;
    int yLo = 0;
    int counter = 2; // inc32(J0) for the first data block.
    final int fullEnd = length & ~15;
    int offset = 0;
    for (; offset < fullEnd; offset += 16) {
      final int c0 = inData.getUint32(offset);
      final int c1 = inData.getUint32(offset + 4);
      final int c2 = inData.getUint32(offset + 8);
      final int c3 = inData.getUint32(offset + 12);
      // GHASH over the ciphertext.
      yHi ^= (c0 << 32) | c1;
      yLo ^= (c2 << 32) | c3;
      final int product = _ghashMul(yHi, yLo, hh, hl);
      yHi = _mulHi;
      yLo = product;
      // CTR keystream.
      block[0] = n0;
      block[1] = n1;
      block[2] = n2;
      block[3] = counter;
      counter = (counter + 1) & 0xffffffff;
      _encryptBlock(rk, block);
      outData.setUint32(offset, c0 ^ block[0]);
      outData.setUint32(offset + 4, c1 ^ block[1]);
      outData.setUint32(offset + 8, c2 ^ block[2]);
      outData.setUint32(offset + 12, c3 ^ block[3]);
    }
    if (offset < length) {
      final Uint8List last = Uint8List(16);
      for (int i = offset; i < length; i++) {
        last[i - offset] = cipherText[i];
      }
      final ByteData lastData = ByteData.sublistView(last);
      yHi ^= (lastData.getUint32(0) << 32) | lastData.getUint32(4);
      yLo ^= (lastData.getUint32(8) << 32) | lastData.getUint32(12);
      final int product = _ghashMul(yHi, yLo, hh, hl);
      yHi = _mulHi;
      yLo = product;
      block[0] = n0;
      block[1] = n1;
      block[2] = n2;
      block[3] = counter;
      _encryptBlock(rk, block);
      final Uint8List ks = Uint8List(16);
      final ByteData ksData = ByteData.sublistView(ks);
      for (int w = 0; w < 4; w++) {
        ksData.setUint32(w * 4, block[w]);
      }
      for (int i = offset; i < length; i++) {
        out[i] = cipherText[i] ^ ks[i - offset];
      }
    }
    // Length block: len(A) = 0, len(C) in bits.
    yLo ^= length * 8;
    final int product = _ghashMul(yHi, yLo, hh, hl);
    yHi = _mulHi;
    yLo = product;

    // Tag = E(K, J0) xor GHASH.
    block[0] = n0;
    block[1] = n1;
    block[2] = n2;
    block[3] = 1;
    _encryptBlock(rk, block);
    final int tHi = yHi ^ ((block[0] << 32) | block[1]);
    final int tLo = yLo ^ ((block[2] << 32) | block[3]);
    int diff = 0;
    for (int i = 0; i < 8; i++) {
      diff |= ((tHi >>> (56 - 8 * i)) & 0xff) ^ mac[i];
      diff |= ((tLo >>> (56 - 8 * i)) & 0xff) ^ mac[8 + i];
    }
    if (diff != 0) {
      // Do not leave the unauthenticated plaintext around.
      out.fillRange(0, out.length, 0);
      throw const AesGcmAuthError();
    }
    return out;
  }

  /// Opens the image envelope as `EncryptionService.encryptBytes` writes
  /// it: the UTF-8 bytes of
  /// `{"v":"1","kv":..,"nonce":"..","ciphertext":"..","mac":".."}`.
  ///
  /// Reads the three base64 fields straight from the bytes (no UTF-8
  /// string, no JSON tree, no base64 string copy). Falls back to
  /// `jsonDecode` when the bytes do not have that simple shape. Throws
  /// [StateError] for another envelope version and [AesGcmAuthError] for
  /// a wrong key or changed data.
  static Uint8List openEnvelope(
    Uint8List raw,
    List<int> key, {
    String version = '1',
  }) {
    final _Envelope env = _parseEnvelope(raw) ?? _parseEnvelopeJson(raw);
    if (env.version != version) {
      throw StateError('Unsupported ciphertext version: ${env.version}');
    }
    return decrypt(
      key: key,
      nonce: env.nonce,
      cipherText: env.cipherText,
      mac: env.mac,
    );
  }
}

class _Envelope {
  _Envelope(this.version, this.nonce, this.cipherText, this.mac);
  final String? version;
  final Uint8List nonce;
  final Uint8List cipherText;
  final Uint8List mac;
}

_Envelope _parseEnvelopeJson(Uint8List raw) {
  final Object? decoded = jsonDecode(utf8.decode(raw));
  if (decoded is! Map) throw const FormatException('envelope is not a map');
  final Object? v = decoded['v'];
  return _Envelope(
    v?.toString(),
    base64Decode(decoded['nonce'] as String),
    base64Decode(decoded['ciphertext'] as String),
    base64Decode(decoded['mac'] as String),
  );
}

/// The byte range of the string value of `"name":"..."` in [raw], or null.
/// Only for values without escapes (base64 and the version digit).
({int start, int end})? _stringField(Uint8List raw, String name) {
  final List<int> needle = utf8.encode('"$name":"');
  final int limit = raw.length - needle.length;
  outer:
  for (int i = 0; i <= limit; i++) {
    for (int j = 0; j < needle.length; j++) {
      if (raw[i + j] != needle[j]) continue outer;
    }
    final int start = i + needle.length;
    for (int k = start; k < raw.length; k++) {
      final int c = raw[k];
      if (c == 0x22) return (start: start, end: k); // closing quote
      if (c == 0x5c) return null; // escape: not the simple shape
    }
    return null;
  }
  return null;
}

_Envelope? _parseEnvelope(Uint8List raw) {
  // The ciphertext is by far the longest value; the short fields are looked
  // up in the bytes before and after it, so no search runs over it twice.
  final cipher = _stringField(raw, 'ciphertext');
  if (cipher == null) return null;
  final Uint8List head = Uint8List.sublistView(raw, 0, cipher.start);
  final Uint8List tail = Uint8List.sublistView(raw, cipher.end);
  Uint8List? small(String name) {
    for (final Uint8List part in <Uint8List>[head, tail]) {
      final range = _stringField(part, name);
      if (range != null) {
        return Uint8List.sublistView(part, range.start, range.end);
      }
    }
    return null;
  }

  final Uint8List? nonceText = small('nonce');
  final Uint8List? macText = small('mac');
  // A version that is not a string (or no version) goes the JSON way.
  final Uint8List? versionText = small('v');
  if (nonceText == null || macText == null || versionText == null) {
    return null;
  }
  final Uint8List? nonce = _b64(nonceText);
  final Uint8List? mac = _b64(macText);
  final Uint8List? cipherText = _b64(
    Uint8List.sublistView(raw, cipher.start, cipher.end),
  );
  if (nonce == null || mac == null || cipherText == null) return null;
  return _Envelope(latin1.decode(versionText), nonce, cipherText, mac);
}

final Int8List _b64Table = () {
  final Int8List t = Int8List(256)..fillRange(0, 256, -1);
  const String alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  for (int i = 0; i < alphabet.length; i++) {
    t[alphabet.codeUnitAt(i)] = i;
  }
  return t;
}();

/// Standard base64 with padding, straight from ASCII bytes. Null for any
/// other input (the caller then falls back to the JSON path).
Uint8List? _b64(Uint8List s) {
  final int n = s.length;
  if (n == 0) return Uint8List(0);
  if (n % 4 != 0) return null;
  int pad = 0;
  if (s[n - 1] == 0x3d) pad++;
  if (s[n - 2] == 0x3d) pad++;
  final Uint8List out = Uint8List(n ~/ 4 * 3 - pad);
  final Int8List t = _b64Table;
  int o = 0;
  final int fullEnd = pad > 0 ? n - 4 : n;
  int i = 0;
  for (; i < fullEnd; i += 4) {
    final int a = t[s[i]];
    final int b = t[s[i + 1]];
    final int c = t[s[i + 2]];
    final int d = t[s[i + 3]];
    if ((a | b | c | d) < 0) return null;
    final int v = (a << 18) | (b << 12) | (c << 6) | d;
    out[o++] = v >> 16;
    out[o++] = (v >> 8) & 0xff;
    out[o++] = v & 0xff;
  }
  if (pad > 0) {
    final int a = t[s[i]];
    final int b = t[s[i + 1]];
    if ((a | b) < 0) return null;
    if (pad == 2) {
      out[o] = ((a << 18) | (b << 12)) >> 16;
    } else {
      final int c = t[s[i + 2]];
      if (c < 0) return null;
      final int v = (a << 18) | (b << 12) | (c << 6);
      out[o++] = v >> 16;
      out[o] = (v >> 8) & 0xff;
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// AES-256 encryption (forward cipher only: GCM never needs the inverse).
// ---------------------------------------------------------------------------

abstract final class _Tables {
  static final Uint8List sbox = Uint8List(256);
  static final Uint32List te0 = Uint32List(256);
  static final Uint32List te1 = Uint32List(256);
  static final Uint32List te2 = Uint32List(256);
  static final Uint32List te3 = Uint32List(256);
  static bool _ready = false;

  static void ensure() {
    if (_ready) return;
    // S-box from the multiplicative inverse in GF(2^8) and the affine map
    // (FIPS-197 5.1.1), built once instead of a 256-entry literal.
    int p = 1;
    int q = 1;
    do {
      // p *= 3
      p = p ^ ((p << 1) & 0xff) ^ (((p & 0x80) != 0) ? 0x1b : 0);
      // q /= 3
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 0xff;
      if ((q & 0x80) != 0) q ^= 0x09;
      final int x =
          q ^ _rotl8(q, 1) ^ _rotl8(q, 2) ^ _rotl8(q, 3) ^ _rotl8(q, 4);
      sbox[p] = (x ^ 0x63) & 0xff;
    } while (p != 1);
    sbox[0] = 0x63;
    for (int i = 0; i < 256; i++) {
      final int s = sbox[i];
      final int s2 = _xtime(s);
      final int s3 = s2 ^ s;
      final int w = (s2 << 24) | (s << 16) | (s << 8) | s3;
      te0[i] = w;
      te1[i] = ((w >>> 8) | (w << 24)) & 0xffffffff;
      te2[i] = ((w >>> 16) | (w << 16)) & 0xffffffff;
      te3[i] = ((w >>> 24) | (w << 8)) & 0xffffffff;
    }
    _ready = true;
  }

  static int _rotl8(int x, int shift) =>
      ((x << shift) | (x >> (8 - shift))) & 0xff;

  static int _xtime(int x) =>
      ((x << 1) ^ (((x & 0x80) != 0) ? 0x1b : 0)) & 0xff;
}

Uint32List _expandKey256(List<int> key) {
  final Uint8List s = _Tables.sbox;
  final Uint32List w = Uint32List(60);
  for (int i = 0; i < 8; i++) {
    w[i] =
        (key[4 * i] << 24) |
        (key[4 * i + 1] << 16) |
        (key[4 * i + 2] << 8) |
        key[4 * i + 3];
  }
  int rcon = 1;
  for (int i = 8; i < 60; i++) {
    int t = w[i - 1];
    if (i % 8 == 0) {
      t = ((t << 8) | (t >>> 24)) & 0xffffffff; // RotWord
      t =
          (s[t >>> 24] << 24) |
          (s[(t >>> 16) & 0xff] << 16) |
          (s[(t >>> 8) & 0xff] << 8) |
          s[t & 0xff];
      t ^= rcon << 24;
      rcon = _Tables._xtime(rcon);
    } else if (i % 8 == 4) {
      t =
          (s[t >>> 24] << 24) |
          (s[(t >>> 16) & 0xff] << 16) |
          (s[(t >>> 8) & 0xff] << 8) |
          s[t & 0xff];
    }
    w[i] = w[i - 8] ^ t;
  }
  return w;
}

/// Encrypts the four big-endian words in [b] in place with round keys [rk].
void _encryptBlock(Uint32List rk, Uint32List b) {
  final Uint32List t0 = _Tables.te0;
  final Uint32List t1 = _Tables.te1;
  final Uint32List t2 = _Tables.te2;
  final Uint32List t3 = _Tables.te3;
  int s0 = b[0] ^ rk[0];
  int s1 = b[1] ^ rk[1];
  int s2 = b[2] ^ rk[2];
  int s3 = b[3] ^ rk[3];
  int k = 4;
  for (int round = 1; round < 14; round++) {
    final int u0 =
        t0[s0 >>> 24] ^
        t1[(s1 >>> 16) & 0xff] ^
        t2[(s2 >>> 8) & 0xff] ^
        t3[s3 & 0xff] ^
        rk[k];
    final int u1 =
        t0[s1 >>> 24] ^
        t1[(s2 >>> 16) & 0xff] ^
        t2[(s3 >>> 8) & 0xff] ^
        t3[s0 & 0xff] ^
        rk[k + 1];
    final int u2 =
        t0[s2 >>> 24] ^
        t1[(s3 >>> 16) & 0xff] ^
        t2[(s0 >>> 8) & 0xff] ^
        t3[s1 & 0xff] ^
        rk[k + 2];
    final int u3 =
        t0[s3 >>> 24] ^
        t1[(s0 >>> 16) & 0xff] ^
        t2[(s1 >>> 8) & 0xff] ^
        t3[s2 & 0xff] ^
        rk[k + 3];
    s0 = u0;
    s1 = u1;
    s2 = u2;
    s3 = u3;
    k += 4;
  }
  final Uint8List s = _Tables.sbox;
  b[0] =
      ((s[s0 >>> 24] << 24) |
          (s[(s1 >>> 16) & 0xff] << 16) |
          (s[(s2 >>> 8) & 0xff] << 8) |
          s[s3 & 0xff]) ^
      rk[56];
  b[1] =
      ((s[s1 >>> 24] << 24) |
          (s[(s2 >>> 16) & 0xff] << 16) |
          (s[(s3 >>> 8) & 0xff] << 8) |
          s[s0 & 0xff]) ^
      rk[57];
  b[2] =
      ((s[s2 >>> 24] << 24) |
          (s[(s3 >>> 16) & 0xff] << 16) |
          (s[(s0 >>> 8) & 0xff] << 8) |
          s[s1 & 0xff]) ^
      rk[58];
  b[3] =
      ((s[s3 >>> 24] << 24) |
          (s[(s0 >>> 16) & 0xff] << 16) |
          (s[(s1 >>> 8) & 0xff] << 8) |
          s[s2 & 0xff]) ^
      rk[59];
}

// ---------------------------------------------------------------------------
// GHASH with 4-bit tables (Shoup), as in mbedTLS gcm_gen_table / gcm_mult.
// ---------------------------------------------------------------------------

const List<int> _last4 = <int>[
  0x0000, 0x1c20, 0x3840, 0x2460, 0x7080, 0x6ca0, 0x48c0, 0x54e0, //
  0xe100, 0xfd20, 0xd940, 0xc560, 0x9180, 0x8da0, 0xa9c0, 0xb5e0,
];

void _genGhashTable(int vh, int vl, Int64List hh, Int64List hl) {
  hl[8] = vl;
  hh[8] = vh;
  hh[0] = 0;
  hl[0] = 0;
  for (int i = 4; i > 0; i >>= 1) {
    final int t = (vl & 1) * 0xe1000000;
    vl = (vh << 63) | (vl >>> 1);
    vh = (vh >>> 1) ^ (t << 32);
    hl[i] = vl;
    hh[i] = vh;
  }
  for (int i = 2; i <= 8; i *= 2) {
    final int bh = hh[i];
    final int bl = hl[i];
    for (int j = 1; j < i; j++) {
      hh[i + j] = bh ^ hh[j];
      hl[i + j] = bl ^ hl[j];
    }
  }
}

/// High half of the last [_ghashMul] product (the low half is returned).
int _mulHi = 0;

/// (xHi, xLo) * H in GF(2^128). Returns the low 64 bits, the high 64 bits
/// land in [_mulHi].
int _ghashMul(int xHi, int xLo, Int64List hh, Int64List hl) {
  int lo = xLo & 0xf;
  int zh = hh[lo];
  int zl = hl[lo];
  for (int i = 15; i >= 0; i--) {
    final int byte = i >= 8
        ? (xLo >>> ((15 - i) * 8)) & 0xff
        : (xHi >>> ((7 - i) * 8)) & 0xff;
    lo = byte & 0xf;
    final int hi = byte >>> 4;
    if (i != 15) {
      final int rem = zl & 0xf;
      zl = (zh << 60) | (zl >>> 4);
      zh = (zh >>> 4) ^ (_last4[rem] << 48) ^ hh[lo];
      zl ^= hl[lo];
    }
    final int rem = zl & 0xf;
    zl = (zh << 60) | (zl >>> 4);
    zh = (zh >>> 4) ^ (_last4[rem] << 48) ^ hh[hi];
    zl ^= hl[hi];
  }
  _mulHi = zh;
  return zl;
}
