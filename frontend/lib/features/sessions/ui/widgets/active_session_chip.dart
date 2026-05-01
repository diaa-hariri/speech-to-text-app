import 'package:flutter/material.dart';

import '../../../../core/data/session_repository.dart';
import '../../../../core/services/active_session_service.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/storage/session_item.dart';
import '../../../../core/storage/session_storage_service.dart';

/// Compact chip shown on the recorder screen when a session is open.
/// Displays the session's title (or a placeholder) and a small "End" button.
///
/// Listens to the Hive `app_state` box (active id) and the sessions box
/// (so a server-side title update triggers a rebuild without polling).
class ActiveSessionChip extends StatefulWidget {
  const ActiveSessionChip({super.key});

  @override
  State<ActiveSessionChip> createState() => _ActiveSessionChipState();
}

class _ActiveSessionChipState extends State<ActiveSessionChip> {
  bool _ending = false;

  Future<void> _endSession(String sessionId) async {
    if (_ending) return;
    setState(() => _ending = true);
    try {
      await SessionRepository.instance.close(sessionId);
      await ActiveSessionService.instance.clear();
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
    final storage = SessionStorageService.instance;
    return ValueListenableBuilder(
      valueListenable: storage.activeSessionListenable(),
      builder: (context, _, __) {
        final id = storage.activeSessionId;
        if (id == null) return const SizedBox.shrink();
        return ValueListenableBuilder(
          valueListenable: storage.sessionsListenable(),
          builder: (context, _, __) {
            final session = storage.byId(id);
            return _ChipBody(
              session: session,
              activeId: id,
              ending: _ending,
              onEnd: () => _endSession(id),
            );
          },
        );
      },
    );
  }
}

class _ChipBody extends StatelessWidget {
  const _ChipBody({
    required this.session,
    required this.activeId,
    required this.ending,
    required this.onEnd,
  });

  final SessionItem? session;
  final String activeId;
  final bool ending;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = session?.title ?? 'Untitled session';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.mic_external_on,
              size: 16,
              color: theme.colorScheme.onPrimaryContainer,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 28),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: theme.colorScheme.onPrimaryContainer,
              ),
              onPressed: ending ? null : onEnd,
              child: ending
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('End'),
            ),
          ],
        ),
      ),
    );
  }
}
