import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'silero_vad.dart';
import 'wav_io.dart';

/// Result of a VAD trim run.
class VadResult {
  VadResult({
    required this.outputPath,
    required this.originalDurationMs,
    required this.trimmedDurationMs,
    required this.elapsedMs,
  });

  final String outputPath;
  final int originalDurationMs;
  final int trimmedDurationMs;
  final int elapsedMs;

  /// Fraction of the original duration removed (0.0 — 1.0).
  double get reduction =>
      originalDurationMs == 0 ? 0 : 1 - (trimmedDurationMs / originalDurationMs);

  /// True when the entire input was silence.
  bool get isEmpty => trimmedDurationMs == 0;
}

/// Top-level VAD trimmer: takes a 16 kHz mono PCM-16 WAV file, returns a
/// new WAV file with silent segments removed.
///
/// Hysteresis-based with two parameters per the Phase 2 design doc:
///   - minSpeechMs = 100  — speech segments shorter than this are dropped
///   - minSilenceMs = 600 — silences ≥ this close a segment
class VadService {
  VadService._();
  static final VadService instance = VadService._();

  // Hysteresis parameters.
  static const double _threshold = 0.5;
  static const int minSpeechMs = 100;
  static const int minSilenceMs = 600;

  // 512-sample chunks at 16 kHz = 32 ms per inference.
  static const int _frameMs = 32;

  Future<SileroVad?>? _loading;

  /// Load the model lazily. Safe to call multiple times — cached after first load.
  Future<SileroVad?> _ensureLoaded() {
    return _loading ??= SileroVad.tryLoad();
  }

  /// Trim silence from the given WAV file. Returns a new file path
  /// (sibling of the input) on success, or null on any failure (caller
  /// should fall back to uploading the original).
  Future<VadResult?> trimSilence(String inputWavPath) async {
    final stopwatch = Stopwatch()..start();

    final vad = await _ensureLoaded();
    if (vad == null) {
      debugPrint('VAD: model not available; skipping trim');
      return null;
    }

    try {
      final inputFile = File(inputWavPath);
      final wav = readWav(inputFile);
      if (wav.sampleRate != 16000 || wav.channels != 1) {
        debugPrint(
          'VAD: unexpected format sr=${wav.sampleRate} ch=${wav.channels}; skipping',
        );
        return null;
      }
      if (wav.samples.length < SileroVad.chunkSize) {
        // Too short for even one inference; just keep the original.
        return null;
      }

      final probs = await _scoreFrames(vad, wav.samples);
      final speechFrames = _segmentsFromProbs(probs);

      if (speechFrames.isEmpty) {
        // Entire clip was silence — write a tiny empty WAV so the caller
        // can detect it via VadResult.isEmpty. (Whisper would charge a
        // minimum for any non-empty audio, so we'd rather skip the upload.)
        final outputPath = _siblingPath(inputWavPath, '.vad.wav');
        writeWav(File(outputPath), Int16List(0), sampleRate: 16000);
        stopwatch.stop();
        return VadResult(
          outputPath: outputPath,
          originalDurationMs: _samplesToMs(wav.samples.length),
          trimmedDurationMs: 0,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
      }

      // Concatenate samples covered by speech frames.
      int totalSpeechSamples = 0;
      for (final (start, end) in speechFrames) {
        totalSpeechSamples += (end - start) * SileroVad.chunkSize;
      }
      // Cap to original length (last frame may be partial; we keep what we have).
      totalSpeechSamples = totalSpeechSamples.clamp(0, wav.samples.length);
      final trimmed = Int16List(totalSpeechSamples);
      int offset = 0;
      for (final (start, end) in speechFrames) {
        final sampleStart = start * SileroVad.chunkSize;
        var sampleEnd = end * SileroVad.chunkSize;
        if (sampleEnd > wav.samples.length) sampleEnd = wav.samples.length;
        final len = sampleEnd - sampleStart;
        if (len <= 0) continue;
        trimmed.setRange(offset, offset + len,
            wav.samples.sublist(sampleStart, sampleEnd));
        offset += len;
      }

      final outputPath = _siblingPath(inputWavPath, '.vad.wav');
      writeWav(File(outputPath), Int16List.sublistView(trimmed, 0, offset),
          sampleRate: 16000);

      stopwatch.stop();
      final originalMs = _samplesToMs(wav.samples.length);
      final trimmedMs = _samplesToMs(offset);
      debugPrint(
        'VAD: ${originalMs}ms → ${trimmedMs}ms '
        '(${((1 - trimmedMs / originalMs) * 100).toStringAsFixed(1)}% '
        'reduction, ${stopwatch.elapsedMilliseconds}ms compute)',
      );
      return VadResult(
        outputPath: outputPath,
        originalDurationMs: originalMs,
        trimmedDurationMs: trimmedMs,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } catch (e, st) {
      debugPrint('VAD failed: $e\n$st');
      return null;
    }
  }

  /// Run Silero on all 512-sample frames in [samples], returning a probability
  /// per frame. Yields to the event loop every 32 frames so we don't block
  /// the UI thread on long recordings.
  Future<List<double>> _scoreFrames(
    SileroVad vad,
    Int16List samples,
  ) async {
    vad.reset();
    final frameCount = samples.length ~/ SileroVad.chunkSize;
    final probs = List<double>.filled(frameCount, 0);
    final chunk = Float32List(SileroVad.chunkSize);

    for (int f = 0; f < frameCount; f++) {
      final base = f * SileroVad.chunkSize;
      // PCM int16 → float32 in [-1, 1]
      for (int i = 0; i < SileroVad.chunkSize; i++) {
        chunk[i] = samples[base + i] / 32768.0;
      }
      probs[f] = vad.predict(chunk);
      // Cooperatively yield every ~1 second of inference work so the UI
      // can paint and gestures still feel responsive.
      if ((f & 31) == 31) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return probs;
  }

  /// Apply hysteresis to per-frame probabilities, returning a list of
  /// (startFrame, endFrame) speech segments — both indices in chunk units.
  List<(int, int)> _segmentsFromProbs(List<double> probs) {
    final minSpeechFrames = (minSpeechMs / _frameMs).ceil();
    final minSilenceFrames = (minSilenceMs / _frameMs).ceil();

    final segments = <(int, int)>[];
    int? speechStart;
    int silenceRun = 0;

    for (int i = 0; i < probs.length; i++) {
      final isSpeech = probs[i] > _threshold;
      if (speechStart == null) {
        if (isSpeech) {
          speechStart = i;
        }
        // else: drop the silence frame
      } else {
        if (isSpeech) {
          silenceRun = 0;
        } else {
          silenceRun++;
          if (silenceRun >= minSilenceFrames) {
            // Close the segment at the last speech frame, not at i.
            final endFrame = i - silenceRun + 1;
            if (endFrame - speechStart >= minSpeechFrames) {
              segments.add((speechStart, endFrame));
            }
            speechStart = null;
            silenceRun = 0;
          }
        }
      }
    }
    // Close trailing segment
    if (speechStart != null) {
      final endFrame = probs.length;
      if (endFrame - speechStart >= minSpeechFrames) {
        segments.add((speechStart, endFrame));
      }
    }
    return segments;
  }

  String _siblingPath(String inputPath, String suffix) {
    final dot = inputPath.lastIndexOf('.');
    final base = dot < 0 ? inputPath : inputPath.substring(0, dot);
    return '$base$suffix';
  }

  int _samplesToMs(int samples) => (samples * 1000 / 16000).round();
}
