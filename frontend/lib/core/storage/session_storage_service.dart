import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'session_item.dart';

/// Singleton wrapper around the Hive boxes used by Session Management.
///
/// Two boxes:
/// - `sessions_v1` — stores [SessionItem] records.
/// - `app_state`   — small key/value box for UI state that should survive
///                   restarts (currently just the active session id).
///
/// Hive.initFlutter() is called by [StorageService.init]; we just open
/// our boxes here. Callers must invoke [init] once at app startup, after
/// StorageService.init.
class SessionStorageService {
  SessionStorageService._();
  static final SessionStorageService instance = SessionStorageService._();

  static const String _sessionsBox = 'sessions_v1';
  static const String _appStateBox = 'app_state';
  static const String activeSessionIdKey = 'active_session_id';
  static const String transcriptionLanguageKey = 'transcription_language';
  static const String lastTranslateLanguageKey = 'last_translate_language';
  static const String preferLocalTranscriptionKey =
      'prefer_local_transcription';

  Box<SessionItem>? _sessions;
  Box? _appState;

  Box<SessionItem> get _requireSessions {
    final box = _sessions;
    if (box == null) {
      throw StateError('SessionStorageService.init() must be called before use.');
    }
    return box;
  }

  Box get _requireAppState {
    final box = _appState;
    if (box == null) {
      throw StateError('SessionStorageService.init() must be called before use.');
    }
    return box;
  }

  Future<void> init() async {
    if (_sessions != null && _appState != null) return;
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(SessionItemAdapter());
    }
    _sessions = await Hive.openBox<SessionItem>(_sessionsBox);
    _appState = await Hive.openBox(_appStateBox);
  }

  // ---- session crud ---------------------------------------------------------

  Future<void> save(SessionItem item) => _requireSessions.put(item.id, item);

  SessionItem? byId(String id) => _requireSessions.get(id);

  Future<void> delete(String id) => _requireSessions.delete(id);

  /// All sessions on this device (caller filters by user_id when relevant),
  /// newest-first by `updatedAt`.
  List<SessionItem> all() {
    final items = _requireSessions.values.toList(growable: false);
    items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return items;
  }

  List<SessionItem> allForUser(String userId) =>
      all().where((s) => s.userId == userId).toList(growable: false);

  ValueListenable<Box<SessionItem>> sessionsListenable() =>
      _requireSessions.listenable();

  Future<int> clear() => _requireSessions.clear();

  // ---- app-state key/value -------------------------------------------------

  String? get activeSessionId =>
      _requireAppState.get(activeSessionIdKey) as String?;

  Future<void> setActiveSessionId(String? id) async {
    if (id == null) {
      await _requireAppState.delete(activeSessionIdKey);
    } else {
      await _requireAppState.put(activeSessionIdKey, id);
    }
  }

  ValueListenable<Box> activeSessionListenable() =>
      _requireAppState.listenable(keys: const [activeSessionIdKey]);

  /// Persisted language code for new transcriptions. `'auto'` (or `null`)
  /// means the backend should auto-detect.
  String? get transcriptionLanguage =>
      _requireAppState.get(transcriptionLanguageKey) as String?;

  Future<void> setTranscriptionLanguage(String? code) async {
    if (code == null) {
      await _requireAppState.delete(transcriptionLanguageKey);
    } else {
      await _requireAppState.put(transcriptionLanguageKey, code);
    }
  }

  ValueListenable<Box> transcriptionLanguageListenable() =>
      _requireAppState.listenable(keys: const [transcriptionLanguageKey]);

  /// Last language the user picked from the per-sentence translate sheet.
  /// We use it to pre-highlight that option on next open.
  String? get lastTranslateLanguage =>
      _requireAppState.get(lastTranslateLanguageKey) as String?;

  Future<void> setLastTranslateLanguage(String? code) async {
    if (code == null) {
      await _requireAppState.delete(lastTranslateLanguageKey);
    } else {
      await _requireAppState.put(lastTranslateLanguageKey, code);
    }
  }

  /// Whether to prefer on-device transcription for short clips. Null means
  /// "unset" — the router treats unset as ON (default).
  bool? get preferLocalTranscription =>
      _requireAppState.get(preferLocalTranscriptionKey) as bool?;

  Future<void> setPreferLocalTranscription(bool? value) async {
    if (value == null) {
      await _requireAppState.delete(preferLocalTranscriptionKey);
    } else {
      await _requireAppState.put(preferLocalTranscriptionKey, value);
    }
  }

  ValueListenable<Box> preferLocalTranscriptionListenable() =>
      _requireAppState.listenable(keys: const [preferLocalTranscriptionKey]);
}
