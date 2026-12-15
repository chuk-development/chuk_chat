import 'package:chuk_chat/features/artifacts/models/artifact.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_row_codec.dart';

/// Per-account documents, version history and handle index. A loose
/// document never counts as a complete list for its chat.
final class ArtifactCache {
  final Map<String, List<ArtifactDocument>> _cacheByChatId =
      <String, List<ArtifactDocument>>{};

  /// Documents fetched one by one ([loadArtifactById], create, rewrite) for
  /// a chat whose list is not cached, keyed by row id. Kept out of
  /// [_cacheByChatId] so a partial list never stands in for a chat's full
  /// one: the next [loadArtifactsForChat] still fetches every row.
  final Map<String, ArtifactDocument> _looseDocs = <String, ArtifactDocument>{};

  /// Version history, keyed by row id.
  final Map<String, List<ArtifactVersionSnapshot>> versionsByRowId =
      <String, List<ArtifactVersionSnapshot>>{};

  /// Every active row of the signed-in user, keyed by row id, without
  /// content. Resolves handles that are not in the document caches. Null
  /// until first needed; kept current by this device's own writes.
  Map<String, ArtifactRowRef>? indexByRowId;

  /// When [indexByRowId] was built. Null marks it stale: the next handle
  /// that misses it rebuilds it.
  DateTime? _indexBuiltAt;

  /// Row ids this session moved (legacy id → UUID), so a copy that still
  /// carries the old one (e.g. the active document) matches its row.
  final Map<String, String> _rowIdRemap = <String, String>{};

  /// Row ids queued for, or done with, a re-seal in this session.
  final Set<String> resealSeen = <String>{};

  void clearDocuments() {
    _cacheByChatId.clear();
    _looseDocs.clear();
    versionsByRowId.clear();
    indexByRowId = null;
    _indexBuiltAt = null;
  }

  void clear() {
    clearDocuments();
    _rowIdRemap.clear();
    resealSeen.clear();
  }

  List<ArtifactDocument>? chat(String id) {
    final docs = _cacheByChatId[id];
    return docs == null ? null : List.of(docs);
  }

  void forgetChat(String id) => _cacheByChatId.remove(id);

  void storeChat(String chatId, List<ArtifactDocument> docs) {
    _cacheByChatId[chatId] = List.of(docs);
    _looseDocs.removeWhere((_, doc) => doc.chatId == chatId);
    indexDocuments(docs);
  }

  void installIndex(Map<String, ArtifactRowRef> refs) {
    indexByRowId = refs;
    _indexBuiltAt = DateTime.now();
  }

  /// Drops every cached copy of [rowId]: chat lists, loose documents,
  /// version history and its index entry. Returns the chats whose cached
  /// list contained it.
  Set<String> remove(String rowId) {
    final chats = <String>{};
    for (final entry in _cacheByChatId.entries) {
      final before = entry.value.length;
      entry.value.removeWhere((doc) => doc.rowId == rowId);
      if (entry.value.length != before) chats.add(entry.key);
    }
    _looseDocs.remove(rowId);
    versionsByRowId.remove(rowId);
    indexByRowId?.remove(rowId);
    return chats;
  }

  /// Puts [doc] into its chat's cached list, replacing the copy with the
  /// same row id. When that list is not loaded, the document is kept on its
  /// own ([_looseDocs]) so it never stands in for the whole chat.
  void put(ArtifactDocument doc) {
    indexDocuments([doc]);
    final chatDocs = _cacheByChatId[doc.chatId];
    if (chatDocs == null) {
      _looseDocs[doc.rowId] = doc;
      return;
    }
    _looseDocs.remove(doc.rowId);
    final existing = List<ArtifactDocument>.from(chatDocs);
    existing.removeWhere((item) => item.rowId == doc.rowId);
    existing.insert(0, doc);
    existing.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _cacheByChatId[doc.chatId] = existing;
  }

  Iterable<ArtifactDocument> documents() sync* {
    for (final docs in _cacheByChatId.values) {
      yield* docs;
    }
    yield* _looseDocs.values;
  }

  /// A cached document for [key]: the newest one with that handle, else the
  /// one with that row id.
  ArtifactDocument? find(String key) {
    if (key.isEmpty) return null;
    final rowId = canonicalRowId(key);
    ArtifactDocument? byHandle;
    ArtifactDocument? byRowId;
    for (final doc in documents()) {
      if (doc.id == key) {
        if (byHandle == null || doc.updatedAt.isAfter(byHandle.updatedAt)) {
          byHandle = doc;
        }
      } else if (doc.rowId == rowId) {
        byRowId ??= doc;
      }
    }
    return byHandle ?? byRowId;
  }

  ArtifactDocument? findByRowId(String rowId) {
    final canonical = canonicalRowId(rowId);
    for (final doc in documents()) {
      if (doc.rowId == canonical) return doc;
    }
    return null;
  }

  /// Writes fresh documents into the index, when it exists. A missing index
  /// is built from the server when first needed.
  void indexDocuments(Iterable<ArtifactDocument> docs) {
    final index = indexByRowId;
    if (index == null) return;
    for (final doc in docs) {
      index[doc.rowId] = ArtifactRowCodec.refOf(doc);
    }
  }

  bool indexOlderThan(Duration age) {
    final builtAt = _indexBuiltAt;
    return builtAt == null || DateTime.now().difference(builtAt) > age;
  }

  /// Drops a row this device holds stale data about and marks the index
  /// stale, so the next miss rebuilds it. Returns the chats whose cached
  /// list held the row.
  Set<String> forget(String rowId) {
    final chats = remove(rowId);
    _indexBuiltAt = null;
    return chats;
  }

  /// Moves every cached copy of a row to its new id.
  void rekey(String oldRowId, String newRowId) {
    _rowIdRemap[oldRowId] = newRowId;
    resealSeen.add(newRowId);
    for (final docs in _cacheByChatId.values) {
      for (var i = 0; i < docs.length; i++) {
        if (docs[i].rowId == oldRowId) {
          docs[i] = docs[i].copyWith(rowId: newRowId);
        }
      }
    }
    final loose = _looseDocs.remove(oldRowId);
    if (loose != null) {
      _looseDocs[newRowId] = loose.copyWith(rowId: newRowId);
    }
    final versions = versionsByRowId.remove(oldRowId);
    if (versions != null) {
      versionsByRowId[newRowId] = versions;
    }
    final index = indexByRowId;
    final ref = index?.remove(oldRowId);
    if (index != null && ref != null) {
      index[newRowId] = (
        rowId: newRowId,
        handle: ref.handle,
        chatId: ref.chatId,
        title: ref.title,
        language: ref.language,
        updatedAt: ref.updatedAt,
        // A re-seal keeps the row's stamp (see the migration's trigger).
        stamp: ref.stamp,
      );
    }
  }

  /// Follows the re-keys of this session, so a stale row id finds its row.
  String canonicalRowId(String rowId) {
    var current = rowId;
    for (var hops = 0; hops < 4; hops++) {
      final next = _rowIdRemap[current];
      if (next == null) break;
      current = next;
    }
    return current;
  }

  bool isSameRow(ArtifactDocument doc, String rowId) =>
      canonicalRowId(doc.rowId) == canonicalRowId(rowId);
}
