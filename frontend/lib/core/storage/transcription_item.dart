import 'package:hive/hive.dart';

/// Persisted transcription record. Stored in the `transcriptions_v3` Hive box.
///
/// `userId` lets a single device safely host data for different accounts
/// (cleared on logout, but the field also drives sync filtering).
/// `updatedAt` is the conflict-resolution key for sync — last write wins.
/// `title` is null until the user explicitly generates one (Smart Titles).
/// `sessionId` is null for legacy rows and standalone recordings; set when
/// the recorder is operating inside an active session.
/// `mode` is null for legacy rows; `'single'` or `'diarized'` for new rows.
/// `segments` is non-null only when a diarized recording succeeded.
/// `speakerCount` is non-null only when `segments` is.
class TranscriptionItem {
  TranscriptionItem({
    required this.id,
    required this.text,
    required this.createdAt,
    required this.updatedAt,
    required this.userId,
    this.title,
    this.sessionId,
    this.mode,
    this.segments,
    this.speakerCount,
  });

  final String id;
  final String text;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String userId;
  final String? title;
  final String? sessionId;

  /// `'single'` | `'diarized'` | null (legacy). New rows always set this so
  /// the UI can decide whether to show the diarization-fallback banner on a
  /// row that was *intended* to be diarized but ended up segmentless.
  final String? mode;

  /// Speaker-labeled segments. Only populated when a diarized recording
  /// produced ≥2 speakers; null otherwise (including when diarization fell
  /// back to flat text). Detail screen falls back to the existing flat-text
  /// rendering when this is null.
  final List<TranscriptionSegment>? segments;

  /// Distinct speaker count from the diarization step. Mirrors `segments`
  /// — non-null iff `segments` is non-null.
  final int? speakerCount;

  /// Sentinel that distinguishes "argument not supplied" from "argument is null"
  /// in [copyWith] — the standard Dart workaround for nullable fields. Without
  /// it, callers cannot clear a nullable field (e.g. unset a title).
  static const Object _undefined = Object();

  TranscriptionItem copyWith({
    Object? text = _undefined,
    Object? updatedAt = _undefined,
    Object? title = _undefined,
    Object? sessionId = _undefined,
    Object? mode = _undefined,
    Object? segments = _undefined,
    Object? speakerCount = _undefined,
  }) =>
      TranscriptionItem(
        id: id,
        text: identical(text, _undefined) ? this.text : text as String,
        createdAt: createdAt,
        updatedAt: identical(updatedAt, _undefined)
            ? this.updatedAt
            : updatedAt as DateTime,
        userId: userId,
        title: identical(title, _undefined) ? this.title : title as String?,
        sessionId: identical(sessionId, _undefined)
            ? this.sessionId
            : sessionId as String?,
        mode: identical(mode, _undefined) ? this.mode : mode as String?,
        segments: identical(segments, _undefined)
            ? this.segments
            : segments as List<TranscriptionSegment>?,
        speakerCount: identical(speakerCount, _undefined)
            ? this.speakerCount
            : speakerCount as int?,
      );
}

/// One speaker turn within a diarized recording. `speakerId` is per-recording
/// only — "Person 1" in clip A is NOT the same human as "Person 1" in clip B.
class TranscriptionSegment {
  TranscriptionSegment({
    required this.speakerId,
    required this.speakerLabel,
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  final int speakerId;
  final String speakerLabel; // "Person 1" / "Person 2" / ...
  final String text;
  final int startMs; // start of the segment in milliseconds
  final int endMs;
}

/// Manual TypeAdapter — avoids the build_runner / hive_generator round trip.
/// v3 layout (typeId 1, box `transcriptions_v3`):
///   field 0: id (String)
///   field 1: text (String)
///   field 2: createdAt (int ms since epoch)
///   field 3: updatedAt (int ms since epoch)
///   field 4: userId (String)
///   field 5: title (String?)
///   field 6: sessionId (String?)        ← added by Session Management
///   field 7: mode (String?)             ← added by Speaker Diarization
///   field 8: segments (List<TranscriptionSegment>?)  ← added by Speaker Diarization
///   field 9: speakerCount (int?)        ← added by Speaker Diarization
///
/// Adding fields at higher indexes is non-breaking: missing indexes default
/// to null in [read] (this is the whole reason we switched to the indexed
/// frame format in Smart Titles).
class TranscriptionItemAdapter extends TypeAdapter<TranscriptionItem> {
  @override
  final int typeId = 1;

  @override
  TranscriptionItem read(BinaryReader reader) {
    final numberOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numberOfFields; i++) reader.readByte(): reader.read(),
    };
    return TranscriptionItem(
      id: fields[0] as String,
      text: fields[1] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(fields[2] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(fields[3] as int),
      userId: fields[4] as String,
      title: fields[5] as String?,
      sessionId: fields[6] as String?,
      mode: fields[7] as String?,
      // Materialize the cast (.toList) so a corrupt element fires a TypeError
      // here at deserialize time, not later inside a widget rebuild.
      segments:
          (fields[8] as List?)?.cast<TranscriptionSegment>().toList(growable: false),
      speakerCount: fields[9] as int?,
    );
  }

  @override
  void write(BinaryWriter writer, TranscriptionItem obj) {
    writer
      ..writeByte(10)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.text)
      ..writeByte(2)
      ..write(obj.createdAt.millisecondsSinceEpoch)
      ..writeByte(3)
      ..write(obj.updatedAt.millisecondsSinceEpoch)
      ..writeByte(4)
      ..write(obj.userId)
      ..writeByte(5)
      ..write(obj.title)
      ..writeByte(6)
      ..write(obj.sessionId)
      ..writeByte(7)
      ..write(obj.mode)
      ..writeByte(8)
      ..write(obj.segments)
      ..writeByte(9)
      ..write(obj.speakerCount);
  }
}

/// TypeAdapter for [TranscriptionSegment]. typeId 3.
///
/// NOTE: typeId 2 is reserved for [SessionItemAdapter] (lib/core/storage/
/// session_item.dart). Hive uses typeId as the global key for adapter
/// dispatch — two adapters cannot share one. Bumping segments to 3 here
/// keeps the existing on-disk SessionItem data readable.
///
/// Field layout (additive non-breaking, same convention as the parent):
///   field 0: speakerId (int)
///   field 1: speakerLabel (String)
///   field 2: text (String)
///   field 3: startMs (int)
///   field 4: endMs (int)
class TranscriptionSegmentAdapter extends TypeAdapter<TranscriptionSegment> {
  @override
  final int typeId = 3;

  @override
  TranscriptionSegment read(BinaryReader reader) {
    final numberOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numberOfFields; i++) reader.readByte(): reader.read(),
    };
    return TranscriptionSegment(
      speakerId: fields[0] as int,
      speakerLabel: fields[1] as String,
      text: fields[2] as String,
      startMs: fields[3] as int,
      endMs: fields[4] as int,
    );
  }

  @override
  void write(BinaryWriter writer, TranscriptionSegment obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.speakerId)
      ..writeByte(1)
      ..write(obj.speakerLabel)
      ..writeByte(2)
      ..write(obj.text)
      ..writeByte(3)
      ..write(obj.startMs)
      ..writeByte(4)
      ..write(obj.endMs);
  }
}
