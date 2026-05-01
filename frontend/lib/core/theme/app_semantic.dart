import 'package:flutter/material.dart';

/// Semantic colors that don't fit into Material's built-in `ColorScheme`
/// roles. Read with `AppSemantic.of(context)` from any widget.
class AppSemantic extends ThemeExtension<AppSemantic> {
  const AppSemantic({
    required this.recordingAccent,
    required this.successAccent,
    required this.processingAccent,
    required this.subtleSurface,
  });

  /// Coral / warm — recording active, destructive actions.
  final Color recordingAccent;

  /// Green — completed, healthy states.
  final Color successAccent;

  /// Cool — work in progress (uploading, transcribing).
  final Color processingAccent;

  /// Slightly elevated surface for cards on top of the scaffold background.
  final Color subtleSurface;

  @override
  AppSemantic copyWith({
    Color? recordingAccent,
    Color? successAccent,
    Color? processingAccent,
    Color? subtleSurface,
  }) =>
      AppSemantic(
        recordingAccent: recordingAccent ?? this.recordingAccent,
        successAccent: successAccent ?? this.successAccent,
        processingAccent: processingAccent ?? this.processingAccent,
        subtleSurface: subtleSurface ?? this.subtleSurface,
      );

  @override
  AppSemantic lerp(ThemeExtension<AppSemantic>? other, double t) {
    if (other is! AppSemantic) return this;
    return AppSemantic(
      recordingAccent: Color.lerp(recordingAccent, other.recordingAccent, t)!,
      successAccent: Color.lerp(successAccent, other.successAccent, t)!,
      processingAccent: Color.lerp(processingAccent, other.processingAccent, t)!,
      subtleSurface: Color.lerp(subtleSurface, other.subtleSurface, t)!,
    );
  }

  static AppSemantic of(BuildContext context) =>
      Theme.of(context).extension<AppSemantic>()!;
}
