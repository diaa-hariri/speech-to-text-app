import 'package:flutter/material.dart';

import '../../../../core/auth/auth_service.dart';
import '../../../../core/data/session_repository.dart';
import '../../../../core/data/transcription_repository.dart';
import '../../../../core/storage/session_item.dart';
import '../../../../core/storage/session_storage_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../session_detail_screen.dart';

/// Otter-style left navigation listing all sessions for the current user.
/// Tap a session → push its detail screen.
///
/// Two flavors:
/// - [SessionsDrawer]: wraps the panel in a Material [Drawer] for mobile.
/// - [SessionsSidePanel]: bare widget for inline use as a persistent sidebar
///   on wide screens.
class SessionsDrawer extends StatelessWidget {
  const SessionsDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    return const Drawer(
      child: SessionsSidePanel(closeOnTap: true),
    );
  }
}

class SessionsSidePanel extends StatefulWidget {
  const SessionsSidePanel({super.key, this.closeOnTap = false});

  /// When true, pops the enclosing drawer before navigating. Used by
  /// [SessionsDrawer] so the drawer dismisses on selection.
  final bool closeOnTap;

  @override
  State<SessionsSidePanel> createState() => _SessionsSidePanelState();
}

class _SessionsSidePanelState extends State<SessionsSidePanel> {
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    // Background sync — Hive renders immediately; cloud rows merge in.
    _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await Future.wait([
        SessionRepository.instance.sync(),
        TranscriptionRepository.instance.sync(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _openSession(BuildContext context, String sessionId) {
    if (widget.closeOnTap) {
      Navigator.of(context).pop(); // close drawer
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SessionDetailScreen(sessionId: sessionId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sessionStorage = SessionStorageService.instance;
    final transcriptionStorage = StorageService.instance;
    final userId = AuthService.instance.currentUserId;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header — branding + a quick-refresh affordance.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: [
                Icon(Icons.mic_external_on,
                    size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text('Sessions', style: theme.textTheme.titleMedium),
                const Spacer(),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _refreshing ? null : _refresh,
                  icon: _refreshing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                ),
              ],
            ),
          ),
          // "Back to recorder" — useful when the panel is the persistent
          // sidebar and the user is viewing a session detail.
          ListTile(
            leading: const Icon(Icons.add_circle_outline),
            title: const Text('New session'),
            subtitle: Text(
              'Tap mic on the recorder',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            onTap: () {
              if (widget.closeOnTap) Navigator.of(context).pop();
              // Pop everything pushed on top of the recorder (session detail,
              // sessions list) so the user lands back on it.
              Navigator.of(context).popUntil((route) => route.isFirst);
            },
          ),
          const Divider(height: 1),
          // Reactive list — rebuilds when a new session is created or
          // updated (title generated, etc.).
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: sessionStorage.sessionsListenable(),
              builder: (context, _, __) {
                final sessions = userId == null
                    ? const <SessionItem>[]
                    : sessionStorage.allForUser(userId);

                if (sessions.isEmpty) {
                  return _emptyState(theme);
                }

                return ValueListenableBuilder(
                  valueListenable: transcriptionStorage.listenable(),
                  builder: (context, _, __) {
                    final allTranscriptions = userId == null
                        ? const []
                        : transcriptionStorage.allForUser(userId);
                    // Per-session transcription counts for the subtitle.
                    final counts = <String, int>{};
                    for (final t in allTranscriptions) {
                      final sid = t.sessionId;
                      if (sid != null) counts[sid] = (counts[sid] ?? 0) + 1;
                    }

                    return ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: sessions.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final s = sessions[i];
                        return _SessionDrawerTile(
                          session: s,
                          transcriptionCount: counts[s.id] ?? 0,
                          onTap: () => _openSession(context, s.id),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_open,
              size: 36,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'No sessions yet',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              'Recordings will appear here grouped by session.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionDrawerTile extends StatelessWidget {
  const _SessionDrawerTile({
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
    final title = session.title ?? _fallbackTitle(session);
    final countLabel = transcriptionCount == 1
        ? '1 recording'
        : '$transcriptionCount recordings';
    final timeLabel = _formatRelative(session.updatedAt);

    return ListTile(
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (session.isOpen) ...[
            const SizedBox(width: 6),
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        '$countLabel · $timeLabel',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onTap: onTap,
      dense: true,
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
