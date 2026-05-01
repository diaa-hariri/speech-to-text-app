import 'package:flutter/material.dart';

import '../../../../core/theme/app_radii.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/ui/animated_press.dart';

/// Big tappable card on the dashboard. Shows an icon glyph in a tinted
/// circle, a title, and an optional caption (e.g. "12 sessions").
///
/// Set [enabled]=false to render a muted/disabled visual (the card still
/// receives taps so callers can show a "coming soon" snackbar).
class QuickActionCard extends StatelessWidget {
  const QuickActionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.caption,
    this.tint,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String? caption;
  final VoidCallback onTap;
  final Color? tint;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = tint ?? cs.primary;
    final muted = !enabled;

    return AnimatedPress(
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: muted ? 0.06 : 0.12),
              ),
              child: Icon(
                icon,
                size: 18,
                color: muted ? cs.onSurfaceVariant : accent,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: muted ? cs.onSurfaceVariant : cs.onSurface,
              ),
            ),
            if (caption != null) ...[
              const SizedBox(height: 2),
              Text(
                caption!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
