import 'package:flutter/foundation.dart';

import '../auth/auth_service.dart';
import '../data/session_repository.dart';
import '../storage/session_storage_service.dart';

/// Tracks "the user's currently-open session id" with offline-first semantics.
///
/// Persistence: the id lives in Hive (`app_state` box) so it survives app
/// restart and force-quit. On cold start, [reconcileWithServer] queries
/// Supabase for any session where `closed_at IS NULL` and adopts it — that
/// way a force-quit mid-session is recoverable.
///
/// Reactivity: [activeId] is a [ValueListenable<String?>] backed by the Hive
/// box, so widgets can rebuild via `ValueListenableBuilder` without manual
/// notifier wiring.
class ActiveSessionService {
  ActiveSessionService._();
  static final ActiveSessionService instance = ActiveSessionService._();

  SessionStorageService get _storage => SessionStorageService.instance;
  AuthService get _auth => AuthService.instance;

  /// Listenable<String?> — emits whenever the active session id changes.
  /// Widgets should read [SessionStorageService.activeSessionId] in builders.
  ValueListenable get listenable => _storage.activeSessionListenable();

  String? get activeId => _storage.activeSessionId;

  Future<void> setActiveId(String? id) => _storage.setActiveSessionId(id);

  /// Returns the current active session id, creating one server-side if none
  /// exists locally. Handles the 409 case (server already has an open one)
  /// by adopting the existing record.
  ///
  /// The actual server call lives in [SessionRepository] to keep this class
  /// free of HTTP plumbing — this method just wires the two together.
  Future<String> ensureOpen({String? category}) async {
    final cached = _storage.activeSessionId;
    if (cached != null) return cached;

    final session =
        await SessionRepository.instance.createOrAdoptOpen(category: category);
    await _storage.setActiveSessionId(session.id);
    return session.id;
  }

  /// On cold start, sync the cached id with the server's truth so a
  /// force-quit mid-session is recoverable.
  Future<void> reconcileWithServer() async {
    final userId = _auth.currentUserId;
    if (userId == null) return;
    final openSession =
        await SessionRepository.instance.findOpenForCurrentUser();
    if (openSession != null) {
      // Server has an open session — adopt it (might differ from cached id).
      if (_storage.activeSessionId != openSession.id) {
        await _storage.setActiveSessionId(openSession.id);
      }
    } else {
      // Server has nothing open; clear stale cache.
      if (_storage.activeSessionId != null) {
        await _storage.setActiveSessionId(null);
      }
    }
  }

  /// Called by the close flow once the server has acknowledged the close.
  Future<void> clear() => _storage.setActiveSessionId(null);
}
