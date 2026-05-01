import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:onnxruntime/onnxruntime.dart';

/// Thin wrapper around the Silero VAD v5 ONNX model.
///
/// Model contract (silero-vad v5):
///   inputs:
///     - input  float32 [1, 512]   audio chunk (16 kHz PCM, normalized to [-1, 1])
///     - state  float32 [2, 1, 128] RNN state (zeros at start of file)
///     - sr     int64   [1]         sample rate, e.g. 16000
///   outputs:
///     - output float32 [1, 1]      speech probability ∈ [0, 1]
///     - stateN float32 [2, 1, 128] next RNN state — feed back next call
///
/// Use one [SileroVad] instance per audio file. Call [reset] before
/// processing a fresh file so the RNN state isn't carried over from the
/// previous one.
class SileroVad {
  SileroVad._(this._session);

  /// Number of samples per inference at 16 kHz (32 ms).
  static const int chunkSize = 512;
  static const int _stateLen = 2 * 1 * 128;

  static const String _assetPath = 'assets/models/silero_vad.onnx';

  final OrtSession _session;
  Float32List _state = Float32List(_stateLen); // all zeros = initial RNN state
  static final Int64List _sr = Int64List.fromList([16000]);

  bool _disposed = false;

  /// Loads the ONNX model from app assets. Returns null if the asset is
  /// missing or the runtime fails to initialize the session — the caller
  /// should treat null as "VAD unavailable, fall back to no-trim".
  static Future<SileroVad?> tryLoad() async {
    try {
      final raw = await rootBundle.load(_assetPath);
      final bytes = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
      final options = OrtSessionOptions();
      final session = OrtSession.fromBuffer(bytes, options);
      return SileroVad._(session);
    } catch (e, st) {
      debugPrint('SileroVad load failed: $e\n$st');
      return null;
    }
  }

  /// Reset RNN state. Call before processing a new audio file.
  void reset() {
    _state = Float32List(_stateLen);
  }

  /// Run the model on one [chunkSize] chunk. Returns the speech probability
  /// for that chunk in [0, 1]. The internal state is advanced.
  ///
  /// Throws if [chunk] length != [chunkSize].
  double predict(Float32List chunk) {
    if (_disposed) {
      throw StateError('SileroVad is disposed');
    }
    if (chunk.length != chunkSize) {
      throw ArgumentError(
        'Expected $chunkSize samples per chunk, got ${chunk.length}',
      );
    }

    final inputTensor = OrtValueTensor.createTensorWithDataList(
      chunk,
      [1, chunkSize],
    );
    final stateTensor = OrtValueTensor.createTensorWithDataList(
      _state,
      [2, 1, 128],
    );
    final srTensor = OrtValueTensor.createTensorWithDataList(_sr, [1]);

    final runOptions = OrtRunOptions();
    List<OrtValue?>? outputs;
    try {
      outputs = _session.run(runOptions, {
        'input': inputTensor,
        'state': stateTensor,
        'sr': srTensor,
      });

      final probValue = outputs[0]?.value;
      final newState = outputs[1]?.value;

      _state = _flattenStateValue(newState);
      return _extractProb(probValue);
    } finally {
      inputTensor.release();
      stateTensor.release();
      srTensor.release();
      runOptions.release();
      if (outputs != null) {
        for (final out in outputs) {
          out?.release();
        }
      }
    }
  }

  /// ONNX runtime sometimes hands tensors back as nested Lists, sometimes
  /// as typed lists, depending on rank. Normalize to a flat Float32List of
  /// length [_stateLen].
  Float32List _flattenStateValue(Object? value) {
    final out = Float32List(_stateLen);
    int i = 0;
    void walk(Object? v) {
      if (i >= _stateLen) return;
      if (v is num) {
        out[i++] = v.toDouble();
      } else if (v is List) {
        for (final e in v) {
          walk(e);
          if (i >= _stateLen) return;
        }
      } else if (v is Float32List) {
        for (final e in v) {
          if (i >= _stateLen) return;
          out[i++] = e;
        }
      }
    }
    walk(value);
    return out;
  }

  double _extractProb(Object? value) {
    Object? v = value;
    while (v is List && v.isNotEmpty) {
      v = v.first;
    }
    if (v is num) return v.toDouble().clamp(0.0, 1.0);
    return 0.0; // defensive: malformed output → treat as silence
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _session.release();
  }
}
