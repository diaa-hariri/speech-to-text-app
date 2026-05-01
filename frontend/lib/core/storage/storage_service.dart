import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'transcription_item.dart';

/// Singleton wrapper around the Hive box that stores [TranscriptionItem]s.
/// Call [init] once at app startup before reading/writing.
class StorageService {
  StorageService._();
  static final StorageService instance = StorageService._();

  // Bumped from `transcriptions` (Phase 2) → `transcriptions_v2` (Phase 3)
  // → `transcriptions_v3` (Smart Titles) because the Hive adapter switched
  // from a positional binary layout to Hive's indexed-frame format (so
  // future fields are non-breaking). Old boxes are left on disk untouched
  // but never opened — Supabase rehydrates the new box on next sync.
  static const String _boxName = 'transcriptions_v3';

  Box<TranscriptionItem>? _box;
  Box<TranscriptionItem> get _requireBox {
    final box = _box;
    if (box == null) {
      throw StateError('StorageService.init() must be called before use.');
    }
    return box;
  }

  Future<void> init() async {
    if (_box != null) return;
    await Hive.initFlutter();
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(TranscriptionItemAdapter());
    }
    // typeId 3 — added by Speaker Diarization. (typeId 2 is owned by
    // SessionItemAdapter; segments live at 3 to avoid the collision.)
    // Registered at the same point as the parent adapter so reads of
    // `transcriptions_v3` rows that contain segments deserialize correctly
    // on cold start.
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(TranscriptionSegmentAdapter());
    }
    _box = await Hive.openBox<TranscriptionItem>(_boxName);
  }

  Future<void> save(TranscriptionItem item) => _requireBox.put(item.id, item);

  TranscriptionItem? byId(String id) => _requireBox.get(id);

  /// All items in newest-first order (across all users on this device — the
  /// caller is expected to filter by `userId` when relevant).
  List<TranscriptionItem> all() {
    final items = _requireBox.values.toList(growable: false);
    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  /// Items belonging to one user, newest first. Use this from screens.
  List<TranscriptionItem> allForUser(String userId) =>
      all().where((item) => item.userId == userId).toList(growable: false);

  /// Reactive notifier for the history screen.
  ValueListenable<Box<TranscriptionItem>> listenable() =>
      _requireBox.listenable();

  Future<void> delete(String id) => _requireBox.delete(id);

  /// Wipe everything — invoked on logout so the next account starts clean.
  Future<int> clear() => _requireBox.clear();
}
