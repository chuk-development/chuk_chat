// lib/features/office/storage/office_document_index.dart
//
// The host's list of Office documents it can open: id, editor, title and
// the document keys (docs/OFFICE.md, "Keys").
//
// The keys are secrets. They never go to SharedPreferences and never to a
// log. At rest the whole list is one blob sealed with the user's chat key
// (EncryptionService.encrypt, AES-256-GCM), in the SQLite kv_cache under
// `office_index_v1_<user id>`. Without an unlocked chat key (signed out,
// the debug entry) the list lives in memory only. On the web nothing is
// written: the web cache is SharedPreferences.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/chat/storage/local_chat_cache_service.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';

/// One document the host can open.
class OfficeDocumentRef {
  const OfficeDocumentRef({
    required this.docId,
    required this.app,
    required this.keys,
    this.title,
    this.openedAt,
  });

  final String docId;
  final OfficeApp app;
  final OfficeDocKeys keys;
  final String? title;
  final DateTime? openedAt;

  OfficeDocumentRef copyWith({String? title, DateTime? openedAt}) =>
      OfficeDocumentRef(
        docId: docId,
        app: app,
        keys: keys,
        title: title ?? this.title,
        openedAt: openedAt ?? this.openedAt,
      );

  /// The bridge command that opens this document.
  OfficeCommand toOpenCommand() => OfficeCommand.openDocument(
    docId: docId,
    app: app,
    keys: keys,
    title: title,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'docId': docId,
    'app': app.name,
    'keys': keys.toJson(),
    if (title != null) 'title': title,
    if (openedAt != null) 'openedAt': openedAt?.toUtc().toIso8601String(),
  };

  static OfficeDocumentRef? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? docId = json['docId'];
    final OfficeApp? app = OfficeApp.tryParse(json['app']);
    final OfficeDocKeys? keys = OfficeDocKeys.fromJson(json['keys']);
    if (docId is! String || docId.isEmpty || app == null || keys == null) {
      return null;
    }
    final Object? title = json['title'];
    final Object? openedAt = json['openedAt'];
    return OfficeDocumentRef(
      docId: docId,
      app: app,
      keys: keys,
      title: title is String ? title : null,
      openedAt: openedAt is String ? DateTime.tryParse(openedAt) : null,
    );
  }

  @override
  String toString() => 'OfficeDocumentRef(${app.name}, <redacted>)';
}

/// Plain key-value storage for the sealed blob.
abstract interface class OfficeIndexStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Seals and opens the blob.
abstract interface class OfficeIndexCipher {
  /// False when there is no key to seal with: the index stays in memory.
  bool get ready;
  Future<String> seal(String plaintext);
  Future<String> open(String sealed);
}

class _KvStore implements OfficeIndexStore {
  const _KvStore();

  @override
  Future<String?> read(String key) => LocalChatCacheService.kvGet(key);

  @override
  Future<void> write(String key, String value) =>
      LocalChatCacheService.kvSet(key, value);

  @override
  Future<void> delete(String key) => LocalChatCacheService.kvDelete(key);
}

class _ChatKeyCipher implements OfficeIndexCipher {
  const _ChatKeyCipher();

  @override
  bool get ready => EncryptionService.hasKey;

  @override
  Future<String> seal(String plaintext) => EncryptionService.encrypt(plaintext);

  @override
  Future<String> open(String sealed) => EncryptionService.decrypt(sealed);
}

class OfficeDocumentIndex {
  OfficeDocumentIndex({
    required this.userId,
    OfficeIndexStore? store,
    OfficeIndexCipher? cipher,
    bool persist = !kIsWeb,
  }) : _store = store ?? const _KvStore(),
       _cipher = cipher ?? const _ChatKeyCipher(),
       _persist = persist && userId != null;

  /// The signed-in user, or null (memory only).
  final String? userId;
  final OfficeIndexStore _store;
  final OfficeIndexCipher _cipher;
  final bool _persist;

