import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'wav_io.dart';

/// On-device Whisper transcription via dart:ffi → libwhisper_wrapper → whisper.cpp.
///
/// Architecture:
/// - The whisper.cpp context is non-trivial to create (~150 ms-1 s on a phone)
///   and not thread-safe. We load it once in a long-lived background isolate
///   so the cost is paid once per app launch, not once per recording.
/// - The main isolate sends `_TranscribeRequest` messages and awaits text.
/// - All FFI calls happen in the worker isolate. The main isolate never
///   touches the whisper context, so there's no shared-state race.
///
/// Fail-open: if the native library or model file is missing, [start] returns
/// without crashing and [isReady] stays false. Callers should treat that as
/// "skip local, route to cloud."
class LocalTranscription {
  LocalTranscription._();
  static final LocalTranscription instance = LocalTranscription._();

  /// Default sub-folder under the app documents directory.
  static const String _modelDirName = 'whisper-models';

  /// Default ggml model filename. Override via [start] if you ship a different one.
  static const String _defaultModelFile = 'ggml-base.en.bin';

  /// Cap output text size — base.en on a 30 s clip never exceeds a few KB.
  static const int _outputBufferBytes = 16 * 1024;

  SendPort? _workerPort;
  bool _ready = false;
  String? _modelPath;

  bool get isReady => _ready;
  String? get modelPath => _modelPath;

  /// Boot the worker isolate and load the model. Safe to call multiple times.
  /// Returns true if local transcription is now available.
  Future<bool> start({String? modelFileName}) async {
    if (_ready) return true;
    if (_workerPort != null) return _ready; // start in flight elsewhere

    final docs = await getApplicationDocumentsDirectory();
    final modelPath =
        '${docs.path}/$_modelDirName/${modelFileName ?? _defaultModelFile}';

    if (!File(modelPath).existsSync()) {
      debugPrint(
        'WhisperLocal: model not found at $modelPath — local transcription disabled',
      );
      return false;
    }

    final ready = ReceivePort();
    final isolate = await Isolate.spawn<_BootMsg>(
      _workerEntry,
      _BootMsg(replyPort: ready.sendPort, modelPath: modelPath),
      debugName: 'whisper-worker',
    );

    final result = await ready.first;
    ready.close();

    if (result is SendPort) {
      _workerPort = result;
      _ready = true;
      _modelPath = modelPath;
      debugPrint('WhisperLocal: ready (model=$modelPath)');
      return true;
    }

    // Boot failed — kill the isolate and stay disabled.
    debugPrint('WhisperLocal: worker boot failed: $result');
    isolate.kill(priority: Isolate.immediate);
    return false;
  }

  /// Transcribe a 16 kHz mono PCM-16 WAV file using the on-device model.
  /// Returns the full text, or throws on failure.
  Future<String> transcribe(
    String wavPath, {
    String? language,
  }) async {
    final port = _workerPort;
    if (!_ready || port == null) {
      throw StateError('LocalTranscription is not ready');
    }
    final reply = ReceivePort();
    port.send(_TranscribeRequest(
      wavPath: wavPath,
      language: language,
      replyPort: reply.sendPort,
    ));
    final response = await reply.first;
    reply.close();

    if (response is _TranscribeOk) return response.text;
    if (response is _TranscribeErr) {
      throw StateError('LocalTranscription failed: ${response.message}');
    }
    throw StateError('LocalTranscription: unknown response type');
  }
}

// ──────────────────────────────────────────────────────────────────────
// Isolate worker
// ──────────────────────────────────────────────────────────────────────

class _BootMsg {
  _BootMsg({required this.replyPort, required this.modelPath});
  final SendPort replyPort;
  final String modelPath;
}

class _TranscribeRequest {
  _TranscribeRequest({
    required this.wavPath,
    required this.language,
    required this.replyPort,
  });
  final String wavPath;
  final String? language;
  final SendPort replyPort;
}

class _TranscribeOk {
  _TranscribeOk(this.text);
  final String text;
}

class _TranscribeErr {
  _TranscribeErr(this.message);
  final String message;
}

