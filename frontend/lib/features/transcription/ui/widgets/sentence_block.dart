import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/storage/translation_cache.dart';
import '../../../../core/ui/ai_badge.dart';
import '../../../../core/utils/constants.dart';
import '../../../../core/utils/sentence_splitter.dart';
import 'language_picker_sheet.dart';

/// One sentence inside a transcription detail view.
///
/// Renders the source text, a small "Translate" icon button, and any
/// already-fetched translations stacked beneath. Caches translations in
/// [TranslationCache] so re-opening the screen restores them without an
/// API call.
class SentenceBlock extends StatefulWidget {
  const SentenceBlock({
    super.key,
    required this.transcriptionId,
    required this.sentenceIndex,
    required this.sentence,
  });

  final String transcriptionId;
  final int sentenceIndex;
  final Sentence sentence;

  @override
  State<SentenceBlock> createState() => _SentenceBlockState();
}

class _SentenceBlockState extends State<SentenceBlock> {
  final Map<String, String> _translations = {};
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
  }

  void _hydrateFromCache() {
    final cached = TranslationCache.instance.allFor(
      transcriptionId: widget.transcriptionId,
      sentenceIndex: widget.sentenceIndex,
      sourceText: widget.sentence.text,
    );
    if (cached.isNotEmpty) {
      setState(() => _translations.addAll(cached));
    }
  }

  Future<void> _onTranslateTapped() async {
    final lang = await showLanguagePickerSheet(context);
    if (lang == null || !mounted) return;

    // Cache hit — just re-render. (Hydration covers cold open; this
    // covers tapping the same language a second time after dismissing.)
    final cached = TranslationCache.instance.get(
      transcriptionId: widget.transcriptionId,
      sentenceIndex: widget.sentenceIndex,
      targetLang: lang,
      sourceText: widget.sentence.text,
    );
    if (cached != null) {
      setState(() => _translations[lang] = cached);
      return;
    }

    setState(() => _loading = true);
    final api = ApiService();
    try {
      final token =
          Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null) {
        throw ApiException(
          'You need to be signed in to translate.',
          ApiErrorKind.server,
          statusCode: 401,
        );
      }
      final translated = await api.translateText(
        text: widget.sentence.text,
        targetLang: lang,
        accessToken: token,
      );
      await TranslationCache.instance.put(
        transcriptionId: widget.transcriptionId,
        sentenceIndex: widget.sentenceIndex,
        targetLang: lang,
        sourceText: widget.sentence.text,
        translated: translated,
      );
      if (!mounted) return;
      setState(() => _translations[lang] = translated);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      api.dispose();
      if (mounted) setState(() => _loading = false);
    }
  }

  void _dismissTranslation(String lang) {
    setState(() => _translations.remove(lang));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            widget.sentence.text,
            style: theme.textTheme.bodyLarge,
          ),
          Row(
            children: [
              IconButton(
                tooltip: _loading ? 'Translating…' : 'Translate sentence',
                onPressed: _loading ? null : _onTranslateTapped,
                icon: _loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.translate, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          for (final entry in _translations.entries)
            _TranslationCard(
              langCode: entry.key,
              translated: entry.value,
              onDismiss: () => _dismissTranslation(entry.key),
            ),
        ],
      ),
    );
  }
}

class _TranslationCard extends StatelessWidget {
  const _TranslationCard({
    required this.langCode,
    required this.translated,
    required this.onDismiss,
  });

  final String langCode;
  final String translated;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 4, left: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(
            color: theme.colorScheme.primary.withAlpha(120),
            width: 3,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      languageLabel(langCode),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const AiBadge(label: 'AI translated'),
                  ],
                ),
                const SizedBox(height: 4),
                SelectableText(
                  translated,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            iconSize: 16,
            onPressed: onDismiss,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}
