import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_service.dart';
import '../storage/storage_service.dart';
import '../storage/transcription_item.dart';

/// Outcome of a [TranscriptionRepository.save].
enum SaveOutcome {
  /// Written to Hive and pushed to Supabase successfully.
  syncedToCloud,

  /// Written to Hive only — cloud push failed (offline, RLS, etc.). Will be
  /// retried automatically on the next [TranscriptionRepository.sync].
  localOnly,
}

/// Single source of truth for transcription persistence.
/// Local Hive is authoritative for the UI; Supabase is the cross-device store.
class TranscriptionRepository {
  TranscriptionRepository._();
  static final TranscriptionRepository instance = TranscriptionRepository._();

  static const String _table = 'transcriptions';

  StorageService get _local => StorageService.instance;
  AuthService get _auth => AuthService.instance;
  SupabaseClient get _supabase => Supabase.instance.client;

  // ---- save -----------------------------------------------------------------

  /// Persist locally first (always succeeds), then push to cloud (best-effort).
  /// Returns [SaveOutcome.localOnly] if the cloud push fails — the caller can
  /// surface accurate UX text. The next [sync] will recover the local-only row.
  Future<SaveOutcome> save(TranscriptionItem item) async {
    await _local.save(item);
    try {
      await _supabase.from(_table).upsert(_toRow(item));
      return SaveOutcome.syncedToCloud;
    } catch (e) {
      debugPrint('Cloud upsert failed (will retry on next sync): $e');
      return SaveOutcome.localOnly;
    }
  }

  // ---- sync -----------------------------------------------------------------

  /// Re-entry guard: concurrent callers all await the same in-flight sync.
  /// (AuthGate.initState and HistoryScreen.initState both fire on cold start.)
  Future<void>? _ongoingSync;

  /// Pull cloud rows for the current user → write into Hive when newer or
  /// missing. Then push any local-only rows for this user.
  /// Best-effort: any single failure is logged and swallowed so the app
  /// stays usable offline.
  Future<void> sync() {
    return _ongoingSync ??= _doSync().whenComplete(() => _ongoingSync = null);
  }

  Future<void> _doSync() async {
    final userId = _auth.currentUserId;
    if (userId == null) return;

    final List<dynamic> rows;
    try {
      rows = await _supabase
          .from(_table)
          .select()
          .eq('user_id', userId)
          .order('updated_at', ascending: false);
    } catch (e) {
      debugPrint('Sync pull failed: $e');
      return;
    }

    final remoteIds = <String>{};
    for (final raw in rows) {
      final row = raw as Map<String, dynamic>;
      final remote = _fromRow(row);
      remoteIds.add(remote.id);

      final local = _local.byId(remote.id);
      if (local == null) {
        await _local.save(remote);
        continue;
      }
      if (remote.updatedAt.isAfter(local.updatedAt)) {
        // The cloud schema currently does NOT carry diarization fields
        // (mode / segments / speakerCount). The Postgres `set_updated_at`
        // trigger guarantees `updated_at` will diverge after any UPDATE,
        // so a naive overwrite would clobber a local diarized row's
        // segments. Preserve local-only fields explicitly here.
        final merged = TranscriptionItem(
          id: remote.id,
          text: remote.text,
          createdAt: remote.createdAt,
          updatedAt: remote.updatedAt,
          userId: remote.userId,
          title: remote.title,
          sessionId: remote.sessionId,
          mode: local.mode,
          segments: local.segments,
          speakerCount: local.speakerCount,
        );
        await _local.save(merged);
      }
    }

    // Push: any local rows belonging to this user that the cloud doesn't have.
    for (final local in _local.allForUser(userId)) {
      if (!remoteIds.contains(local.id)) {
        try {
          await _supabase.from(_table).upsert(_toRow(local));
        } catch (e) {
          debugPrint('Sync push failed for ${local.id}: $e');
        }
      }
    }
  }

  // ---- delete ---------------------------------------------------------------

  /// Delete every transcription belonging to [sessionId] for the current user.
  /// Cloud delete first (best-effort — RLS scopes the query); local Hive
  /// rows are removed second so the UI updates even if the network call
  /// fails. Caller is expected to ensure the user actually owns the session.
  Future<void> deleteAllForSession(String sessionId) async {
    final userId = _auth.currentUserId;
    if (userId == null) return;

    try {
      await _supabase
          .from(_table)
          .delete()
          .eq('session_id', sessionId)
          .eq('user_id', userId);
    } catch (e) {
      debugPrint('Cloud transcription delete failed for $sessionId: $e');
      // Don't bail — still purge local rows so the UI is consistent.
    }

    final ids = _local
        .allForUser(userId)
        .where((t) => t.sessionId == sessionId)
        .map((t) => t.id)
        .toList(growable: false);
    for (final id in ids) {
      await _local.delete(id);
    }
  }

  // ---- mapping --------------------------------------------------------------

  Map<String, dynamic> _toRow(TranscriptionItem item) => {
        'id': item.id,
        'user_id': item.userId,
        'text': item.text,
        'title': item.title,
        'session_id': item.sessionId,
        'created_at': item.createdAt.toUtc().toIso8601String(),
        'updated_at': item.updatedAt.toUtc().toIso8601String(),
      };

  TranscriptionItem _fromRow(Map<String, dynamic> row) => TranscriptionItem(
        id: row['id'] as String,
        text: row['text'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        updatedAt: DateTime.parse(row['updated_at'] as String),
        userId: row['user_id'] as String,
        title: row['title'] as String?,
        sessionId: row['session_id'] as String?,
      );
}
