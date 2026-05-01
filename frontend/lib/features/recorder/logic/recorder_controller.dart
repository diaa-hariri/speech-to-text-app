import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../../core/audio/transcription_router.dart';
import '../../../core/audio/vad_service.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/data/transcription_repository.dart';
import '../../../core/services/active_session_service.dart';
import '../../../core/services/api_service.dart';
import '../../../core/services/recording_mode.dart';
import '../../../core/storage/session_storage_service.dart';
import '../../../core/storage/transcription_item.dart';
import '../../../core/ui/haptics.dart';
import '../../../core/utils/constants.dart';

enum ProcessingState {
  idle,
  recording,
  uploading,
  transcribing,
  formatting,
  done,
  error,
}

extension ProcessingStateLabel on ProcessingState {
  /// Short user-facing label. Empty string for states that should render no
  /// status text at all.
  String get label {
    switch (this) {
      case ProcessingState.idle:
        return '';
      case ProcessingState.recording:
        return 'Recording…';
      case ProcessingState.uploading:
        return 'Uploading…';
      case ProcessingState.transcribing:
        return 'Transcribing…';
      case ProcessingState.formatting:
        return 'Formatting…';
      case ProcessingState.done:
        return 'Done';
      case ProcessingState.error:
        return 'Error';
    }
  }
}

class RecorderController extends ChangeNotifier {
  RecorderController({
    AudioRecorder? recorder,
    ApiService? apiService,
    TranscriptionRepository? repository,
    AuthService? auth,
    ActiveSessionService? activeSession,
  })  : _recorder = recorder ?? AudioRecorder(),
        _apiService = apiService ?? ApiService(),
        _ownsApiService = apiService == null,
        _repository = repository ?? TranscriptionRepository.instance,
        _auth = auth ?? AuthService.instance,
        _activeSession = activeSession ?? ActiveSessionService.instance;

  final AudioRecorder _recorder;
  final ApiService _apiService;
  final bool _ownsApiService;
  final TranscriptionRepository _repository;
  final AuthService _auth;
  final ActiveSessionService _activeSession;
  static const _uuid = Uuid();

  /// Captured at start() so we tag the resulting transcription with the same
  /// session even if the user closes it mid-recording.
  String? _sessionIdForCurrentRecording;

  // Heuristic UI transitions: backend is single-call so we can't observe
  // step boundaries directly. These delays let the user *perceive* progress.
  static const Duration _toTranscribingAfter = Duration(milliseconds: 1500);
  static const Duration _toFormattingAfter = Duration(seconds: 5);

  ProcessingState _state = ProcessingState.idle;
  String? _transcription;
  String? _infoMessage; // e.g. "(No speech detected — try again.)"
  String? _errorMessage;
  String? _recordingPath;
  SaveOutcome? _lastSaveOutcome;
  Timer? _transcribingTimer;
  Timer? _formattingTimer;
  // Set tentatively before the routed call (so the UI can show "On-device"
  // while we wait) and overwritten with the actual source after it returns.
  TranscriptionSource? _currentSource;

  // Speaker Diarization: which mode the user has selected for the next
  // (or current) recording. Defaults to single — the existing behavior.
  RecordingMode _selectedMode = RecordingMode.single;
  // Set after a diarized request returns. Drives the post-record fallback
  // banner. Cleared on `reset()` and on the next successful diarized run.
  String? _diarizationFallbackReason;

  ProcessingState get state => _state;

  /// Real transcribed text, or null when there's nothing to display / save.
  String? get transcription => _transcription;

  /// Non-actionable info to surface to the user (e.g. "no speech detected").
  /// Distinct from [errorMessage] so it doesn't trigger error UI / snackbars.
  String? get infoMessage => _infoMessage;
  String? get errorMessage => _errorMessage;

  /// Outcome of the most recent save attempt — null until the first save.
  /// Used by the UI to render an honest snackbar (synced vs offline-only).
  SaveOutcome? get lastSaveOutcome => _lastSaveOutcome;

  /// Routing source for the transcription currently being processed (or the
  /// most recent one when state is done). Drives the status pill in the UI.
  TranscriptionSource? get currentSource => _currentSource;

  /// Currently selected recording mode. Updated via [setMode]; the recorder
  /// screen wires a segmented toggle to this.
  RecordingMode get selectedMode => _selectedMode;

  /// Set when the most recent diarized recording could not produce speaker
  /// labels (provider unavailable, low confidence, etc.). Null otherwise.
  /// The recorder screen renders a dismissible banner from this.
  String? get diarizationFallbackReason => _diarizationFallbackReason;

  bool get isBusy =>
      _state == ProcessingState.recording ||
      _state == ProcessingState.uploading ||
      _state == ProcessingState.transcribing ||
      _state == ProcessingState.formatting;

  /// Update the recording mode for the next start(). Ignored mid-recording —
  /// users shouldn't switch modes after they hit record.
  void setMode(RecordingMode mode) {
    if (isBusy) return;
    if (_selectedMode == mode) return;
    _selectedMode = mode;
    notifyListeners();
  }

