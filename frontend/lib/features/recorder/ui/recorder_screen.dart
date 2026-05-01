import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/audio/local_transcription.dart';
import '../../../core/audio/transcription_router.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/data/transcription_repository.dart';
import '../../../core/services/recording_mode.dart';
import '../../../core/storage/session_storage_service.dart';
import '../../../core/theme/app_radii.dart';
import '../../../core/theme/app_semantic.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/keyboard_shortcuts.dart';
import '../../../core/ui/status_pill.dart';
import '../../../core/utils/constants.dart';
import '../../settings/ui/settings_screen.dart';
import '../../sessions/ui/sessions_screen.dart';
import '../../sessions/ui/widgets/active_session_chip.dart';
import '../../sessions/ui/widgets/sessions_drawer.dart';
import '../../transcription/ui/transcription_view.dart';
import '../../transcription/ui/widgets/diarization_banner.dart';
import '../logic/recorder_controller.dart';
import 'widgets/record_button.dart';
import 'widgets/waveform_placeholder.dart';

class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> {
  final RecorderController _controller = RecorderController();

  String? _lastShownError;
  ProcessingState _previousState = ProcessingState.idle;
  String? _previousActiveSessionId;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    _previousActiveSessionId =
        SessionStorageService.instance.activeSessionId;
    SessionStorageService.instance
        .activeSessionListenable()
        .addListener(_onActiveSessionChanged);
  }

  @override
  void dispose() {
    SessionStorageService.instance
        .activeSessionListenable()
        .removeListener(_onActiveSessionChanged);
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onActiveSessionChanged() {
    final current = SessionStorageService.instance.activeSessionId;
    if (_previousActiveSessionId != null && current == null) {
      _controller.reset();
    }
    _previousActiveSessionId = current;
  }

  void _onControllerChanged() {
    final state = _controller.state;
    if (!mounted) return;

    if (state == ProcessingState.error) {
      final msg = _controller.errorMessage;
      if (msg != null && msg != _lastShownError) {
        _lastShownError = msg;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
    } else {
      _lastShownError = null;
    }

    if (state == ProcessingState.done && _previousState != ProcessingState.done) {
      final outcome = _controller.lastSaveOutcome;
      final message = switch (outcome) {
        SaveOutcome.syncedToCloud => 'Saved & synced',
        SaveOutcome.localOnly => 'Saved locally — will sync when online',
        null => null,
      };
      if (message != null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
          );
      }
    }

    _previousState = state;
  }

  Future<void> _onRecordPressed() async {
    final state = _controller.state;
    if (state == ProcessingState.recording) {
      await _controller.stopAndTranscribe();
      return;
    }
    if (state == ProcessingState.done || state == ProcessingState.error) {
      _controller.reset();
    }
    await _controller.start();
  }

  void _openSessions() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SessionsScreen()),
    );
  }

  Future<void> _confirmAndLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You can sign back in anytime to resync.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AuthService.instance.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final email = AuthService.instance.currentEmail ?? '';
    final isWide = MediaQuery.of(context).size.width >= 720;

    final scaffold = Scaffold(
      drawer: isWide ? null : const SessionsDrawer(),
      appBar: AppBar(
        title: const Text('Speech to Text'),
        actions: [
          IconButton(
            tooltip: 'Sessions',
            icon: const Icon(Icons.folder_outlined),
            onPressed: _openSessions,
          ),
          ValueListenableBuilder(
            valueListenable: SessionStorageService.instance
                .transcriptionLanguageListenable(),
            builder: (context, _, __) {
              final pref = SessionStorageService.instance.transcriptionLanguage
                      ?.toLowerCase() ??
                  kAutoLanguage;
              return PopupMenuButton<String>(
                tooltip: 'Transcription language',
                icon: const Icon(Icons.language_outlined),
                onSelected: (value) async {
                  await SessionStorageService.instance
                      .setTranscriptionLanguage(value);
                },
                itemBuilder: (_) => [
                  CheckedPopupMenuItem<String>(
                    value: kAutoLanguage,
                    checked: pref == kAutoLanguage,
                    child: const Text('Auto'),
                  ),
                  const PopupMenuDivider(),
                  for (final l in kSupportedLanguages)
                    CheckedPopupMenuItem<String>(
                      value: l.code,
                      checked: pref == l.code,
                      child: Text(l.label),
                    ),
                ],
              );
            },
          ),
          ValueListenableBuilder(
            valueListenable: SessionStorageService.instance
                .preferLocalTranscriptionListenable(),
            builder: (context, _, __) {
              final preferLocal = SessionStorageService.instance
                      .preferLocalTranscription ??
                  true;
              final localReady = LocalTranscription.instance.isReady;
              return PopupMenuButton<String>(
                tooltip: 'Account',
                icon: const Icon(Icons.account_circle_outlined),
                onSelected: (value) async {
                  if (value == 'signout') {
                    await _confirmAndLogout();
                  } else if (value == 'toggle_local') {
                    await SessionStorageService.instance
                        .setPreferLocalTranscription(!preferLocal);
                  } else if (value == 'settings') {
                    if (!mounted) return;
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SettingsScreen(),
                      ),
                    );
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem<String>(
                    enabled: false,
                    child: Text(
                      email.isEmpty ? 'Signed in' : email,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const PopupMenuDivider(),
                  CheckedPopupMenuItem<String>(
                    value: 'toggle_local',
                    checked: preferLocal,
                    enabled: localReady,
                    child: Text(
                      localReady
                          ? 'Prefer on-device transcription'
                          : 'On-device unavailable',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'settings',
                    child: ListTile(
                      leading: Icon(Icons.tune),
                      title: Text('Settings'),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'signout',
                    child: ListTile(
                      leading: Icon(Icons.logout),
                      title: Text('Sign out'),
                    ),
                  ),
                ],
              );
            },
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
                Expanded(child: _buildRecorderBody(context)),
              ],
            )
          : _buildRecorderBody(context),
    );

    // Desktop keyboard shortcuts: Space toggles record. Inactive on phones
    // and never fires while a TextField has focus (Focus precedence).
    return KeyboardShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _onRecordPressed,
      },
      child: scaffold,
    );
  }

  Widget _buildRecorderBody(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final state = _controller.state;
          final source = _controller.currentSource;
          final isProcessing = state == ProcessingState.uploading ||
              state == ProcessingState.transcribing ||
              state == ProcessingState.formatting;
          final isRecording = state == ProcessingState.recording;
          final statusLabel = isProcessing ? state.label : null;

          return Column(
            children: [
              // Top progress strip — always in the tree, fades in only while
              // processing so layout never shifts.
              _TopProgressStrip(active: isProcessing),
              const SizedBox(height: AppSpacing.sm),

              // Mode toggle — Voice note (single) vs Conversation (diarized).
              // Hidden mid-recording so users don't try to switch after pressing
              // record.
              if (!_controller.isBusy)
                _ModeToggle(
                  selected: _controller.selectedMode,
                  onChanged: _controller.setMode,
                ),
              if (!_controller.isBusy) const SizedBox(height: AppSpacing.sm),

              // Diarization-fallback banner — only when the most recent
              // diarized recording fell back to flat text.
              DiarizationBanner(
                fallbackReason: _controller.diarizationFallbackReason,
                onDismiss: _controller.dismissDiarizationBanner,
              ),

              // State chip — animated swap between states.
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOut,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.15),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: _statusPillFor(context, state, source),
              ),
              const SizedBox(height: AppSpacing.md),

              const ActiveSessionChip(),

              // Centerpiece — waveform + record button + language chip,
              // floated in flexible space so they sit near the visual middle.
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    WaveformPlaceholder(state: state),
                    const SizedBox(height: AppSpacing.lg),
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: isRecording ? 1.0 : 0.0,
                      child: Text(
                        isRecording ? state.label : '',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: AppSemantic.of(context).recordingAccent,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    RecordButton(
                      state: state,
                      onPressed: isProcessing ? null : _onRecordPressed,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    const _LanguageChip(),
                  ],
                ),
              ),

              // Result area — kept separate from the centerpiece so a long
              // transcript can scroll without pushing the controls off screen.
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  0,
                  AppSpacing.md,
                  AppSpacing.md,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SingleChildScrollView(
                    child: TranscriptionView(
                      statusLabel: statusLabel,
                      text: _controller.transcription,
                      errorMessage: state == ProcessingState.error
                          ? _controller.errorMessage
                          : null,
                      idleHint: _controller.infoMessage ??
                          'Tap the mic to start recording.',
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _statusPillFor(
    BuildContext context,
    ProcessingState state,
    TranscriptionSource? source,
  ) {
    final cs = Theme.of(context).colorScheme;
    final semantic = AppSemantic.of(context);

    switch (state) {
      case ProcessingState.idle:
        return StatusPill(
          key: const ValueKey('idle'),
          icon: Icons.mic_none_rounded,
          label: 'Ready',
          color: cs.onSurfaceVariant,
        );
      case ProcessingState.recording:
        return StatusPill(
          key: const ValueKey('recording'),
          icon: Icons.fiber_manual_record,
          label: 'Recording',
          color: semantic.recordingAccent,
          pulse: true,
        );
      case ProcessingState.uploading:
      case ProcessingState.transcribing:
      case ProcessingState.formatting:
        if (source == TranscriptionSource.local) {
          return StatusPill(
            key: const ValueKey('source-local'),
            icon: Icons.bolt_rounded,
            label: 'On-device',
            color: semantic.processingAccent,
          );
        }
        if (source == TranscriptionSource.cloud) {
          return StatusPill(
            key: const ValueKey('source-cloud'),
            icon: Icons.cloud_outlined,
            label: 'Cloud',
            color: semantic.processingAccent,
          );
        }
        return StatusPill(
          key: const ValueKey('processing'),
          icon: Icons.graphic_eq_rounded,
          label: 'Processing audio',
          color: semantic.processingAccent,
        );
      case ProcessingState.done:
        final label = switch (source) {
          TranscriptionSource.local => 'On-device · done',
          TranscriptionSource.cloud => 'Cloud · done',
          null => 'Saved',
        };
        return StatusPill(
          key: ValueKey('done-${source?.name ?? 'unknown'}'),
          icon: Icons.check_circle_rounded,
          label: label,
          color: semantic.successAccent,
        );
      case ProcessingState.error:
        return StatusPill(
          key: const ValueKey('error'),
          icon: Icons.error_outline_rounded,
          label: 'Error',
          color: cs.error,
        );
    }
  }
}

/// Thin animated progress strip pinned just below the AppBar. Fades in
/// during processing states and out otherwise — never shifts layout.
class _TopProgressStrip extends StatelessWidget {
  const _TopProgressStrip({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 3,
      child: AnimatedOpacity(
        opacity: active ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 180),
        child: const LinearProgressIndicator(minHeight: 3),
      ),
    );
  }
}

/// Two-state segmented toggle for picking the recording mode. Sits just
/// below the top progress strip so it's visible before recording starts.
/// Hidden mid-recording (the parent rebuilds when busy=true).
class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.selected, required this.onChanged});

  final RecordingMode selected;
  final ValueChanged<RecordingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: SegmentedButton<RecordingMode>(
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStatePropertyAll(theme.textTheme.labelMedium),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: AppSpacing.md),
          ),
          foregroundColor: WidgetStatePropertyAll(cs.onSurface),
        ),
        segments: const [
          ButtonSegment<RecordingMode>(
            value: RecordingMode.single,
            icon: Icon(Icons.mic_none_rounded, size: 16),
            label: Text('Voice note'),
          ),
          ButtonSegment<RecordingMode>(
            value: RecordingMode.diarized,
            icon: Icon(Icons.groups_2_outlined, size: 16),
            label: Text('Conversation'),
          ),
        ],
        selected: <RecordingMode>{selected},
        onSelectionChanged: (s) {
          if (s.isNotEmpty) onChanged(s.first);
        },
      ),
    );
  }
}

/// Compact language indicator under the record button. Reads from the
/// existing app_state Hive box so it stays in sync with the AppBar picker.
class _LanguageChip extends StatelessWidget {
  const _LanguageChip();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder(
      valueListenable: SessionStorageService.instance
          .transcriptionLanguageListenable(),
      builder: (context, _, __) {
        final code = SessionStorageService.instance.transcriptionLanguage
                ?.toLowerCase() ??
            kAutoLanguage;
        final label = code == kAutoLanguage ? 'Auto' : languageLabel(code);
        return Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm + 2,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.language_outlined,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.xs + 2),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
