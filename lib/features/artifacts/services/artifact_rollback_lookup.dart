import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/artifacts/services/artifact_row_codec.dart';

typedef _ChatTime = ({String chatId, DateTime time});

/// Match discarded messages to version rows without touching editor state.
abstract final class ArtifactRollbackLookup {
  static _ChatTime? _chatTime(Map<String, dynamic> row) {
    final id = row['chat_id'];
    final rawTime = row['created_at'];
    if (id is! String || id.trim().isEmpty || rawTime is! String) return null;
    final time = DateTime.tryParse(rawTime)?.toUtc();
    return time == null ? null : (chatId: id.trim(), time: time);
  }

  static Map<String, List<Map<String, dynamic>>> groupByRow(
    Iterable<dynamic> rows,
  ) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw as Map);
      final id = row['artifact_id'];
      if (id is! String || id.trim().isEmpty) continue;
      grouped.putIfAbsent(id.trim(), () => []).add(row);
    }
    return grouped;
  }

  /// Pure helper extracted for testing. Given a sorted-by-version snapshot
  /// list and the set of versions to discard, returns the latest version
  /// number that survives the rollback (or `null` if nothing remains).
  ///
  /// `snapshots` may be in any order — the helper picks the highest
  /// non-discarded version. Exposed for unit tests so the rollback's
  /// "find the latest remaining version" decision stays covered without
  /// requiring a live Supabase backend.
  static int? latestRemainingVersion({
    required List<int> snapshotVersions,
    required Set<int> discardedVersions,
  }) {
    int? best;
    for (final v in snapshotVersions) {
      if (discardedVersions.contains(v)) continue;
      if (best == null || v > best) best = v;
    }
    return best;
  }

  /// Pure helper: given a set of stamped artifact rows (each `{chat_id,
  /// created_at}`) belonging to discarded messages, compute a list of
  /// `(chatId, start, end?)` bracket windows by pairing each discarded
  /// stamp with the next chronologically-later stamped event in the same
  /// chat (drawn from [nextStampedEvents]). When no later event exists,
  /// the bracket is open-ended (`end == null`, treated as "now" by the
  /// caller).
  ///
  /// Inputs may be in any order. Output windows are de-duplicated by
  /// `(chatId, start)` so calling with overlapping discarded stamps does
  /// not produce double work. Exposed for unit tests.
  ///
  /// Both [discardedStamps] and [nextStampedEvents] entries must contain
  /// `chat_id` (String) and `created_at` (ISO-8601 String). Entries with
  /// missing / malformed fields are skipped.
  static List<({String chatId, DateTime start, DateTime? end})>
  computeOrphanBrackets({
    required List<Map<String, dynamic>> discardedStamps,
    required List<Map<String, dynamic>> nextStampedEvents,
  }) {
    // Group next-events by chat for fast "first event strictly after X" lookup.
    final eventsByChat = <String, List<DateTime>>{};
    for (final row in nextStampedEvents) {
      final stamp = _chatTime(row);
      if (stamp == null) continue;
      eventsByChat.putIfAbsent(stamp.chatId, () => []).add(stamp.time);
    }
    for (final list in eventsByChat.values) {
      list.sort();
    }

    final brackets = <({String chatId, DateTime start, DateTime? end})>[];
    final seen = <_ChatTime>{};
    for (final row in discardedStamps) {
      final stamp = _chatTime(row);
      if (stamp == null || !seen.add(stamp)) continue;
      final (chatId: chatId, time: start) = stamp;

      // Find the first stamped event in the same chat that is strictly
      // AFTER `start`. Linear scan — the per-chat lists are small.
      DateTime? end;
      final chatEvents = eventsByChat[chatId];
      if (chatEvents != null) {
        for (final ts in chatEvents) {
          if (ts.isAfter(start)) {
            end = ts;
            break;
          }
        }
      }

      brackets.add((chatId: chatId, start: start, end: end));
    }
    return brackets;
  }

  /// Pure helper: filters [candidateSnapshots] (each `{message_id,
  /// chat_id, created_at}`) down to ONLY rows whose `message_id IS NULL`
  /// AND that fall inside one of the [brackets] for the matching chat.
  /// A snapshot at `t` is in-window when `bracket.start <= t < bracket.end`
  /// (or `bracket.start <= t` when `bracket.end == null` — open-ended).
  ///
  /// The `message_id IS NULL` guard is the load-bearing safety check:
  /// the fallback must NEVER roll back a row stamped to a different
  /// (live) message just because it shares the chat / timestamp range.
  static List<Map<String, dynamic>> filterOrphanSnapshotsInBrackets({
    required List<Map<String, dynamic>> candidateSnapshots,
    required List<({String chatId, DateTime start, DateTime? end})> brackets,
  }) {
    if (candidateSnapshots.isEmpty || brackets.isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    // Index brackets by chat_id.
    final bracketsByChat = <String, List<({DateTime start, DateTime? end})>>{};
    for (final b in brackets) {
      bracketsByChat.putIfAbsent(b.chatId, () => []).add((
        start: b.start,
        end: b.end,
      ));
    }

    final matched = <Map<String, dynamic>>[];
    for (final row in candidateSnapshots) {
      // Safety guard: only un-stamped rows are eligible. A stamped row
      // belongs to a live message — never roll it back via this path.
      final stamp = row['message_id'];
      if (stamp != null && stamp.toString().trim().isNotEmpty) continue;

      final position = _chatTime(row);
      if (position == null) continue;
      final (chatId: chatId, time: ts) = position;

      final chatBrackets = bracketsByChat[chatId];
      if (chatBrackets == null) continue;

      bool inWindow = false;
      for (final b in chatBrackets) {
        final start = b.start;
        final end = b.end;
        final atOrAfterStart = !ts.isBefore(start); // ts >= start
        if (!atOrAfterStart) continue;
        if (end == null || ts.isBefore(end)) {
          inWindow = true;
          break;
        }
      }
      if (inWindow) matched.add(row);
    }
    return matched;
  }

  /// Looks up legacy / un-stamped `artifact_versions` rows that belong to
  /// the discarded messages by translating each [messageIds] into a
  /// `(chat_id, created_at)` bracket via the `artifacts` table (which
  /// stamps `message_id` on create from day one of the feature), then
  /// scanning for `message_id IS NULL` snapshot rows in those windows.
  ///
  /// Returns a map `artifact_id -> [snapshot rows]` shaped exactly like
  /// the primary `message_id IN (...)` lookup so the rest of the
  /// rollback pipeline doesn't have to branch.
  ///
  /// Best-effort: any PostgREST failure short-circuits to an empty map
  /// rather than aborting the resend flow.
  static Future<Map<String, List<Map<String, dynamic>>>> findOrphans({
    required List<String> messageIds,
    required String userId,
    required bool Function(
      PostgrestException error, {
      required String operation,
    })
    onSchemaError,
    required String versionsTable,
  }) async {
    if (messageIds.isEmpty) return const {};

    // Step 1: look up which artifacts were created by the discarded
    // messages. `artifacts.message_id` has been populated from day one
    // of the message-id feature, so even if `artifact_versions.message_id`
    // is NULL for old snapshots, we can usually still find the parent
    // artifact's chat + creation time.
    final List discardedArtifactRows;
    try {
      discardedArtifactRows = await SupabaseService.client
          .from(ArtifactRowCodec.table)
          .select('id, chat_id, created_at, message_id')
          .inFilter('message_id', messageIds)
          .eq('user_id', userId);
    } on PostgrestException catch (error) {
      if (onSchemaError(
        error,
        operation: 'rollbackArtifactsForMessages(fallback artifacts)',
      )) {
        return const {};
      }
      if (kDebugMode) {
        debugPrint(
          '[rollbackArtifactsForMessages] fallback artifacts query failed: '
          '$error',
        );
      }
      return const {};
    }

    final discardedStamps = discardedArtifactRows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
    if (discardedStamps.isEmpty) return const {};

    final chatIds = discardedStamps
        .map((row) => (row['chat_id'] as String?)?.trim())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (chatIds.isEmpty) return const {};

    // Step 2: pull the upper bracket bounds — any stamped event in the
    // same chats whose message_id is OUTSIDE the discarded set. The
    // earliest such event AFTER a discarded stamp is the bracket end.
    // We deliberately also pull versions (not just artifact creates) so
    // a later rewrite by a different message closes the window early.
    final List stampedEventRows;
    try {
      stampedEventRows = await SupabaseService.client
          .from(versionsTable)
          .select('chat_id, created_at, message_id')
          .inFilter('chat_id', chatIds)
          .eq('user_id', userId)
          .not('message_id', 'is', null);
    } on PostgrestException catch (error) {
      if (onSchemaError(
        error,
        operation: 'rollbackArtifactsForMessages(fallback events)',
      )) {
        return const {};
      }
      if (kDebugMode) {
        debugPrint(
          '[rollbackArtifactsForMessages] fallback events query failed: '
          '$error',
        );
      }
      return const {};
    }

    final discardedSet = messageIds.toSet();
    final nextStampedEvents = stampedEventRows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .where((row) {
          final stamp = (row['message_id'] as String?)?.trim();
          return stamp != null &&
              stamp.isNotEmpty &&
              !discardedSet.contains(stamp);
        })
        .toList(growable: false);

    final brackets = computeOrphanBrackets(
      discardedStamps: discardedStamps,
      nextStampedEvents: nextStampedEvents,
    );
    if (brackets.isEmpty) return const {};

    // Step 3: pull every NULL-stamp snapshot in the affected chats and
    // filter to those inside a bracket window.
    final List candidateRows;
    try {
      candidateRows = await SupabaseService.client
          .from(versionsTable)
          .select('id, artifact_id, version, chat_id, created_at, message_id')
          .inFilter('chat_id', chatIds)
          .eq('user_id', userId)
          .filter('message_id', 'is', null);
    } on PostgrestException catch (error) {
      if (onSchemaError(
        error,
        operation: 'rollbackArtifactsForMessages(fallback candidates)',
      )) {
        return const {};
      }
      if (kDebugMode) {
        debugPrint(
          '[rollbackArtifactsForMessages] fallback candidates query failed: '
          '$error',
        );
      }
      return const {};
    }

    final candidateSnapshots = candidateRows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);

    final orphanMatches = filterOrphanSnapshotsInBrackets(
      candidateSnapshots: candidateSnapshots,
      brackets: brackets,
    );
    return groupByRow(orphanMatches);
  }
}
