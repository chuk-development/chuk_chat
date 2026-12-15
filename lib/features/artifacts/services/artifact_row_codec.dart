import 'package:uuid/uuid.dart';

import 'package:chuk_chat/core/encryption/encrypted_meta.dart';
import 'package:chuk_chat/features/artifacts/models/artifact.dart';

/// What the service knows about one `artifacts` row without its content:
/// enough to resolve a handle to the row and to re-seal the row. [stamp] is
/// the row's `updated_at` exactly as read with these values (null when
/// unknown); a re-seal only lands while the row still carries it.
typedef ArtifactRowRef = ({
  String rowId,
  String handle,
  String chatId,
  String title,
  String? language,
  DateTime updatedAt,
  String? stamp,
});

/// Translation between documents, sealed metadata and database rows.
/// The row id authenticates the metadata, even on legacy re-key writes.
abstract final class ArtifactRowCodec {
  static const String table = 'artifacts';
  static final RegExp _artifactIdPattern = RegExp(r'^[A-Za-z0-9-]+$');
  static const Uuid _uuid = Uuid();

  /// Selects the rows the legacy sweep must touch: never sealed, or
  /// holding plaintext an old build wrote after the seal. Only the
  /// placeholder goes into the filter, never a handle or a title.
  static const String resealCandidateFilter =
      'encrypted_meta.is.null,'
      'title.neq.$kEncryptedPlaceholder,'
      'language.not.is.null';

  static ArtifactRowRef refOf(ArtifactDocument doc) => (
    rowId: doc.rowId,
    handle: doc.id,
    chatId: doc.chatId,
    title: doc.title,
    language: doc.language,
    updatedAt: doc.updatedAt,
    stamp: doc.updatedAtStamp,
  );

  /// The raw `updated_at` of the first row a write returned, exactly as the
  /// server sent it. Null when the write returned no row.
  static String? stampOf(List<dynamic> rows) {
    if (rows.isEmpty) return null;
    final first = rows.first;
    final stamp = first is Map ? first['updated_at'] : null;
    return stamp is String ? stamp : null;
  }

  /// Opens the `encrypted_meta` value of the `artifacts` row [rowId] (the
  /// id of the row it was read from). `meta` is null for a legacy row (no
  /// envelope). `unreadable` is true when the envelope cannot be opened or
  /// was sealed for another row — the server moved it — and such a row is
  /// treated like one sealed with another key.
  static Future<({Map<String, dynamic>? meta, bool unreadable})> decodeRowMeta(
    Object? envelope, {
    required String rowId,
  }) async {
    if (envelope is! String) return (meta: null, unreadable: false);
    try {
      final meta = await EncryptedMeta.decode(
        envelope,
        table: table,
        rowId: rowId,
      );
      return (meta: meta, unreadable: false);
    } catch (_) {
      return (meta: null, unreadable: true);
    }
  }

  /// Resolves an `artifacts` row and its opened metadata ([meta] null for a
  /// legacy row). The handle is the sealed one, else the row id (a legacy
  /// row). Title and language follow [EncryptedMeta.pick]: real plaintext —
  /// a legacy row, or an old build that wrote after the seal — wins over
  /// the sealed value. A row whose metadata cannot be opened
  /// ([metaUnreadable]) shows its row id as handle and the placeholder as
  /// title.
  static ArtifactRowRef rowRefFromRow(
    Map<String, dynamic> row, {
    required Map<String, dynamic>? meta,
    bool metaUnreadable = false,
  }) {
    final rowId = row['id'] as String;
    final sealed = metaUnreadable ? null : meta;
    final sealedHandle = sealed?['handle'];
    final handle = sealedHandle is String && sealedHandle.trim().isNotEmpty
        ? sealedHandle.trim()
        : rowId;
    final title =
        EncryptedMeta.pick(row['title'], sealed, 'title') ??
        (metaUnreadable ? kEncryptedPlaceholder : handle);
    return (
      rowId: rowId,
      handle: handle,
      chatId: row['chat_id'] as String? ?? '',
      title: title,
      language: EncryptedMeta.pick(row['language'], sealed, 'language'),
      updatedAt: _parseTimestamp(row['updated_at']),
      stamp: row['updated_at'] is String ? row['updated_at'] as String : null,
    );
  }

  /// The document for an `artifacts` row: [ArtifactDocument.id] is the
  /// handle, [ArtifactDocument.rowId] the primary key. See [rowRefFromRow].
  static ArtifactDocument documentFromRow(
    Map<String, dynamic> row, {
    required String decryptedContent,
    required Map<String, dynamic>? meta,
    bool metaUnreadable = false,
  }) {
    final ref = rowRefFromRow(row, meta: meta, metaUnreadable: metaUnreadable);
    final attachment = row['attachment_path'] as String?;
    return ArtifactDocument(
      id: ref.handle,
      rowId: ref.rowId,
      chatId: row['chat_id'] as String,
      userId: row['user_id'] as String,
      messageId: row['message_id'] as String?,
      title: ref.title,
      type: ArtifactTypeX.fromValue(row['type'] as String? ?? 'markdown'),
      language: ref.language,
      content: decryptedContent,
      version: (row['version'] as num?)?.toInt() ?? 1,
      attachmentPath: attachment?.trim().isEmpty == true ? null : attachment,
      createdAt: _parseTimestamp(row['created_at']),
      updatedAt: ref.updatedAt,
      updatedAtStamp: ref.stamp,
    );
  }

