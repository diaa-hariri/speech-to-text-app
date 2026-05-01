import 'package:flutter/material.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/data/session_repository.dart';
import '../../../core/data/transcription_repository.dart';
import '../../../core/storage/session_item.dart';
import '../../../core/storage/session_storage_service.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/storage/transcription_item.dart';
import '../../../core/ui/empty_state.dart';
import '../../history/ui/transcription_detail_screen.dart';
import '../../history/ui/widgets/history_tile.dart';
import 'session_detail_screen.dart';
import 'widgets/session_tile.dart';

/// Top-level "history" screen for the Session Management UX.
///
/// Replaces the flat HistoryScreen as the AppBar destination from the
/// recorder. Shows sessions newest-first; orphan transcriptions
/// (session_id IS NULL) appear in an "Older recordings" group at the
/// bottom so legacy data isn't lost.
class SessionsScreen extends StatefulWidget {
  const SessionsScreen({super.key});

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _refreshFromCloud();
  }

  Future<void> _refreshFromCloud() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      // Fire both syncs concurrently — they hit different tables.
      await Future.wait([
        SessionRepository.instance.sync(),
        TranscriptionRepository.instance.sync(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _confirmAndDelete(SessionItem session, int count) async {
    final theme = Theme.of(context);
    final title = session.title ?? 'this session';
    final countLabel = count == 1 ? '1 recording' : '$count recordings';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete session?'),
        content: Text(
          count == 0
              ? '“$title” will be permanently deleted.'
              : '“$title” and its $countLabel will be permanently deleted. '
                  'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await SessionRepository.instance.delete(session.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(
            count == 0
                ? 'Session deleted'
                : 'Session and $countLabel deleted',
          ),
          duration: const Duration(seconds: 2),
        ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Could not delete session: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessionStorage = SessionStorageService.instance;
    final transcriptionStorage = StorageService.instance;
    final userId = AuthService.instance.currentUserId;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sessions'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            onPressed: _refreshing ? null : _refreshFromCloud,
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshFromCloud,
          child: ValueListenableBuilder(
            valueListenable: sessionStorage.sessionsListenable(),
            builder: (context, _, __) {
              final sessions = userId == null
                  ? const <SessionItem>[]
                  : sessionStorage.allForUser(userId);

              return ValueListenableBuilder(
                valueListenable: transcriptionStorage.listenable(),
                builder: (context, _, __) {
                  final allTranscriptions = userId == null
                      ? const <TranscriptionItem>[]
                      : transcriptionStorage.allForUser(userId);
                  final orphans = allTranscriptions
                      .where((t) => t.sessionId == null)
                      .toList(growable: false);

                  if (sessions.isEmpty && orphans.isEmpty) {
                    return ListView(
                      // Wrap so RefreshIndicator stays usable on empty.
                      children: const [
                        SizedBox(height: 120),
                        EmptyState(
                          icon: Icons.folder_open,
                          title: 'No sessions yet',
                          subtitle:
                              'A session starts when you record. Multiple '
                              'recordings group together until you tap End.',
                        ),
                      ],
                    );
                  }

                  // Build a lookup of session_id → count for tile subtitles.
                  final countsBySession = <String, int>{};
                  for (final t in allTranscriptions) {
                    final sid = t.sessionId;
                    if (sid != null) {
                      countsBySession[sid] =
                          (countsBySession[sid] ?? 0) + 1;
                    }
                  }

                  return ListView.builder(
                    itemCount: sessions.length + (orphans.isEmpty ? 0 : 1),
                    itemBuilder: (context, index) {
                      if (index < sessions.length) {
                        final s = sessions[index];
                        final count = countsBySession[s.id] ?? 0;
                        return SessionTile(
                          item: s,
                          transcriptionCount: count,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  SessionDetailScreen(sessionId: s.id),
                            ),
                          ),
                          onDelete: () => _confirmAndDelete(s, count),
                        );
                      }
                      // Orphan group (only built when orphans isn't empty).
                      return _OrphanGroup(
                        orphans: orphans,
                        onTapItem: (item) => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                TranscriptionDetailScreen(item: item),
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OrphanGroup extends StatelessWidget {
  const _OrphanGroup({required this.orphans, required this.onTapItem});

  final List<TranscriptionItem> orphans;
  final void Function(TranscriptionItem) onTapItem;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpansionTile(
      initiallyExpanded: false,
      title: Text(
        'Older recordings',
        style: theme.textTheme.titleSmall,
      ),
      subtitle: Text(
        '${orphans.length} not in a session',
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      children: [
        for (final item in orphans)
          HistoryTile(item: item, onTap: () => onTapItem(item)),
      ],
    );
  }
}

