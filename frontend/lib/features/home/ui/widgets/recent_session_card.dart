import 'package:flutter/material.dart';

import '../../../../core/storage/session_item.dart';
import '../../../../core/theme/app_semantic.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/ui/soft_card.dart';

/// Compact dashboard row for one session. Shows title (or fallback),
/// recording count + relative time, and a small "open" badge while the
/// session is still active.
class RecentSessionCard extends StatelessWidget {
  const RecentSessionCard({
    super.key,
    required this.session,
    required this.transcriptionCount,
    required this.onTap,
  });

  final SessionItem session;
  final int transcriptionCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final semantic = AppSemantic.of(context);

    final title = session.title ?? _fallbackTitle(session);
    final countLabel = transcriptionCount == 1
        ? '1 recording'
        : '$transcriptionCount recordings';
    final timeLabel = _formatRelative(session.updatedAt);

    return SoftCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md - 2,
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: cs.primary.withValues(alpha: 0.10),
            ),
            child: Icon(
              session.isOpen
                  ? Icons.mic_external_on
                  : Icons.folder_outlined,
              size: 18,
              color: session.isOpen ? semantic.recordingAccent : cs.primary,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (session.isOpen) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: semantic.recordingAccent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'live',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: semantic.recordingAccent,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '$countLabel · $timeLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Icon(
            Icons.chevron_right,
            color: cs.onSurfaceVariant,
            size: 20,
          ),
        ],
      ),
    );
  }

  static String _fallbackTitle(SessionItem item) {
    final created = item.createdAt.toLocal();
    final m = created.month.toString().padLeft(2, '0');
    final d = created.day.toString().padLeft(2, '0');
    final hh = created.hour.toString().padLeft(2, '0');
    final mm = created.minute.toString().padLeft(2, '0');
    return 'Session $m-$d $hh:$mm';
  }

  static String _formatRelative(DateTime when) {
    final diff = DateTime.now().difference(when);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    final y = when.year.toString().padLeft(4, '0');
    final m = when.month.toString().padLeft(2, '0');
    final d = when.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
