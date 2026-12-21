// lib/features/home/services/home_controller.dart
//
// The app's copy of the Home document (docs/HOME_HTML.md §2, §3).
//
//  * Draws from the kv cache at once, then reads the newest version from
//    the server.
//  * A tap on the page ([setWidgetState]) changes the copy at once, goes to
//    the cache at once and to the server a moment later, in place on the
//    newest version. Taps the server has not got yet wait in the cache.
//  * A model edit ([applyOps]) or a [restore] reads the newest version,
//    changes it and stores it as a new version. Two writers that race for
//    the same number: the second reads again and tries again.
//  * The old host dashboard is folded in by [importHost] (§7).
//
// Everything is per signed-in user: a change of user drops the copy.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_controller.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_model.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/services/home_host_import.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';

typedef HomeKvRead = Future<String?> Function(String key);
typedef HomeKvWrite = Future<void> Function(String key, String value);

/// The result of a stored write.
class HomeWriteResult {
  const HomeWriteResult(this.version, this.document);
  final int version;
  final HomeDocument document;
}

class HomeController extends ChangeNotifier {
  HomeController({
    HomeRemote? remote,
    HomeCipher? cipher,
    String? Function()? userId,
    HomeKvRead? readKv,
    HomeKvWrite? writeKv,
    DateTime Function()? clock,
    this.flushDelay = const Duration(milliseconds: 700),
  }) : _remote = remote ?? const SupabaseHomeRemote(),
       _cipher = cipher ?? const HomeCipher(),
       _userId = userId ?? _currentUserId,
       _readKv = readKv ?? LocalChatCacheService.kvGet,
       _writeKv = writeKv ?? LocalChatCacheService.kvSet,
       _clock = clock ?? DateTime.now;

  /// The one instance the app uses.
  static HomeController instance = HomeController();

  final HomeRemote _remote;
  final HomeCipher _cipher;
  final String? Function() _userId;
  final HomeKvRead _readKv;
  final HomeKvWrite _writeKv;
  final DateTime Function() _clock;

  /// How long taps gather before they go to the server.
  final Duration flushDelay;

  String? _uid;
  int _generation = 0;
  bool _loaded = false;
  Future<void>? _loading;
  HomeDocument _doc = HomeDocument.empty;
  int _version = 0;
  final Map<String, Map<String, dynamic>> _pending =
      <String, Map<String, dynamic>>{};
  Timer? _flushTimer;
  Future<void>? _flushing;
  Future<void>? _refreshing;
  Future<void> _writes = Future<void>.value();
  DashboardDocument? _lastHost;
  DashboardController? _host;

  /// Called with a prompt when the page calls `chuk.ask` (§4).
  ValueChanged<String>? onAsk;

  /// The last failure the user should see, or null.
  final ValueNotifier<String?> notice = ValueNotifier<String?>(null);

  // ── what the page reads ──────────────────────────────────────────────────

  HomeDocument get document {
    _checkOwner();
    return _doc;
  }

  /// The newest stored version (0: none on the server yet).
  int get version {
    _checkOwner();
    return _version;
  }

  bool get loaded {
    _checkOwner();
    return _uid == null || _loaded;
  }

  int get pendingCount {
    _checkOwner();
    return _pending.length;
  }

  Future<void> ready() {
    _checkOwner();
    return _loading ?? Future<void>.value();
  }

  // ── host dashboard (§7) ──────────────────────────────────────────────────

  /// Follows the host dashboard and folds each new copy into Home.
  void attachHost(DashboardController host) {
    if (identical(_host, host)) return;
    _host?.removeListener(_onHost);
    _host = host;
    host.addListener(_onHost);
    _onHost();
  }

  void _onHost() {
    final DashboardController? host = _host;
    if (host == null || !host.loaded) return;
    final DashboardDocument doc = host.document;
    if (doc.widgets.isEmpty) return;
    unawaited(importHost(doc));
  }

  /// Folds [host] into Home and stores the result as a new version.
  Future<void> importHost(DashboardDocument host) async {
    _lastHost = host;
    await ready();
    final HomeDocument? merged = mergeHostDashboard(_doc, host, _clock());
    if (merged == null) return;
    try {
      await _write((HomeDocument base) {
        final HomeDocument? next = mergeHostDashboard(base, host, _clock());
        if (next == null) return null;
        validateHomeDocument(next);
        return next;
      });
    } catch (error) {
      // Offline or no key: show it at once from the cache; the next refresh
      // imports again (the merge does nothing twice).
      if (kDebugMode) debugPrint('[home] host import kept local: $error');
      _setLocal(merged, _version);
    }
  }

  // ── reading ──────────────────────────────────────────────────────────────

