import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/api_service.dart';
import '../storage/session_storage_service.dart';
import 'local_transcription.dart';
import 'wav_io.dart';

/// Source that produced a transcription. Used for telemetry / UX hints.
enum TranscriptionSource { local, cloud }

/// Result of a routed transcription call.
class RoutedTranscription {
  RoutedTranscription({
    required this.text,
    required this.source,
  });
  final String text;
  final TranscriptionSource source;
}

/// Decides whether to transcribe a clip on-device or via the cloud API,
/// and falls back to cloud automatically if the local path fails.
///
/// Routing rules (Phase 3):
///   - User has the "Prefer on-device" setting on (default ON).
///   - The native model is loaded and ready.
///   - Audio is a 16 kHz mono WAV ≤ [shortClipThreshold].
/// All four conditions → local. Any miss → cloud.
class TranscriptionRouter {
  TranscriptionRouter._();
  static final TranscriptionRouter instance = TranscriptionRouter._();

  static const Duration shortClipThreshold = Duration(seconds: 30);

  /// Predict (without running) which path a transcription will take. Used
  /// by the UI to render the correct status pill *while* the call is in
  /// flight. The actual `transcribe()` may still fall back to cloud if the
  /// local path errors mid-run.
  Future<TranscriptionSource> intendedSourceFor(File audioFile) async {
    final preferLocal =
        SessionStorageService.instance.preferLocalTranscription ?? true;
    if (preferLocal &&
        LocalTranscription.instance.isReady &&
        await _isShortWav(audioFile)) {
      return TranscriptionSource.local;
    }
    return TranscriptionSource.cloud;
  }

  Future<RoutedTranscription> transcribe({
    required File audioFile,
    required String accessToken,
    required ApiService api,
    String? language,
  }) async {
    final preferLocal =
        SessionStorageService.instance.preferLocalTranscription ?? true;

    if (preferLocal &&
        LocalTranscription.instance.isReady &&
        await _isShortWav(audioFile)) {
      try {
        final text = await LocalTranscription.instance.transcribe(
          audioFile.path,
          language: language,
        );
        if (text.isNotEmpty) {
          return RoutedTranscription(
            text: text,
            source: TranscriptionSource.local,
          );
        }
        debugPrint('TranscriptionRouter: local returned empty, falling back');
      } catch (e) {
        debugPrint('TranscriptionRouter: local failed ($e), falling back');
      }
    }

    final text = await api.transcribe(
      audioFile,
      accessToken: accessToken,
      language: language,
    );
    return RoutedTranscription(
      text: text,
      source: TranscriptionSource.cloud,
    );
  }

  /// Read the WAV header to learn the duration without decoding samples.
  Future<bool> _isShortWav(File f) async {
    try {
      final wav = readWav(f);
      return wav.duration <= shortClipThreshold;
    } catch (e) {
      // Not a WAV (e.g. user fell back to AAC for some reason) → cloud.
      return false;
    }
  }
}