  Future<void> start() async {
    if (isBusy) return;
    _errorMessage = null;
    _infoMessage = null;
    _transcription = null;
    _lastSaveOutcome = null;
    _diarizationFallbackReason = null;

    try {
      final hasPermission = await _recorder.hasPermission();
      if (!hasPermission) {
        _setError('Microphone permission denied');
        return;
      }

      // Ensure a session is open before we start capturing audio. If the
      // server already has one open (e.g. force-quit recovery), this adopts
      // it. Failure here surfaces as a recording-level error so the user
      // doesn't end up with an untagged transcription.
      try {
        _sessionIdForCurrentRecording = await _activeSession.ensureOpen();
      } on ApiException catch (e) {
        _setError('Could not start session: ${e.message}');
        return;
      } catch (e) {
        _setError('Could not start session: $e');
        return;
      }

      final dir = await getTemporaryDirectory();
      final path = '${dir.path}${Platform.pathSeparator}$kRecordingFileName';

      // Phase 1 + 2 cost optimization:
      //   - 16 kHz mono PCM-16 matches Whisper's internal format.
      //   - WAV (uncompressed) lets the on-device VAD trim silence in
      //     pure Dart without needing an AAC decoder.
      // Bandwidth note: WAV is bigger than AAC, but the VAD trim claws
      // back ~25% on average and the API cost saving (silence skipped)
      // dwarfs the upload-bytes regression.
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );

      _recordingPath = path;
      _setState(ProcessingState.recording);
      Haptics.medium(); // tactile confirm on start
    } catch (e) {
      _setError('Failed to start recording: $e');
    }
  }

  Future<void> stopAndTranscribe() async {
    if (_state != ProcessingState.recording) return;
    Haptics.light(); // tactile confirm on stop

    try {
      final path = await _recorder.stop() ?? _recordingPath;
      if (path == null) {
        _setError('Recording produced no file');
        return;
      }

      _setState(ProcessingState.uploading);
      _scheduleProgressTransitions();

      // /transcribe is now JWT-authenticated for per-user dedup.
      // The recorder lives behind AuthGate so this should always be set.
      final accessToken = _auth.currentSession?.accessToken;
      if (accessToken == null) {
        _cancelProgressTransitions();
        _setError('Not signed in — please sign in to record.');
        return;
      }

      // Phase 2: trim silence on-device before upload. Fail-open: any VAD
      // failure (model missing, decode error, etc.) drops back to the
      // original file path so the pipeline keeps working.
      String uploadPath = path;
      final vadResult = await VadService.instance.trimSilence(path);
      if (vadResult != null) {
        if (vadResult.isEmpty) {
          // No speech in the recording — skip the upload entirely.
          _cancelProgressTransitions();
          _infoMessage = 'No speech detected — try again.';
          _setState(ProcessingState.done);
          return;
        }
        uploadPath = vadResult.outputPath;
      }

      final language = _resolveLanguageHint();

      // Speaker Diarization: when the user explicitly picked "Conversation"
      // mode, bypass the on-device/cloud router and go straight to the
      // cloud /transcribe endpoint with `mode=diarized`. Diarization needs
      // server-side speaker detection (Deepgram); the local whisper.cpp
      // path can't produce speakers. Fallbacks (provider unavailable, low
      // confidence) come back as flat-text — we render a banner.
      if (_selectedMode == RecordingMode.diarized) {
        _currentSource = TranscriptionSource.cloud;
        notifyListeners();

        final result = await _apiService.transcribeDiarized(
          File(uploadPath),
          accessToken: accessToken,
          language: language,
        );
        _cancelProgressTransitions();

        final cleaned = result.text.trim();
        if (cleaned.isEmpty) {
          _infoMessage = 'No speech detected — try again.';
          _setState(ProcessingState.done);
          return;
        }

        _transcription = result.text;
        _diarizationFallbackReason =
            result.diarizationFellBack ? result.fallbackReason : null;
        _lastSaveOutcome = await _persistDiarized(result);
        _setState(ProcessingState.done);
        Haptics.select();
        return;
      }

      // EXISTING single-mode flow — Phase 3 router with on-device fallback.
      // Predict the intended source so the UI shows the right status pill
      // while we wait. If the local path fails mid-call, the router falls
      // back to cloud and `_currentSource` is rewritten on completion.
      _currentSource = await TranscriptionRouter.instance.intendedSourceFor(
        File(uploadPath),
      );
      notifyListeners();

      final routed = await TranscriptionRouter.instance.transcribe(
        audioFile: File(uploadPath),
        accessToken: accessToken,
        api: _apiService,
        language: language,
      );
      final text = routed.text;
      _currentSource = routed.source;
      debugPrint('Transcription source: ${routed.source.name}');
      _cancelProgressTransitions();

      final cleaned = text.trim();
      if (cleaned.isEmpty) {
        _infoMessage = 'No speech detected — try again.';
        _setState(ProcessingState.done);
        return;
      }

      _transcription = text;
      _diarizationFallbackReason = null; // single-mode never sets this
      _lastSaveOutcome = await _persist(text);
      _setState(ProcessingState.done);
      Haptics.select(); // discrete confirmation when text lands
    } on ApiException catch (e) {
      _cancelProgressTransitions();
      _setError(e.message);
    } catch (e) {
      _cancelProgressTransitions();
      _setError('Unexpected error: $e');
    }
  }

  void reset() {
    _cancelProgressTransitions();
    _transcription = null;
    _infoMessage = null;
    _errorMessage = null;
    _lastSaveOutcome = null;
    _currentSource = null;
    _diarizationFallbackReason = null;
    _setState(ProcessingState.idle);
  }

  /// Dismiss the diarization-fallback banner without changing recording state.
  /// Used by the banner's close button.
  void dismissDiarizationBanner() {
    if (_diarizationFallbackReason == null) return;
    _diarizationFallbackReason = null;
    notifyListeners();
  }

  // --- internals -----------------------------------------------------------

  void _scheduleProgressTransitions() {
    _transcribingTimer = Timer(_toTranscribingAfter, () {
      if (_state == ProcessingState.uploading) {
        _setState(ProcessingState.transcribing);
      }
    });
    _formattingTimer = Timer(_toFormattingAfter, () {
      if (_state == ProcessingState.uploading ||
          _state == ProcessingState.transcribing) {
        _setState(ProcessingState.formatting);
      }
    });
  }

  void _cancelProgressTransitions() {
    _transcribingTimer?.cancel();
    _transcribingTimer = null;
    _formattingTimer?.cancel();
    _formattingTimer = null;
  }

  Future<SaveOutcome?> _persist(String text) async {
    final userId = _auth.currentUserId;
    if (userId == null) {
      // Should be unreachable because the recorder lives behind AuthGate,
      // but be defensive — losing the cloud copy is preferable to crashing.
      debugPrint('No authenticated user; transcription not persisted.');
      return null;
    }

    final now = DateTime.now().toUtc();
    final item = TranscriptionItem(
      id: _uuid.v4(),
      text: text,
      createdAt: now,
      updatedAt: now,
      userId: userId,
      sessionId: _sessionIdForCurrentRecording,
      mode: 'single',
    );
    try {
      return await _repository.save(item);
    } catch (e) {
      debugPrint('Failed to save transcription: $e');
      return null;
    }
  }

  /// Persist a diarized result. Stores `mode='diarized'` in either case so
  /// the detail screen knows the recording was *intended* to be diarized;
  /// segments + speakerCount are populated only when diarization actually
  /// succeeded (i.e. result.segments is non-null and non-empty).
  Future<SaveOutcome?> _persistDiarized(TranscribeResult result) async {
    final userId = _auth.currentUserId;
    if (userId == null) {
      debugPrint('No authenticated user; transcription not persisted.');
      return null;
    }

    final now = DateTime.now().toUtc();
    final segs = result.segments;
    final hasSegments = segs != null && segs.isNotEmpty;

    final item = TranscriptionItem(
      id: _uuid.v4(),
      text: result.text,
      createdAt: now,
      updatedAt: now,
      userId: userId,
      sessionId: _sessionIdForCurrentRecording,
      mode: 'diarized',
      segments: hasSegments
          ? segs
              .map((s) => TranscriptionSegment(
                    speakerId: s.speakerId,
                    speakerLabel: s.speakerLabel,
                    text: s.text,
                    startMs: (s.start * 1000).round(),
                    endMs: (s.end * 1000).round(),
                  ))
              .toList(growable: false)
          : null,
      speakerCount: hasSegments ? result.speakerCount : null,
    );
    try {
      return await _repository.save(item);
    } catch (e) {
      debugPrint('Failed to save diarized transcription: $e');
      return null;
    }
  }

  /// Resolve the language hint to send to Whisper for the next transcription.
  /// User pick (from the AppBar picker) takes precedence; absent that, falls
  /// back to the device locale's primary language; finally `null` (auto).
  String? _resolveLanguageHint() {
    final pref = SessionStorageService.instance.transcriptionLanguage;
    if (pref != null && pref.isNotEmpty) {
      // `kAutoLanguage` ("auto") signals "let backend auto-detect."
      return pref == kAutoLanguage ? null : pref;
    }
    // `Platform.localeName` can throw on some embedded / minimal Windows
    // configurations. Fail open to auto-detect rather than crashing the
    // recording flow with an "Unexpected error" for a non-essential hint.
    try {
      final localeCode =
          Platform.localeName.split(RegExp('[_-]')).first.toLowerCase();
      if (localeCode.isNotEmpty &&
          kSupportedLanguages.any((l) => l.code == localeCode)) {
        return localeCode;
      }
    } catch (_) {
      // Fall through to null.
    }
    return null;
  }

  void _setState(ProcessingState next) {
    _state = next;
    notifyListeners();
  }

  void _setError(String message) {
    _errorMessage = message;
    _setState(ProcessingState.error);
    Haptics.heavy(); // sharper feedback on failure
  }

  @override
  void dispose() {
    _cancelProgressTransitions();
    _recorder.dispose();
    if (_ownsApiService) _apiService.dispose();
    super.dispose();
  }
}