void _workerEntry(_BootMsg boot) {
  late final _WhisperBindings binds;
  late final Pointer<Void> handle;
  try {
    binds = _WhisperBindings.load();
  } catch (e) {
    boot.replyPort.send('failed to load whisper_wrapper library: $e');
    return;
  }

  final modelPathC = boot.modelPath.toNativeUtf8();
  try {
    handle = binds.init(modelPathC);
  } finally {
    calloc.free(modelPathC);
  }
  if (handle == nullptr) {
    boot.replyPort.send('whisper_init returned null (model load failed)');
    return;
  }

  // Ready — send back the inbound port for the main isolate to use.
  final inbox = ReceivePort();
  boot.replyPort.send(inbox.sendPort);

  inbox.listen((message) {
    if (message is! _TranscribeRequest) return;
    try {
      final text = _runOne(binds, handle, message);
      message.replyPort.send(_TranscribeOk(text));
    } catch (e, st) {
      message.replyPort.send(_TranscribeErr('$e\n$st'));
    }
  });
}

String _runOne(
  _WhisperBindings binds,
  Pointer<Void> handle,
  _TranscribeRequest req,
) {
  // Read WAV → PCM int16 → float32 in [-1, 1].
  final wav = readWav(File(req.wavPath));
  if (wav.sampleRate != 16000 || wav.channels != 1) {
    throw StateError(
      'Local Whisper expects 16 kHz mono; got sr=${wav.sampleRate} ch=${wav.channels}',
    );
  }
  final n = wav.samples.length;
  if (n == 0) return '';

  final samplesPtr = calloc<Float>(n);
  final outBuf = calloc<Uint8>(LocalTranscription._outputBufferBytes);
  Pointer<Utf8> langPtr = nullptr;
  try {
    final samplesView = samplesPtr.asTypedList(n);
    for (int i = 0; i < n; i++) {
      samplesView[i] = wav.samples[i] / 32768.0;
    }
    if (req.language != null && req.language!.isNotEmpty) {
      langPtr = req.language!.toNativeUtf8();
    }

    final rc = binds.transcribe(
      handle,
      samplesPtr,
      n,
      langPtr,
      4, // n_threads — tune per device if needed
      outBuf.cast<Char>(),
      LocalTranscription._outputBufferBytes,
    );
    if (rc < 0) {
      throw StateError('whisper_full failed (rc=$rc)');
    }
    // rc == 1 means "truncated" — text was capped. Still returned to caller.

    final bytes = outBuf.asTypedList(LocalTranscription._outputBufferBytes);
    final nul = bytes.indexOf(0);
    final used = nul < 0 ? bytes.length : nul;
    return const Utf8Decoder(allowMalformed: true)
        .convert(Uint8List.sublistView(bytes, 0, used))
        .trim();
  } finally {
    calloc.free(samplesPtr);
    calloc.free(outBuf);
    if (langPtr != nullptr) calloc.free(langPtr);
  }
}

// ──────────────────────────────────────────────────────────────────────
// FFI signatures
// ──────────────────────────────────────────────────────────────────────

typedef _WispInitC = Pointer<Void> Function(Pointer<Utf8>);
typedef _WispInitDart = Pointer<Void> Function(Pointer<Utf8>);

typedef _WispTranscribeC = Int32 Function(
  Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>, Int32, Pointer<Char>, Int32,
);
typedef _WispTranscribeDart = int Function(
  Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, int, Pointer<Char>, int,
);

typedef _WispFreeC = Void Function(Pointer<Void>);
typedef _WispFreeDart = void Function(Pointer<Void>);

class _WhisperBindings {
  _WhisperBindings._({
    required this.init,
    required this.transcribe,
    required this.free,
  });

  final _WispInitDart init;
  final _WispTranscribeDart transcribe;
  final _WispFreeDart free;

  static _WhisperBindings load() {
    final lib = _openLibrary();
    return _WhisperBindings._(
      init: lib
          .lookup<NativeFunction<_WispInitC>>('wisp_init')
          .asFunction<_WispInitDart>(),
      transcribe: lib
          .lookup<NativeFunction<_WispTranscribeC>>('wisp_transcribe')
          .asFunction<_WispTranscribeDart>(),
      free: lib
          .lookup<NativeFunction<_WispFreeC>>('wisp_free')
          .asFunction<_WispFreeDart>(),
    );
  }

  static DynamicLibrary _openLibrary() {
    if (Platform.isAndroid || Platform.isLinux) {
      return DynamicLibrary.open('libwhisper_wrapper.so');
    }
    if (Platform.isWindows) {
      return DynamicLibrary.open('whisper_wrapper.dll');
    }
    if (Platform.isIOS || Platform.isMacOS) {
      // Statically linked into the app process via the Xcode framework.
      return DynamicLibrary.process();
    }
    throw UnsupportedError('Platform ${Platform.operatingSystem} not supported');
  }
}
