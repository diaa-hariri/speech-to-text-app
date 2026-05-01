/// User-selectable recording mode for the recorder screen.
///
/// `single` is the existing voice-note flow (Whisper + GPT-4o-mini refiner,
/// optionally routed on-device for short clips). `diarized` is the new
/// multi-speaker flow which always goes through the cloud API (Deepgram on
/// the backend) — speaker detection requires server-side diarization.
enum RecordingMode { single, diarized }

extension RecordingModeWire on RecordingMode {
  /// Wire value sent in the multipart `mode` field. Must match the values
  /// the FastAPI route validates against (`single` | `diarized`).
  String get wireName => switch (this) {
        RecordingMode.single => 'single',
        RecordingMode.diarized => 'diarized',
      };

  /// User-facing label for the toggle.
  String get displayName => switch (this) {
        RecordingMode.single => 'Voice note',
        RecordingMode.diarized => 'Conversation',
      };
}