  /// Whether a row still needs a re-seal: never sealed, plaintext in
  /// `title` / `language` (an old build wrote after the seal), or a sealed
  /// row whose id still is its handle. Mirrors [resealCandidateFilter].
  /// Never true for a row whose metadata cannot be opened.
  static bool needsReseal(
    Map<String, dynamic> row, {
    required Map<String, dynamic>? meta,
    bool metaUnreadable = false,
  }) {
    if (metaUnreadable) return false;
    final envelope = row['encrypted_meta'];
    if (envelope is! String || envelope.trim().isEmpty) return true;
    if (row['title'] != kEncryptedPlaceholder) return true;
    if (row['language'] != null) return true;
    return meta?['handle'] == row['id'];
  }

  /// The row a handle or row id names: the newest row with that handle
  /// (an old build can leave two), else the row with that id.
  static ArtifactRowRef? resolveRowRef(
    Iterable<ArtifactRowRef> refs,
    String key,
  ) {
    ArtifactRowRef? newest;
    ArtifactRowRef? byRowId;
    for (final ref in refs) {
      if (ref.handle == key) {
        if (newest == null || ref.updatedAt.isAfter(newest.updatedAt)) {
          newest = ref;
        }
      } else if (ref.rowId == key) {
        byRowId = ref;
      }
    }
    return newest ?? byRowId;
  }

  /// The snapshot a re-seal works from: of the copies this device holds of
  /// one row, the one with the newest stamp. Stamps are compared, not
  /// [ArtifactRowRef.updatedAt], because only the stamp is always the
  /// server's clock. Values and stamp stay together. On a tie the earlier
  /// copy wins. Null when no copy has a stamp.
  static ArtifactRowRef? freshestRef(Iterable<ArtifactRowRef> copies) {
    ArtifactRowRef? best;
    DateTime? bestAt;
    for (final copy in copies) {
      final stamp = copy.stamp;
      if (stamp == null || stamp.isEmpty) continue;
      final at = DateTime.tryParse(stamp);
      if (best == null ||
          (at != null && (bestAt == null || at.isAfter(bestAt)))) {
        best = copy;
        bestAt = at;
      }
    }
    return best;
  }

  /// The filters of a re-seal update: the row, its owner, and the raw
  /// `updated_at` read together with the values being sealed. Any newer
  /// edit (another device, an old build) moves the stamp, so the update
  /// then matches nothing and that edit survives. A re-seal itself keeps
  /// the stamp. Null without a stamp. Never a handle, title or envelope.
  static Map<String, String>? resealFilters(
    ArtifactRowRef ref, {
    required String userId,
  }) {
    final stamp = ref.stamp;
    if (stamp == null || stamp.isEmpty) return null;
    return <String, String>{
      'id': ref.rowId,
      'user_id': userId,
      'updated_at': stamp,
    };
  }

  /// The metadata columns of a sealed row: the placeholder in `title`,
  /// null in `language`, and one envelope with handle, title and language,
  /// bound to [rowId]. [rowId] is the id the row has once the write that
  /// carries these columns has run (the new id on a re-key).
  static Future<Map<String, dynamic>> sealedMetaColumns({
    required String rowId,
    required String handle,
    required String title,
    String? language,
  }) async {
    return <String, dynamic>{
      'title': kEncryptedPlaceholder,
      'language': null,
      'encrypted_meta': await EncryptedMeta.encode(
        <String, Object?>{
          'handle': handle,
          'title': title,
          'language': language,
        },
        table: table,
        rowId: rowId,
      ),
    };
  }

  /// The insert for a new artifact: a random row id, the handle only inside
  /// the envelope. An empty title falls back to the handle.
  static Future<Map<String, dynamic>> buildInsertPayload({
    required String rowId,
    required String handle,
    required String chatId,
    required String userId,
    required String title,
    required ArtifactType type,
    required String encryptedContent,
    required DateTime now,
    String? language,
    String? messageId,
    String? attachmentPath,
  }) async {
    final timestamp = now.toUtc().toIso8601String();
    return <String, dynamic>{
      'id': rowId,
      'chat_id': chatId,
      'user_id': userId,
      'message_id': messageId,
      'type': type.value,
      'content': encryptedContent,
      'version': 1,
      'is_active': true,
      'attachment_path': attachmentPath,
      'created_at': timestamp,
      'updated_at': timestamp,
      ...await sealedMetaColumns(
        rowId: rowId,
        handle: handle,
        title: titleOrHandle(title, handle),
        language: cleanLanguage(language),
      ),
    };
  }

  /// The update that re-seals [ref]'s row. A row whose id still is its
  /// handle (legacy) also gets a random id from [newRowId], and the envelope
  /// is sealed for that new id in the same update; its versions follow
  /// through the ON UPDATE CASCADE foreign key.
  static Future<Map<String, dynamic>> buildResealUpdate(
    ArtifactRowRef ref, {
    String Function()? newRowId,
  }) async {
    final rekeyedTo = ref.rowId == ref.handle ? (newRowId ?? _uuid.v4)() : null;
    return <String, dynamic>{
      'id': ?rekeyedTo,
      ...await sealedMetaColumns(
        rowId: rekeyedTo ?? ref.rowId,
        handle: ref.handle,
        title: ref.title,
        language: ref.language,
      ),
    };
  }

  /// Whether [id] is a valid handle (the AI-facing artifact id).
  static bool isValidHandle(String id) =>
      _artifactIdPattern.hasMatch(id.trim());

  static String titleOrHandle(String title, String handle) =>
      title.trim().isEmpty ? handle : title.trim();

  static String? cleanLanguage(String? language) {
    final trimmed = language?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static DateTime _parseTimestamp(Object? raw) =>
      DateTime.tryParse(raw is String ? raw : '') ?? DateTime.now().toUtc();

  static void validateArtifactId(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) {
      throw StateError('artifact_id is required.');
    }
    if (!isValidHandle(trimmed)) {
      throw StateError(
        'Invalid artifact_id. Use only letters, numbers, and hyphens.',
      );
    }
  }
}
