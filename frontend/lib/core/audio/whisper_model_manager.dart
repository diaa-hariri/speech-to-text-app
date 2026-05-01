import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'local_transcription.dart';

enum WhisperModelStatus {
  /// Model not downloaded (or partially downloaded — resume offered transparently).
  absent,

  /// Streaming bytes to disk.
  downloading,

  /// Bytes received; running magic-byte / size sanity checks before promoting
  /// the .part file to the final filename.
  validating,

  /// Final file present and validated.
  ready,

  /// Last operation failed. Look at [errorMessage].
  error,
}

/// Owns the lifecycle of the on-device Whisper model file: download, resume,
/// validate, delete. UI subscribes via [ChangeNotifier].
///
/// Storage layout matches Phase 3's expectation:
///   <app documents>/whisper-models/ggml-base.en.bin     (final)
///   <app documents>/whisper-models/ggml-base.en.bin.part (in-flight)
class WhisperModelManager extends ChangeNotifier {
  WhisperModelManager._();
  static final WhisperModelManager instance = WhisperModelManager._();

  // Hugging Face mirror — supports HTTP Range, which we need for resume.
  static const String _modelUrl =
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin';
  static const String _modelFileName = 'ggml-base.en.bin';
  static const String _modelDirName = 'whisper-models';

  // Lower bound for "this looks plausibly like the real model" — real file
  // is ~141.9 MB; anything smaller is a truncated/error response.
  static const int _minPlausibleBytes = 100 * 1024 * 1024;

  // ──────────────────────────────────────────────────────────────────
  // Public state
  // ──────────────────────────────────────────────────────────────────

  WhisperModelStatus _status = WhisperModelStatus.absent;
  int _downloaded = 0;
  int _total = 0;
  String? _errorMessage;

  WhisperModelStatus get status => _status;
  int get downloadedBytes => _downloaded;
  int get totalBytes => _total;
  String? get errorMessage => _errorMessage;

  /// 0.0–1.0, or 0.0 when total is unknown.
  double get progress {
    if (_total == 0) return 0;
    return (_downloaded / _total).clamp(0.0, 1.0);
  }

  // ──────────────────────────────────────────────────────────────────
  // Internal cancellation handles
  // ──────────────────────────────────────────────────────────────────

  StreamSubscription<List<int>>? _activeSub;
  IOSink? _activeSink;
  http.Client? _activeClient;
  bool _cancelRequested = false;

  // ──────────────────────────────────────────────────────────────────
  // Boot
  // ──────────────────────────────────────────────────────────────────

  /// Call once at app launch. Promotes [_status] to [WhisperModelStatus.ready]
  /// when the final file is already on disk so the UI shows the right state
  /// from the start.
  Future<void> init() async {
    final finalPath = await _finalPath();
    final partPath = await _partPath();
    if (await File(finalPath).exists()) {
      _setReady();
      return;
    }
    if (await File(partPath).exists()) {
      // Partial download from a previous session. Surface as "absent" so the
      // user sees a Download button — the download() method will resume from
      // the existing offset transparently.
      _downloaded = await File(partPath).length();
      _status = WhisperModelStatus.absent;
      notifyListeners();
    }
  }

  // ──────────────────────────────────────────────────────────────────
  // Public actions
  // ──────────────────────────────────────────────────────────────────

