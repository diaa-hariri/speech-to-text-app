import 'package:flutter/material.dart';

import '../../../core/audio/whisper_model_manager.dart';

/// Self-contained card that drives the Whisper-model lifecycle UI.
/// Subscribes to [WhisperModelManager] and renders one of four states
/// (absent / downloading / validating / ready) plus an error banner.
class WhisperModelCard extends StatefulWidget {
  const WhisperModelCard({super.key});

  @override
  State<WhisperModelCard> createState() => _WhisperModelCardState();
}

class _WhisperModelCardState extends State<WhisperModelCard> {
  final _manager = WhisperModelManager.instance;

  @override
  void initState() {
    super.initState();
    _manager.addListener(_onChange);
  }

  @override
  void dispose() {
    _manager.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _confirmAndDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete on-device model?'),
        content: const Text(
          'You can re-download it any time. Recordings will go to the '
          'cloud transcription API in the meantime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _manager.delete();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _manager.status;
    final error = _manager.errorMessage;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.memory, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text('Whisper model', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            _statusLine(theme, status),
            if (status == WhisperModelStatus.downloading ||
                status == WhisperModelStatus.validating) ...[
              const SizedBox(height: 12),
              _progressBar(),
            ],
            if (error != null && status == WhisperModelStatus.error) ...[
              const SizedBox(height: 12),
              _errorBanner(theme, error),
            ],
            const SizedBox(height: 16),
            _actions(theme, status),
          ],
        ),
      ),
    );
  }

  // ── per-state rendering ───────────────────────────────────────────

  Widget _statusLine(ThemeData theme, WhisperModelStatus status) {
    switch (status) {
      case WhisperModelStatus.absent:
        final partial = _manager.downloadedBytes > 0;
        return Text(
          partial
              ? 'Partial download present (${_fmtMb(_manager.downloadedBytes)} so far). Tap Download to resume.'
              : 'Free up cloud transcription costs by downloading the on-device '
                  'model. Recordings up to 30 seconds will then transcribe locally, '
                  'free of charge.',
          style: theme.textTheme.bodyMedium,
        );
      case WhisperModelStatus.downloading:
        final received = _fmtMb(_manager.downloadedBytes);
        final total = _manager.totalBytes > 0
            ? ' / ${_fmtMb(_manager.totalBytes)}'
            : '';
        final pct = _manager.totalBytes > 0
            ? ' (${(_manager.progress * 100).toStringAsFixed(0)}%)'
            : '';
        return Text(
          'Downloading… $received$total$pct',
          style: theme.textTheme.bodyMedium,
        );
      case WhisperModelStatus.validating:
        return Text(
          'Validating download…',
          style: theme.textTheme.bodyMedium,
        );
      case WhisperModelStatus.ready:
        return Row(
          children: [
            Icon(Icons.check_circle,
                size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Text(
              'Model ready',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        );
      case WhisperModelStatus.error:
        return Text(
          'Download failed.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.error),
        );
    }
  }

  Widget _progressBar() {
    final p = _manager.progress;
    return LinearProgressIndicator(
      value: p > 0 ? p : null, // null = indeterminate while we wait for total
      minHeight: 6,
      borderRadius: BorderRadius.circular(4),
    );
  }

  Widget _errorBanner(ThemeData theme, String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        message,
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onErrorContainer),
      ),
    );
  }

  Widget _actions(ThemeData theme, WhisperModelStatus status) {
    switch (status) {
      case WhisperModelStatus.absent:
      case WhisperModelStatus.error:
        final partial = _manager.downloadedBytes > 0;
        return FilledButton.icon(
          onPressed: _manager.download,
          icon: const Icon(Icons.download),
          label: Text(
            partial ? 'Resume download' : 'Download model (~140 MB)',
          ),
        );
      case WhisperModelStatus.downloading:
        return OutlinedButton.icon(
          onPressed: _manager.cancel,
          icon: const Icon(Icons.close),
          label: const Text('Cancel'),
        );
      case WhisperModelStatus.validating:
        return const SizedBox(
          height: 36,
          child: Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      case WhisperModelStatus.ready:
        return OutlinedButton.icon(
          onPressed: _confirmAndDelete,
          icon: const Icon(Icons.delete_outline),
          label: const Text('Delete model'),
        );
    }
  }

  static String _fmtMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
  }
}
