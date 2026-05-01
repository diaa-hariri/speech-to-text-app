import 'package:flutter/material.dart';

import '../../../core/data/session_repository.dart';
import '../../../core/services/active_session_service.dart';
import '../../../core/services/api_service.dart';
import '../../../core/storage/session_item.dart';
import '../../../core/storage/session_storage_service.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/storage/transcription_item.dart';
import '../../../core/ui/empty_state.dart';
import '../../history/ui/transcription_detail_screen.dart';
import '../../history/ui/widgets/history_tile.dart';
import '../../transcription/ui/transcription_view.dart';

class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  bool _ending = false;

  Future<void> _endSession() async {
    if (_ending) return;
    setState(() => _ending = true);
    try {
      await SessionRepository.instance.close(widget.sessionId);
      // If this was the active session, clear the cached id.
      final activeId = ActiveSessionService.instance.activeId;
      if (activeId == widget.sessionId) {
        await ActiveSessionService.instance.clear();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Session ended'),
            duration: Duration(seconds: 2),
          ),
        );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _ending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessionStorage = SessionStorageService.instance;
    final transcriptionStorage = StorageService.instance;

    return ValueListenableBuilder(
      valueListenable: sessionStorage.sessionsListenable(),
      builder: (context, _, __) {
        final session = sessionStorage.byId(widget.sessionId);
        return ValueListenableBuilder(
          valueListenable: transcriptionStorage.listenable(),
          builder: (context, _, __) {
            final transcriptions = _transcriptionsForSession(
              transcriptionStorage,
              widget.sessionId,
            );
            return _buildScaffold(context, session, transcriptions);
          },
        );
      },
    );
  }

  List<TranscriptionItem> _transcriptionsForSession(
    StorageService storage,
    String sessionId,
  ) {
    final items =
        storage.all().where((t) => t.sessionId == sessionId).toList();
    items.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return items;
  }

  void _copyAll(
    BuildContext context,
    SessionItem? session,
    List<TranscriptionItem> transcriptions,
  ) {
    final headerTitle = session?.title ?? _fallbackTitle(session);
    final created = (session?.createdAt ?? DateTime.now()).toLocal();
    final stamp = '${created.year.toString().padLeft(4, '0')}-'
        '${created.month.toString().padLeft(2, '0')}-'
        '${created.day.toString().padLeft(2, '0')} '
        '${created.hour.toString().padLeft(2, '0')}:'
        '${created.minute.toString().padLeft(2, '0')}';

    final body = transcriptions.map((t) => t.text.trim()).join('\n\n');
    final composed = '$headerTitle\n$stamp\n\n$body';
    TranscriptionView.copyToClipboard(context, composed);
  }

  String _fallbackTitle(SessionItem? session) {
    if (session == null) return 'Session';
    final created = session.createdAt.toLocal();
    final y = created.year.toString().padLeft(4, '0');
    final m = created.month.toString().padLeft(2, '0');
    final d = created.day.toString().padLeft(2, '0');
    final hh = created.hour.toString().padLeft(2, '0');
    final mm = created.minute.toString().padLeft(2, '0');
    return 'Session — $y-$m-$d $hh:$mm';
  }

  Widget _buildScaffold(
    BuildContext context,
    SessionItem? session,
    List<TranscriptionItem> transcriptions,
  ) {
    final theme = Theme.of(context);
    final title = session?.title ?? 'Session';
    final isOpen = session?.isOpen ?? false;
    final hasTranscriptions = transcriptions.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: hasTranscriptions
                ? 'Copy session'
                : 'Nothing to copy yet',
            onPressed: hasTranscriptions
                ? () => _copyAll(context, session, transcriptions)
                : null,
            icon: const Icon(Icons.copy_all_outlined),
          ),
          if (isOpen)
            IconButton(
              tooltip: _ending ? 'Ending…' : 'End session',
              onPressed: _ending ? null : _endSession,
              icon: _ending
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.stop_circle_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (session != null)
              _MetaStrip(session: session, theme: theme),
            const Divider(height: 1),
            Expanded(
              child: transcriptions.isEmpty
                  ? const EmptyState(
                      icon: Icons.mic_none_rounded,
                      title: 'No recordings yet',
                      subtitle:
                          'Tap the mic on the recorder to add a recording '
                          'to this session.',
                    )
                  : ListView.separated(
                      itemCount: transcriptions.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = transcriptions[index];
                        return HistoryTile(
                          item: item,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  TranscriptionDetailScreen(item: item),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaStrip extends StatelessWidget {
  const _MetaStrip({required this.session, required this.theme});

  final SessionItem session;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final created = session.createdAt.toLocal();
    final stamp = '${created.year.toString().padLeft(4, '0')}-'
        '${created.month.toString().padLeft(2, '0')}-'
        '${created.day.toString().padLeft(2, '0')} '
        '${created.hour.toString().padLeft(2, '0')}:'
        '${created.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Icon(
            Icons.schedule,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            stamp,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (session.category != null) ...[
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                session.category!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
          const Spacer(),
          if (session.isOpen)
            Text(
              'open',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.primary),
            ),
        ],
      ),
    );
  }
}