  final Map<String, OfficeDocumentRef> _docs = <String, OfficeDocumentRef>{};
  Future<void>? _loading;
  Future<void> _writes = Future<void>.value();

  static String storageKeyFor(String userId) => 'office_index_v1_$userId';

  /// The documents, newest first. Call [load] before.
  List<OfficeDocumentRef> get documents {
    final List<OfficeDocumentRef> list = _docs.values.toList();
    list.sort((OfficeDocumentRef a, OfficeDocumentRef b) {
      final DateTime epoch = DateTime.fromMillisecondsSinceEpoch(0);
      return (b.openedAt ?? epoch).compareTo(a.openedAt ?? epoch);
    });
    return list;
  }

  OfficeDocumentRef? lookup(String docId) => _docs[docId];

  /// Reads the sealed list once. A blob that cannot be opened (other key,
  /// broken data) is ignored, not deleted: a later key may open it.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final String? uid = userId;
    if (!_persist || uid == null || !_cipher.ready) return;
    try {
      final String? sealed = await _store.read(storageKeyFor(uid));
      if (sealed == null || sealed.isEmpty) return;
      final Object? decoded = jsonDecode(await _cipher.open(sealed));
      if (decoded is! Map || decoded['format'] != 1) return;
      final Object? docs = decoded['docs'];
      if (docs is! List) return;
      for (final Object? entry in docs) {
        final OfficeDocumentRef? ref = OfficeDocumentRef.fromJson(entry);
        if (ref != null) _docs.putIfAbsent(ref.docId, () => ref);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[office] index read failed: ${e.runtimeType}');
      }
    }
  }

  /// Adds or updates a document and writes the list.
  Future<void> remember(OfficeDocumentRef ref) async {
    await load();
    final OfficeDocumentRef? old = _docs[ref.docId];
    _docs[ref.docId] = ref.copyWith(
      title: ref.title ?? old?.title,
      openedAt: ref.openedAt ?? DateTime.now(),
    );
    await _save();
  }

  /// Keeps a document the page reported (`documentKeys`): new keys or a
  /// new title are written, the time it was last opened stays. No write
  /// when nothing changed.
  Future<void> rememberKeys(OfficeDocumentRef ref) async {
    await load();
    final OfficeDocumentRef? old = _docs[ref.docId];
    final String? given = ref.title;
    final String? title = (given == null || given.isEmpty) ? old?.title : given;
    if (old != null &&
        old.app == ref.app &&
        old.keys == ref.keys &&
        old.title == title) {
      return;
    }
    _docs[ref.docId] = OfficeDocumentRef(
      docId: ref.docId,
      app: ref.app,
      keys: ref.keys,
      title: title,
      openedAt: old?.openedAt ?? ref.openedAt,
    );
    await _save();
  }

  /// Updates only the title (the page reported a rename).
  Future<void> rename(String docId, String title) async {
    await load();
    final OfficeDocumentRef? old = _docs[docId];
    if (old == null || old.title == title) return;
    _docs[docId] = old.copyWith(title: title);
    await _save();
  }

  Future<void> forget(String docId) async {
    await load();
    if (_docs.remove(docId) == null) return;
    await _save();
  }

  Future<void> _save() {
    final String? uid = userId;
    if (!_persist || uid == null || !_cipher.ready) return Future<void>.value();
    final String json = jsonEncode(<String, Object?>{
      'format': 1,
      'docs': <Object?>[
        for (final OfficeDocumentRef d in documents) d.toJson(),
      ],
    });
    // One write at a time, in order: the last list wins.
    return _writes = _writes.then((_) async {
      try {
        if (_docs.isEmpty) {
          await _store.delete(storageKeyFor(uid));
        } else {
          await _store.write(storageKeyFor(uid), await _cipher.seal(json));
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[office] index write failed: ${e.runtimeType}');
        }
      }
    });
  }
}
