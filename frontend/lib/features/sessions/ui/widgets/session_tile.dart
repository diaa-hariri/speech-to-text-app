import 'package:flutter/material.dart';

import '../../../../core/storage/session_item.dart';

class SessionTile extends StatelessWidget {
  const SessionTile({
    super.key,
    required this.item,
    required this.transcriptionCount,
    required this.onTap,
    this.onDelete,
  });

  final SessionItem item;
  final int transcriptionCount;
  final VoidCallback onTap;

  /// Optional. When provided, the tile shows a delete IconButton in its
  /// trailing area. The host screen is responsible for the confirmation
  /// dialog and the actual delete call — keeps this widget pure.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = item.title ?? _fallbackTitle(item);
    final countLabel = transcriptionCount == 1
        ? '1 recording'
        : '$transcriptionCount recordings';
    final whenLabel = _formatRelative(item.updatedAt);
    final isOpen = item.isOpen;

    return ListTile(
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge,
            ),
          ),
          if (isOpen) ...[
            const SizedBox(width: 8),
            _OpenBadge(theme: theme),
          ],
        ],
      ),
      subtitle: Text(
        '$countLabel · $whenLabel',
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      trailing: onDelete == null
          ? const Icon(Icons.chevron_right)
          : IconButton(
              tooltip: 'Delete session',
              icon: Icon(
                Icons.delete_outline,
                color: theme.colorScheme.error,
              ),
              onPressed: onDelete,
            ),
      onTap: onTap,
    );
  }

  static String _fallbackTitle(SessionItem item) {
    final created = item.createdAt.toLocal();
    final y = created.year.toString().padLeft(4, '0');
    final m = created.month.toString().padLeft(2, '0');
    final d = created.day.toString().padLeft(2, '0');
    final hh = created.hour.toString().padLeft(2, '0');
    final mm = created.minute.toString().padLeft(2, '0');
    return 'Session — $y-$m-$d $hh:$mm';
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

class _OpenBadge extends StatelessWidget {
  const _OpenBadge({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'open',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }
}