  /// Reads the newest version from the server. Never throws.
  Future<void> refresh() {
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<void> _refresh() async {
    await ready();
    final String? uid = _uid;
    if (uid == null) return;
    try {
      if (!await _cipher.ready()) return;
      final HomeRow? row = await _remote.latest(uid);
      if (_uid != uid) return;
      if (row != null && row.version >= _version) {
        final HomeDocument doc = HomeDocument.decode(
          await _cipher.open(row.ciphertext),
        );
        if (_uid != uid) return;
        _setLocal(_withPending(doc), row.version);
      } else if (row == null && !_doc.isEmpty) {
        // A page that was only on this device (made offline): store it.
        await _write((HomeDocument base) => base);
      }
      await _flush();
      final DashboardDocument? host = _lastHost;
      if (host != null) await importHost(host);
    } catch (error) {
      if (kDebugMode) debugPrint('[home] refresh failed: $error');
    }
  }

  /// The stored versions, newest first.
  Future<List<HomeVersionInfo>> history() async {
    final String uid = await _requireUser();
    return _remote.list(uid);
  }

  /// One stored version.
  Future<HomeDocument?> readVersion(int version) async {
    final String uid = await _requireUser();
    final HomeRow? row = await _remote.fetch(uid, version);
    if (row == null) return null;
    return HomeDocument.decode(await _cipher.open(row.ciphertext));
  }

  // ── writing ──────────────────────────────────────────────────────────────

  /// A tap on the page: [state] is the widget's new state.
  /// Returns false when it is refused (unknown widget, too large).
  bool setWidgetState(String id, Map<String, dynamic> state) {
    _checkOwner();
    if (_uid == null) return false;
    final HomeWidget? w = _doc.widget(id);
    if (w == null) return false;
    final Map<String, dynamic> clean;
    try {
      clean = validateHomeState(id, state);
    } on HomeValidationError catch (e) {
      notice.value = e.message;
      return false;
    }
    _pending[id] = clean;
    _doc = _doc.copyWith(
      widgets: <HomeWidget>[
        for (final HomeWidget x in _doc.widgets)
          x.id == id ? x.copyWith(state: clean) : x,
      ],
    );
    notifyListeners();
    unawaited(_persist());
    _flushTimer?.cancel();
    _flushTimer = Timer(flushDelay, () => unawaited(_flush()));
    return true;
  }

  /// Sends the waiting taps now. Never throws.
  Future<void> flush() => _flush();

  Future<void> _flush() async {
    _flushTimer?.cancel();
    final Future<void>? running = _flushing;
    if (running != null) return running;
    if (_pending.isEmpty) return;
    final Future<void> run = _flushNow().whenComplete(() => _flushing = null);
    _flushing = run;
    return run;
  }

  Future<void> _flushNow() async {
    final String? uid = _uid;
    if (uid == null) return;
    await (_writes = _writes.then((_) async {
      if (_pending.isEmpty || _uid != uid) return;
      final Map<String, Map<String, dynamic>> sent =
          Map<String, Map<String, dynamic>>.of(_pending);
      try {
        if (!await _cipher.ready()) return;
        final HomeRow? row = await _remote.latest(uid);
        HomeDocument base = _doc;
        int version = _version;
        if (row != null && row.version != _version) {
          base = HomeDocument.decode(await _cipher.open(row.ciphertext));
          version = row.version;
        }
        final HomeDocument next = _withStates(base, sent);
        final String sealed = await _cipher.seal(next.encode());
        if (row == null) {
          if (!await _remote.insert(uid, 1, sealed)) return;
          version = 1;
        } else {
          await _remote.update(uid, version, sealed);
        }
        if (_uid != uid) return;
        sent.forEach((String id, Map<String, dynamic> s) {
          if (identical(_pending[id], s)) _pending.remove(id);
        });
        _setLocal(_withPending(next), version);
      } catch (error) {
        if (kDebugMode) debugPrint('[home] flush failed: $error');
      }
    }));
  }

  /// A model edit (`home_update`): [ops] as one new version. Throws
  /// [HomeValidationError] (the reason for the model) or [HomeRemoteError].
  Future<HomeWriteResult> applyOps(
    List<Map<String, dynamic>> ops, {
    int? expectedVersion,
  }) async {
    if (ops.isEmpty) throw const HomeValidationError('No ops given.');
    await _flush();
    return _write(
      (HomeDocument base) => applyHomeOps(base, ops),
      expectedVersion: expectedVersion,
    );
  }

  /// Takes the design of [version] and keeps the current states (§2).
  Future<HomeWriteResult> restore(int version) async {
    await _flush();
    final HomeDocument? old = await readVersion(version);
    if (old == null) {
      throw HomeValidationError(
        'Version $version is not stored. home_read with history: true '
        'lists the stored versions.',
      );
    }
    return _write((HomeDocument base) {
      final HomeDocument next = restoreHomeDesign(base, old);
      validateHomeDocument(next);
      return next;
    });
  }

  /// Reads the newest version, applies [change] and stores the result as
  /// the next version. [change] returns null for "nothing to do".
  Future<HomeWriteResult> _write(
    HomeDocument? Function(HomeDocument base) change, {
    int? expectedVersion,
  }) {
    final Completer<HomeWriteResult> done = Completer<HomeWriteResult>();
    _writes = _writes.then((_) async {
      try {
        done.complete(await _writeNow(change, expectedVersion));
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  Future<HomeWriteResult> _writeNow(
    HomeDocument? Function(HomeDocument base) change,
    int? expectedVersion,
  ) async {
    final String uid = await _requireUser();
    for (int attempt = 0; attempt < 4; attempt++) {
      final HomeRow? row = await _remote.latest(uid);
      final int current = row?.version ?? 0;
      if (expectedVersion != null && expectedVersion != current) {
        throw HomeValidationError(
          'Home is at version $current, not $expectedVersion. Call home_read '
          'again and redo the change.',
        );
      }
      final HomeDocument base = row == null
          ? _doc
          : HomeDocument.decode(await _cipher.open(row.ciphertext));
      final HomeDocument? next = change(base);
      if (next == null) return HomeWriteResult(current, base);
      final int version = current + 1;
      if (!await _remote.insert(
        uid,
        version,
        await _cipher.seal(next.encode()),
      )) {
        continue; // another writer was first: read again
      }
      if (version > kHomeKeptVersions) {
        try {
          await _remote.prune(uid, version - kHomeKeptVersions + 1);
        } catch (_) {
          // The next write prunes again.
        }
      }
      if (_uid == uid) _setLocal(_withPending(next), version);
      return HomeWriteResult(version, next);
    }
    throw const HomeRemoteError(
      'Home changed at the same time on another device. Try again.',
    );
  }

  Future<String> _requireUser() async {
    await ready();
    final String? uid = _uid;
    if (uid == null) {
      throw const HomeRemoteError('Nobody is signed in.');
    }
    if (!await _cipher.ready()) {
      throw const HomeRemoteError(
        'The encryption key is not loaded. Sign in again.',
      );
    }
    return uid;
  }

  // ── local copy ───────────────────────────────────────────────────────────

  HomeDocument _withStates(
    HomeDocument doc,
    Map<String, Map<String, dynamic>> states,
  ) {
    if (states.isEmpty) return doc;
    return doc.copyWith(
      widgets: <HomeWidget>[
        for (final HomeWidget w in doc.widgets)
          states.containsKey(w.id) ? w.copyWith(state: states[w.id]) : w,
      ],
    );
  }

  HomeDocument _withPending(HomeDocument doc) => _withStates(doc, _pending);

  void _setLocal(HomeDocument doc, int version) {
    _doc = doc;
    _version = version;
    _loaded = true;
    notifyListeners();
    unawaited(_persist());
  }

  Future<void> _persist() async {
    final String? uid = _uid;
    if (uid == null) return;
    try {
      await _writeKv(
        _key(uid),
        jsonEncode(<String, dynamic>{
          'version': _version,
          'doc': _doc.toJson(),
        }),
      );
      await _writeKv('${_key(uid)}_pending', jsonEncode(_pending));
    } catch (error) {
      if (kDebugMode) debugPrint('[home] cache write failed: $error');
    }
  }

  void _checkOwner() {
    final String? uid = _userId();
    if (uid == _uid) return;
    _generation++;
    _uid = uid;
    _doc = HomeDocument.empty;
    _version = 0;
    _pending.clear();
    _loaded = false;
    _loading = null;
    _flushTimer?.cancel();
    if (uid == null) return;
    _loading = _load(uid, _generation);
  }

  Future<void> _load(String uid, int generation) async {
    try {
      final String? raw = await _readKv(_key(uid));
      final String? rawPending = await _readKv('${_key(uid)}_pending');
      if (generation != _generation) return;
      if (raw != null) {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) {
          final Object? v = decoded['version'];
          _version = v is num ? v.toInt() : 0;
          _doc = HomeDocument.fromJson(decoded['doc']);
        }
      }
      if (rawPending != null) {
        final Object? decoded = jsonDecode(rawPending);
        if (decoded is Map) {
          decoded.forEach((Object? k, Object? v) {
            if (k is String && v is Map) {
              _pending[k] = Map<String, dynamic>.from(v);
            }
          });
          _doc = _withPending(_doc);
        }
      }
    } catch (error) {
      if (kDebugMode) debugPrint('[home] cache read failed: $error');
    }
    if (generation != _generation) return;
    _loaded = true;
    notifyListeners();
  }

  static String _key(String uid) => 'home_html_v1_$uid';

  @visibleForTesting
  static String cacheKeyFor(String uid) => _key(uid);

  @override
  void dispose() {
    _flushTimer?.cancel();
    _host?.removeListener(_onHost);
    notice.dispose();
    super.dispose();
  }
}

String? _currentUserId() {
  if (!SupabaseService.isInitialized) return null;
  return SupabaseService.auth.currentUser?.id;
}
