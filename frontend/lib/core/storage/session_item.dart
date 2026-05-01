import 'package:hive/hive.dart';

/// Persisted session record. Stored in the `sessions_v1` Hive box.
///
/// Open vs closed: `closedAt == null` means the session is open and accepts
/// new transcriptions. Title is null until close-time AI generation.
class SessionItem {
  SessionItem({
    required this.id,
    required this.userId,
    required this.createdAt,
    required this.updatedAt,
    this.title,
    this.category,
    this.closedAt,
  });

  final String id;
  final String userId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? title;
  final String? category;
  final DateTime? closedAt;

  bool get isOpen => closedAt == null;

  SessionItem copyWith({
    String? title,
    String? category,
    DateTime? updatedAt,
    DateTime? closedAt,
  }) =>
      SessionItem(
        id: id,
        userId: userId,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        title: title ?? this.title,
        category: category ?? this.category,
        closedAt: closedAt ?? this.closedAt,
      );
}

/// Manual TypeAdapter — uses Hive's indexed-frame format so future fields
/// can be added at higher indexes without breaking on-disk records.
/// v1 layout (typeId 2, box `sessions_v1`):
///   field 0: id (String)
///   field 1: userId (String)
///   field 2: createdAt (int ms since epoch)
///   field 3: updatedAt (int ms since epoch)
///   field 4: title (String?)
///   field 5: category (String?)
///   field 6: closedAt (int? ms since epoch)
class SessionItemAdapter extends TypeAdapter<SessionItem> {
  @override
  final int typeId = 2;

  @override
  SessionItem read(BinaryReader reader) {
    final numberOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numberOfFields; i++) reader.readByte(): reader.read(),
    };
    final closedAtMs = fields[6] as int?;
    return SessionItem(
      id: fields[0] as String,
      userId: fields[1] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(fields[2] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(fields[3] as int),
      title: fields[4] as String?,
      category: fields[5] as String?,
      closedAt: closedAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(closedAtMs),
    );
  }

  @override
  void write(BinaryWriter writer, SessionItem obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.userId)
      ..writeByte(2)
      ..write(obj.createdAt.millisecondsSinceEpoch)
      ..writeByte(3)
      ..write(obj.updatedAt.millisecondsSinceEpoch)
      ..writeByte(4)
      ..write(obj.title)
      ..writeByte(5)
      ..write(obj.category)
      ..writeByte(6)
      ..write(obj.closedAt?.millisecondsSinceEpoch);
  }
}
