import 'package:flutter/material.dart';

import '../../../../core/storage/session_storage_service.dart';
import '../../../../core/utils/constants.dart';

/// Modal bottom sheet that asks the user which language to translate into.
///
/// Pre-highlights the last-used target language (persisted in `app_state`
/// via `SessionStorageService.lastTranslateLanguage`) so power users can
/// tap-and-go.
///
/// Returns the selected ISO-639-1 code, or null if dismissed.
Future<String?> showLanguagePickerSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => const _LanguagePickerSheet(),
  );
}

class _LanguagePickerSheet extends StatelessWidget {
  const _LanguagePickerSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lastUsed = SessionStorageService.instance.lastTranslateLanguage;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                'Translate to…',
                style: theme.textTheme.titleMedium,
              ),
            ),
            for (final l in kSupportedLanguages)
              ListTile(
                leading: Icon(
                  l.code == lastUsed
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: l.code == lastUsed
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(l.label),
                onTap: () async {
                  await SessionStorageService.instance
                      .setLastTranslateLanguage(l.code);
                  if (!context.mounted) return;
                  Navigator.of(context).pop(l.code);
                },
              ),
          ],
        ),
      ),
    );
  }
}
