import 'dart:io' show Platform;

const String _backendBaseUrlOverride = String.fromEnvironment(
  'BACKEND_BASE_URL',
  defaultValue: '',
);

/// Base URL of the FastAPI backend. Override at build time with
/// `--dart-define=BACKEND_BASE_URL=http://...`.
String defaultBackendBaseUrl() {
  if (_backendBaseUrlOverride.isNotEmpty) return _backendBaseUrlOverride;
  // Android emulator routes host loopback through 10.0.2.2.
  if (Platform.isAndroid) return 'http://10.0.2.2:8000';
  return 'http://localhost:8000';
}

const String kTranscribeEndpoint = '/transcribe';
const String kComposeEndpoint = '/compose';
const String kSessionsEndpoint = '/sessions';
const String kTranslateEndpoint = '/translate';
const String kRecordingFileName = 'recording.wav';

/// Sentinel meaning "let the backend / Whisper auto-detect the language."
/// Stored as the persisted preference value when no explicit pick is set.
const String kAutoLanguage = 'auto';

/// Languages we support across transcription (Whisper hint) and translation.
/// Order is the order shown in pickers — `auto` first (transcription only).
const List<({String code, String label})> kSupportedLanguages = [
  (code: 'en', label: 'English'),
  (code: 'ar', label: 'Arabic'),
  (code: 'fr', label: 'French'),
  (code: 'es', label: 'Spanish'),
];

/// Lookup helper: pretty label for a known code, or the code itself.
String languageLabel(String code) {
  for (final l in kSupportedLanguages) {
    if (l.code == code) return l.label;
  }
  return code.isEmpty ? 'Auto' : code;
}

/// Hard upper bound for a single transcribe request, including upload +
/// Whisper STT (≤60s server-side timeout) + GPT refinement (≤30s server-side
/// timeout). Must comfortably exceed the backend's worst-case total to avoid
/// spurious client-side timeouts.
const Duration kRequestTimeout = Duration(seconds: 120);

// --- Supabase ---------------------------------------------------------------

const String kSupabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: '',
);

const String kSupabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue: '',
);
