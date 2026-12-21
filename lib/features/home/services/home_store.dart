// lib/features/home/services/home_store.dart
//
// Where the Home document lives (docs/HOME_HTML.md §2, §3):
//
//  * [HomeRemote]: the rows of `public.home_pages`, one per version, each a
//    sealed envelope. [SupabaseHomeRemote] is the real one.
//  * [HomeCipher]: seals and opens the document with the user's chat key,
//    exactly like a chat payload. The server never sees plain text.
//
// The controller (home_controller.dart) owns the cache and the logic.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';

/// One stored version.
class HomeRow {
  const HomeRow({
    required this.version,
    required this.ciphertext,
    this.createdAt,
    this.updatedAt,
  });

  final int version;
  final String ciphertext;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

/// The facts of one stored version, without its content.
class HomeVersionInfo {
  const HomeVersionInfo({
    required this.version,
    this.createdAt,
    this.updatedAt,
  });

  final int version;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': version,
    'created_at': createdAt?.toUtc().toIso8601String(),
    'updated_at': updatedAt?.toUtc().toIso8601String(),
  };
}

/// Thrown when the remote cannot be reached or refuses a call.
class HomeRemoteError implements Exception {
  const HomeRemoteError(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class HomeRemote {
  /// The newest version of [uid], or null when there is none.
  Future<HomeRow?> latest(String uid);

  /// One version, or null.
  Future<HomeRow?> fetch(String uid, int version);

  /// The stored versions, newest first.
  Future<List<HomeVersionInfo>> list(String uid);

  /// Stores a new version. False when that version exists already (another
  /// writer was first).
  Future<bool> insert(String uid, int version, String ciphertext);

  /// Changes a stored version in place (a tap).
  Future<void> update(String uid, int version, String ciphertext);

  /// Deletes the versions below [keepFrom].
  Future<void> prune(String uid, int keepFrom);
}

/// Seals and opens the document JSON.
class HomeCipher {
  const HomeCipher({
    Future<String> Function(String json)? seal,
    Future<String> Function(String sealed)? open,
    Future<bool> Function()? ready,
  }) : _sealOverride = seal,
       _openOverride = open,
       _readyOverride = ready;

  final Future<String> Function(String json)? _sealOverride;
  final Future<String> Function(String sealed)? _openOverride;
  final Future<bool> Function()? _readyOverride;

  /// The chat key is loaded (or could be loaded).
  Future<bool> ready() async {
    final Future<bool> Function()? ready = _readyOverride;
    if (ready != null) return ready();
    if (EncryptionService.hasKey) return true;
    return EncryptionService.tryLoadKey();
  }

  Future<String> seal(String json) =>
      (_sealOverride ?? EncryptionService.encryptChatPayload)(json);

  Future<String> open(String sealed) =>
      (_openOverride ?? EncryptionService.decryptInBackground)(sealed);
}

/// [HomeRemote] over chuk_chat's Supabase.
class SupabaseHomeRemote implements HomeRemote {
  const SupabaseHomeRemote();

  static const String table = 'home_pages';

  SupabaseClient get _db {
    if (!SupabaseService.isInitialized) {
      throw const HomeRemoteError('Not connected.');
    }
    return SupabaseService.client;
  }

  static DateTime? _time(Object? v) =>
      v is String ? DateTime.tryParse(v) : null;

  static HomeRow _row(Map<String, dynamic> r) => HomeRow(
    version: (r['version'] as num).toInt(),
    ciphertext: r['ciphertext'] as String,
    createdAt: _time(r['created_at']),
    updatedAt: _time(r['updated_at']),
  );

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PostgrestException catch (e) {
      if (kDebugMode) debugPrint('[home] remote failed: ${e.code}');
      throw HomeRemoteError('The server refused the call (${e.code}).');
    } on HomeRemoteError {
      rethrow;
    } catch (e) {
      if (kDebugMode) debugPrint('[home] remote failed: ${e.runtimeType}');
      throw const HomeRemoteError('The server is not reachable.');
    }
  }

  @override
  Future<HomeRow?> latest(String uid) => _guard(() async {
    final Map<String, dynamic>? r = await _db
        .from(table)
        .select('version, ciphertext, created_at, updated_at')
        .eq('user_id', uid)
        .order('version', ascending: false)
        .limit(1)
        .maybeSingle();
    return r == null ? null : _row(r);
  });

  @override
  Future<HomeRow?> fetch(String uid, int version) => _guard(() async {
    final Map<String, dynamic>? r = await _db
        .from(table)
        .select('version, ciphertext, created_at, updated_at')
        .eq('user_id', uid)
        .eq('version', version)
        .maybeSingle();
    return r == null ? null : _row(r);
  });

  @override
  Future<List<HomeVersionInfo>> list(String uid) => _guard(() async {
    final List<Map<String, dynamic>> rows = await _db
        .from(table)
        .select('version, created_at, updated_at')
        .eq('user_id', uid)
        .order('version', ascending: false)
        .limit(50);
    return <HomeVersionInfo>[
      for (final Map<String, dynamic> r in rows)
        HomeVersionInfo(
          version: (r['version'] as num).toInt(),
          createdAt: _time(r['created_at']),
          updatedAt: _time(r['updated_at']),
        ),
    ];
  });

  @override
  Future<bool> insert(String uid, int version, String ciphertext) async {
    try {
      await _db.from(table).insert(<String, dynamic>{
        'user_id': uid,
        'version': version,
        'ciphertext': ciphertext,
      });
      return true;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return false; // another writer was first
      if (kDebugMode) debugPrint('[home] insert failed: ${e.code}');
      throw HomeRemoteError('The server refused the write (${e.code}).');
    } catch (e) {
      if (kDebugMode) debugPrint('[home] insert failed: ${e.runtimeType}');
      throw const HomeRemoteError('The server is not reachable.');
    }
  }

  @override
  Future<void> update(String uid, int version, String ciphertext) =>
      _guard(() async {
        await _db
            .from(table)
            .update(<String, dynamic>{
              'ciphertext': ciphertext,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('user_id', uid)
            .eq('version', version);
      });

  @override
  Future<void> prune(String uid, int keepFrom) => _guard(() async {
    await _db.from(table).delete().eq('user_id', uid).lt('version', keepFrom);
  });
}

/// An in-memory [HomeRemote] for tests and the headless harness.
class MemoryHomeRemote implements HomeRemote {
  final Map<String, Map<int, HomeRow>> rows = <String, Map<int, HomeRow>>{};
  bool offline = false;

  Map<int, HomeRow> _of(String uid) => rows.putIfAbsent(uid, () => {});

  void _check() {
    if (offline) throw const HomeRemoteError('The server is not reachable.');
  }

  @override
  Future<HomeRow?> latest(String uid) async {
    _check();
    final List<int> v = _of(uid).keys.toList()..sort();
    return v.isEmpty ? null : _of(uid)[v.last];
  }

  @override
  Future<HomeRow?> fetch(String uid, int version) async {
    _check();
    return _of(uid)[version];
  }

  @override
  Future<List<HomeVersionInfo>> list(String uid) async {
    _check();
    final List<int> v = _of(uid).keys.toList()..sort((a, b) => b - a);
    return <HomeVersionInfo>[
      for (final int x in v)
        HomeVersionInfo(version: x, createdAt: _of(uid)[x]?.createdAt),
    ];
  }

  @override
  Future<bool> insert(String uid, int version, String ciphertext) async {
    _check();
    if (_of(uid).containsKey(version)) return false;
    _of(uid)[version] = HomeRow(
      version: version,
      ciphertext: ciphertext,
      createdAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<void> update(String uid, int version, String ciphertext) async {
    _check();
    final HomeRow? old = _of(uid)[version];
    if (old == null) return;
    _of(uid)[version] = HomeRow(
      version: version,
      ciphertext: ciphertext,
      createdAt: old.createdAt,
      updatedAt: DateTime.now(),
    );
  }

  @override
  Future<void> prune(String uid, int keepFrom) async {
    _check();
    _of(uid).removeWhere((int v, _) => v < keepFrom);
  }
}
