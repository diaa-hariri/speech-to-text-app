import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/data/session_repository.dart';
import '../../../core/data/transcription_repository.dart';
import '../../../core/storage/session_item.dart';
import '../../../core/storage/session_storage_service.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/storage/transcription_item.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/empty_state.dart';
import '../../../core/ui/haptics.dart';
import '../../../core/ui/keyboard_shortcuts.dart';
import '../../../core/ui/page_routes.dart';
import '../../recorder/ui/recorder_screen.dart';
import '../../settings/ui/settings_screen.dart';
import '../../sessions/ui/session_detail_screen.dart';
import '../../sessions/ui/sessions_screen.dart';
import '../../sessions/ui/widgets/sessions_drawer.dart';
import 'widgets/quick_action_card.dart';
import 'widgets/recent_session_card.dart';

/// Dashboard-style home — auth root post-Phase-2.
/// - Greeting + 3 quick actions (Record / History / Upload).
/// - "Recent sessions" list (top 5).
/// - Sidebar (wide) / drawer (narrow) for full sessions navigation.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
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
      await Future.wait([
        SessionRepository.instance.sync(),
        TranscriptionRepository.instance.sync(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _openRecorder() {
    Haptics.select();
    Navigator.of(context).push(
      PageRoutes.fadeThrough((_) => const RecorderScreen()),
    );
  }

  void _openSessions() {
    Haptics.select();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SessionsScreen()),
    );
  }

  void _openSettings() {
    Haptics.select();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
  }

  void _openUploadComingSoon() {
    Haptics.light();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Coming soon — drop in audio files for transcription.'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  void _openSession(String id) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SessionDetailScreen(sessionId: id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 720;

    final scaffold = Scaffold(
      drawer: isWide ? null : const SessionsDrawer(),
      appBar: AppBar(
        title: const Text('Speech to Text'),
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
      body: isWide
          ? Row(
              children: [
                const SizedBox(
                  width: 280,
                  child: Material(
                    elevation: 0,
                    child: SessionsSidePanel(),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: _buildBody(context)),
              ],
            )
          : _buildBody(context),
    );

    // Desktop keyboard shortcuts. No-op on platforms without a keyboard.
    return KeyboardShortcuts(
      bindings: {
        ...ctrlOrCmd(LogicalKeyboardKey.keyR, _openRecorder),
        ...ctrlOrCmd(LogicalKeyboardKey.keyH, _openSessions),
        ...ctrlOrCmd(LogicalKeyboardKey.comma, _openSettings),
      },
      child: scaffold,
    );
  }

  Widget _buildBody(BuildContext context) {
    final sessionStorage = SessionStorageService.instance;
    final transcriptionStorage = StorageService.instance;
    final userId = AuthService.instance.currentUserId;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refreshFromCloud,
        child: ValueListenableBuilder(
          valueListenable: sessionStorage.sessionsListenable(),
          builder: (context, _, __) {
            final allSessions = userId == null
                ? const <SessionItem>[]
                : sessionStorage.allForUser(userId);
            final recentSessions = allSessions.take(5).toList();

            return ValueListenableBuilder(
              valueListenable: transcriptionStorage.listenable(),
              builder: (context, _, __) {
                final allTranscriptions = userId == null
                    ? const <TranscriptionItem>[]
                    : transcriptionStorage.allForUser(userId);
                final counts = <String, int>{};
                for (final t in allTranscriptions) {
                  final sid = t.sessionId;
                  if (sid != null) counts[sid] = (counts[sid] ?? 0) + 1;
                }

                return ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.lg,
                  ),
                  children: [
                    _Greeting(
                      sessionsCount: allSessions.length,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _QuickActions(
                      sessionsCount: allSessions.length,
                      onRecord: _openRecorder,
                      onHistory: _openSessions,
                      onUpload: _openUploadComingSoon,
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    _RecentSessionsHeader(
                      onSeeAll: allSessions.isEmpty ? null : _openSessions,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (recentSessions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                        child: EmptyState(
                          icon: Icons.mic_none_rounded,
                          title: 'Nothing here yet',
                          subtitle:
                              'Tap Record to capture your first session. '
                              'Recordings will appear here grouped by session.',
                          actionLabel: 'Start recording',
                          onAction: _openRecorder,
                        ),
                      )
                    else
                      Column(
                        children: [
                          for (final s in recentSessions) ...[
                            RecentSessionCard(
                              session: s,
                              transcriptionCount: counts[s.id] ?? 0,
                              onTap: () => _openSession(s.id),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                          ],
                        ],
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.sessionsCount});

  final int sessionsCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hour = DateTime.now().hour;
    final salutation = hour < 12
        ? 'Good morning'
        : hour < 18
            ? 'Good afternoon'
            : 'Good evening';
    final email = AuthService.instance.currentEmail;
    final name = (email == null || email.isEmpty)
        ? null
        : email.split('@').first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name == null ? salutation : '$salutation, $name',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          sessionsCount == 0
              ? 'Capture your first thought.'
              : 'What would you like to do today?',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.sessionsCount,
    required this.onRecord,
    required this.onHistory,
    required this.onUpload,
  });

  final int sessionsCount;
  final VoidCallback onRecord;
  final VoidCallback onHistory;
  final VoidCallback onUpload;

  @override
  Widget build(BuildContext context) {
    final historyCaption = sessionsCount == 0
        ? 'No sessions yet'
        : sessionsCount == 1
            ? '1 session'
            : '$sessionsCount sessions';

    return Row(
      children: [
        Expanded(
          child: QuickActionCard(
            icon: Icons.mic_rounded,
            title: 'Record',
            caption: 'New session',
            onTap: onRecord,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: QuickActionCard(
            icon: Icons.folder_outlined,
            title: 'History',
            caption: historyCaption,
            onTap: onHistory,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: QuickActionCard(
            icon: Icons.upload_outlined,
            title: 'Upload',
            caption: 'Coming soon',
            enabled: false,
            onTap: onUpload,
          ),
        ),
      ],
    );
  }
}

class _RecentSessionsHeader extends StatelessWidget {
  const _RecentSessionsHeader({this.onSeeAll});

  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          'Recent sessions',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const Spacer(),
        if (onSeeAll != null)
          TextButton(
            onPressed: onSeeAll,
            child: const Text('See all'),
          ),
      ],
    );
  }
}