  /// Start (or resume) the download. Safe to call when status is `absent`
  /// or `error`; no-op when already downloading or ready.
  Future<void> download() async {
    if (_status == WhisperModelStatus.downloading ||
        _status == WhisperModelStatus.validating ||
        _status == WhisperModelStatus.ready) {
      return;
    }
    _cancelRequested = false;
    _errorMessage = null;
    _status = WhisperModelStatus.downloading;
    notifyListeners();

    final partPath = await _partPath();
    final finalPath = await _finalPath();
    final partFile = File(partPath);
    final dir = Directory(partFile.parent.path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    int offset = await partFile.exists() ? await partFile.length() : 0;
    _downloaded = offset;

    _activeClient = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(_modelUrl));
      if (offset > 0) {
        request.headers['Range'] = 'bytes=$offset-';
      }
      final response = await _activeClient!.send(request);

      if (response.statusCode != 200 && response.statusCode != 206) {
        throw HttpException('Server returned ${response.statusCode}');
      }

      _total = _resolveTotalBytes(response, offset);
      notifyListeners();

      _activeSink = partFile.openWrite(mode: FileMode.append);
      final completer = Completer<void>();

      _activeSub = response.stream.listen(
        (chunk) {
          if (_cancelRequested) return;
          _activeSink!.add(chunk);
          _downloaded += chunk.length;
          notifyListeners();
        },
        onDone: () => completer.complete(),
        onError: (Object e) => completer.completeError(e),
        cancelOnError: true,
      );

      await completer.future;
      await _activeSink!.flush();
      await _activeSink!.close();
      _activeSink = null;

      if (_cancelRequested) {
        // Keep the .part file so the next attempt resumes.
        _status = WhisperModelStatus.absent;
        notifyListeners();
        return;
      }

      // ── Validate ──────────────────────────────────────────────────
      _status = WhisperModelStatus.validating;
      notifyListeners();

      final actualSize = await partFile.length();
      if (actualSize < _minPlausibleBytes) {
        throw const FormatException(
          'Downloaded file is implausibly small. The mirror may have served an error page.',
        );
      }
      if (_total > 0 && actualSize != _total) {
        throw FormatException(
          'Downloaded $actualSize bytes but expected $_total.',
        );
      }
      if (!await _hasBinaryHeader(partFile)) {
        throw const FormatException(
          'Downloaded file does not look like a binary model.',
        );
      }

      // Atomic-ish promote: rename .part → final.
      await partFile.rename(finalPath);
      _setReady();

      // Re-attempt boot of the on-device transcription pipeline now that
      // the file exists. Fire-and-forget — failure here is non-fatal; the
      // router will fall back to the cloud anyway.
      unawaited(LocalTranscription.instance.start());
    } catch (e) {
      _errorMessage = e.toString();
      _status = WhisperModelStatus.error;
      notifyListeners();
    } finally {
      _activeClient?.close();
      _activeClient = null;
      _activeSub = null;
    }
  }

  /// Cancel an in-flight download. The .part file is preserved so the next
  /// `download()` resumes from where it stopped.
  Future<void> cancel() async {
    if (_status != WhisperModelStatus.downloading) return;
    _cancelRequested = true;
    await _activeSub?.cancel();
    try {
      await _activeSink?.flush();
      await _activeSink?.close();
    } catch (_) {/* swallow — close errors during cancel are noise */}
    _activeClient?.close();
    _activeSink = null;
    _activeSub = null;
    _activeClient = null;
    _status = WhisperModelStatus.absent;
    notifyListeners();
  }

  /// Remove the model + any partial download. Resets state to `absent`.
  Future<void> delete() async {
    final f = File(await _finalPath());
    final p = File(await _partPath());
    if (await f.exists()) {
      await f.delete();
    }
    if (await p.exists()) {
      await p.delete();
    }
    _downloaded = 0;
    _total = 0;
    _errorMessage = null;
    _status = WhisperModelStatus.absent;
    notifyListeners();
  }

  // ──────────────────────────────────────────────────────────────────
  // Helpers
  // ──────────────────────────────────────────────────────────────────

  /// Inspect the response to find the *total* file size (vs the streamed
  /// portion). For a 206 partial response, the `Content-Range` header has
  /// "bytes start-end/total"; for a 200 fresh response it's just
  /// `Content-Length`.
  int _resolveTotalBytes(http.StreamedResponse response, int offset) {
    final cr = response.headers['content-range'];
    if (cr != null) {
      // bytes 100-2000/2001
      final slashIdx = cr.lastIndexOf('/');
      if (slashIdx >= 0 && slashIdx + 1 < cr.length) {
        final tail = cr.substring(slashIdx + 1).trim();
        final asInt = int.tryParse(tail);
        if (asInt != null) return asInt;
      }
    }
    final cl = response.contentLength;
    if (cl != null) return offset + cl;
    return 0;
  }

  /// Read the first 8 bytes and confirm at least one is non-printable —
  /// catches the common "served an HTML error page" failure mode.
  Future<bool> _hasBinaryHeader(File f) async {
    try {
      final raf = await f.open(mode: FileMode.read);
      try {
        final head = await raf.read(8);
        if (head.isEmpty) return false;
        for (final b in head) {
          // anything outside printable ASCII range = binary
          if (b < 0x20 || b > 0x7E) return true;
        }
        return false;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  void _setReady() {
    _status = WhisperModelStatus.ready;
    _errorMessage = null;
    notifyListeners();
  }

  Future<String> _finalPath() async {
    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}/$_modelDirName/$_modelFileName';
  }

  Future<String> _partPath() async {
    return '${await _finalPath()}.part';
  }
}
