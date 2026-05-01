import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_service.dart';
import '../services/api_service.dart';
import '../storage/session_item.dart';
import '../storage/session_storage_service.dart';
import 'transcription_repository.dart';

/// Single source of truth for session persistence.
///
/// Mirrors [TranscriptionRepository] in shape: Hive is authoritative for the
/// UI; Supabase is the cross-device store. Difference: writes go through the
/// FastAPI backend (which holds the lifecycle + AI title logic), while reads
/// can come direct from Supabase for speed.
class SessionRepository {
  SessionRepository._();
  static final SessionRepository instance = SessionRepository._();

  static const String _table = 'sessions';

  SessionStorageService get _local => SessionStorageService.instance;
  AuthService get _auth => AuthService.instance;
  SupabaseClient get _supabase => Supabase.instance.client;

  ApiService _api() => ApiService();

  String? _accessToken() =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  // ---- writes (via backend) -------------------------------------------------

  /// Create a new open session, or adopt the user's existing open one if
  /// the server returns 409. Always writes the resulting record to Hive
  /// before returning.
  Future<SessionItem> createOrAdoptOpen({String? category}) async {
    final token = _accessToken();
    if (token == null) {
      throw StateError('Not signed in');
    }
    final api = _api();
    try {
      final result =
          await api.createSession(accessToken: token, category: category);
      final item = _fromDto(result.session);
      await _local.save(item);
      return item;
    } finally {
      api.dispose();
    }
  }

  /// Close the session (idempotent on server). Updates local copy with the
  /// returned title + closed_at.
  Future<SessionItem> close(String sessionId) async {
    final token = _accessToken();
    if (token == null) {
      throw StateError('Not signed in');
    }
    final api = _api();
    try {
      final dto =
          await api.closeSession(sessionId: sessionId, accessToken: token);
      final item = _fromDto(dto);
      await _local.save(item);
      return item;
    } finally {
      api.dispose();
    }
  }

  // ---- delete ---------------------------------------------------------------

  /// Permanently delete a session and ALL its transcriptions. Cascades to
  /// both Supabase and the local Hive cache. Idempotent — safe to call on
  /// a session that's already gone.
  ///
  /// If the deleted session was currently active, clears the active id so
  /// the recorder UI returns to a clean state.
  Future<void> delete(String sessionId) async {
    // 1. Wipe all transcriptions linked to this session FIRST. Doing this
    //    before deleting the session row means even if the session-row
    //    delete fails, no orphaned transcripts remain.
    await TranscriptionRepository.instance.deleteAllForSession(sessionId);

    // 2. Delete the session row from Supabase. RLS scopes to current user.
    final userId = _auth.currentUserId;
    if (userId != null) {
      try {
        await _supabase
            .from(_table)
            .delete()
            .eq('id', sessionId)
            .eq('user_id', userId);
      } catch (e) {
        debugPrint('Cloud session delete failed for $sessionId: $e');
        // Continue — local cleanup still runs.
      }
    }

    // 3. Remove from local Hive.
    await _local.delete(sessionId);

    // 4. If this was the user's active (open) session, clear the flag so
    //    the recorder screen resets and won't try to record into a ghost
    //    session.
    if (_local.activeSessionId == sessionId) {
      await _local.setActiveSessionId(null);
    }
  }

  // ---- reads (direct Supabase, with backend fallback) -----------------------

  /// Pull all sessions for the current user → write into Hive.
  /// Best-effort: any single failure is swallowed so the app stays usable
  /// offline. Returns the rows that were synced.
  Future<List<SessionItem>> sync() async {
    final userId = _auth.currentUserId;
    if (userId == null) return const [];

    final List<dynamic> rows;
    try {
      rows = await _supabase
          .from(_table)
          .select()
          .eq('user_id', userId)
          .order('updated_at', ascending: false);
    } catch (e) {
      debugPrint('Session sync pull failed: $e');
      return const [];
    }

    final synced = <SessionItem>[];
    for (final raw in rows) {
      final row = raw as Map<String, dynamic>;
      final remote = _fromRow(row);
      final local = _local.byId(remote.id);
      if (local == null || remote.updatedAt.isAfter(local.updatedAt)) {
        await _local.save(remote);
      }
      synced.add(remote);
    }
    return synced;
  }

  /// Find the user's currently-open session, if any. Used at cold start to
  /// reconcile the cached active-session id with server truth.
  Future<SessionItem?> findOpenForCurrentUser() async {
    final userId = _auth.currentUserId;
    if (userId == null) return null;
    try {
      final rows = await _supabase
          .from(_table)
          .select()
          .eq('user_id', userId)
          .filter('closed_at', 'is', null)
          .limit(1);
      if (rows.isEmpty) return null;
      final remote = _fromRow(rows.first);
      await _local.save(remote);
      return remote;
    } catch (e) {
      debugPrint('findOpenForCurrentUser failed: $e');
      return null;
    }
  }

  // ---- mapping --------------------------------------------------------------

  SessionItem _fromDto(SessionDto dto) => SessionItem(
        id: dto.id,
        userId: dto.userId,
        createdAt: dto.createdAt,
        updatedAt: dto.updatedAt,
        title: dto.title,
        category: dto.category,
        closedAt: dto.closedAt,
      );

  SessionItem _fromRow(Map<String, dynamic> row) => SessionItem(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        updatedAt: DateTime.parse(row['updated_at'] as String),
        title: row['title'] as String?,
        category: row['category'] as String?,
        closedAt: row['closed_at'] == null
            ? null
            : DateTime.parse(row['closed_at'] as String),
      );
}
