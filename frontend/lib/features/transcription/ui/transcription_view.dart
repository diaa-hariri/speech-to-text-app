import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/skeleton.dart';

/// Pure presentational widget — owns no recording state. The caller passes
/// primitive props so this widget can be reused outside the recorder feature.
class TranscriptionView extends StatelessWidget {
  const TranscriptionView({
    super.key,
    required this.text,
    this.statusLabel,
    this.errorMessage,
    this.idleHint,
  });

  /// When non-null, renders a spinner with this label (e.g. "Transcribing…").
  final String? statusLabel;
  final String? text;
  final String? errorMessage;
  final String? idleHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (statusLabel != null && statusLabel!.isNotEmpty) {
      // Document-style shimmer placeholder during processing — feels
      // less "spinner-trapped", more "the text is on its way."
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonParagraph(),
                const SizedBox(height: AppSpacing.md),
                Text(
                  statusLabel!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (errorMessage != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          errorMessage!,
          style: TextStyle(color: theme.colorScheme.error),
          textAlign: TextAlign.center,
        ),
      );
    }

    final value = text ?? '';
    if (value.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          idleHint ?? 'Tap the mic to start recording.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(value, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('Copy'),
                onPressed: () => copyToClipboard(context, value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> copyToClipboard(BuildContext context, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied to clipboard'),
        duration: Duration(seconds: 1),
      ),
    );
  }
}
