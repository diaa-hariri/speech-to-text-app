import 'package:hive_flutter/hive_flutter.dart';

/// Per-sentence translation cache. Stored in the `translations_v1` Hive box.
///
/// Key: `'{transcriptionId}|{sentenceIndex}|{targetLang}'`.
/// Value: a map `{translated: String, sourceHash: int}`.
///
/// `sourceHash` is the `text.hashCode` of the source sentence at the time
/// the translation was generated. If the underlying transcript changes
/// (edit feature later), the hash will mismatch and the cache miss surfaces
/// — caller should re-fetch.
class TranslationCache {
  TranslationCache._();
  static final TranslationCache instance = TranslationCache._();

  static const String _boxName = 'translations_v1';

  Box? _box;
  Box get _requireBox {
    final box = _box;
    if (box == null) {
      throw StateError('TranslationCache.init() must be called before use.');
    }
    return box;
  }

  Future<void> init() async {
    if (_box != null) return;
    _box = await Hive.openBox(_boxName);
  }

  String _key(String transcriptionId, int sentenceIndex, String targetLang) =>
      '$transcriptionId|$sentenceIndex|$targetLang';

  /// Returns the cached translation if present AND its source hash still
  /// matches [sourceText]. Returns null on miss or stale hash.
  String? get({
    required String transcriptionId,
    required int sentenceIndex,
    required String targetLang,
    required String sourceText,
  }) {
    final raw = _requireBox.get(
      _key(transcriptionId, sentenceIndex, targetLang),
    );
    if (raw is! Map) return null;
    final sourceHash = raw['sourceHash'];
    final translated = raw['translated'];
    if (sourceHash != sourceText.hashCode || translated is! String) {
      return null;
    }
    return translated;
  }

  Future<void> put({
    required String transcriptionId,
    required int sentenceIndex,
    required String targetLang,
    required String sourceText,
    required String translated,
  }) {
    return _requireBox.put(
      _key(transcriptionId, sentenceIndex, targetLang),
      {'translated': translated, 'sourceHash': sourceText.hashCode},
    );
  }

  /// Returns every (lang → translated) pair for a given (transcription,
  /// sentence) — used to restore the per-sentence translation cards on
  /// detail-screen open.
  Map<String, String> allFor({
    required String transcriptionId,
    required int sentenceIndex,
    required String sourceText,
  }) {
    final prefix = '$transcriptionId|$sentenceIndex|';
    final result = <String, String>{};
    for (final key in _requireBox.keys) {
      if (key is! String || !key.startsWith(prefix)) continue;
      final lang = key.substring(prefix.length);
      final raw = _requireBox.get(key);
      if (raw is! Map) continue;
      if (raw['sourceHash'] != sourceText.hashCode) continue;
      final translated = raw['translated'];
      if (translated is String) result[lang] = translated;
    }
    return result;
  }
}
