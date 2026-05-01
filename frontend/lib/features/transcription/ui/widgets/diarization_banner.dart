import 'package:flutter/material.dart';

import '../../../../core/theme/app_radii.dart';
import '../../../../core/theme/app_spacing.dart';

/// Non-blocking banner shown when a recording was made in "Conversation"
/// mode but the backend couldn't produce speaker labels (Deepgram
/// unavailable, low confidence, etc.). The transcript is still rendered
/// as flat text — this just explains why the speaker labels are missing.
///
/// Single line, dismissible, no retry button (forcing a retry on a
/// transient outage would cost the user money for a problem they can't
/// fix in the moment).
class DiarizationBanner extends StatelessWidget {
  const DiarizationBanner({
    super.key,
    required this.fallbackReason,
    this.onDismiss,
  });

  /// Wire value from `/transcribe` (`provider_unavailable`,
  /// `low_confidence`, …) — used to pick the message. Null → no banner.
  final String? fallbackReason;
  final VoidCallback? onDismiss;

  String _messageFor(String? reason) {
    switch (reason) {
      case 'low_confidence':
        return 'Only one speaker was detected — showing transcript only.';
      case 'provider_unavailable':
      default:
        return "Speakers couldn't be detected for this recording — showing transcript only.";
    }
  }

  @override
  Widget build(BuildContext context) {
    if (fallbackReason == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                _messageFor(fallbackReason),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            if (onDismiss != null)
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                color: cs.onSurfaceVariant,
                tooltip: 'Dismiss',
                visualDensity: VisualDensity.compact,
                onPressed: onDismiss,
              ),
          ],
        ),
      ),
    );
  }
}
