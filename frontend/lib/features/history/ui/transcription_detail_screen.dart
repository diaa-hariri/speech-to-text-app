import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/data/transcription_repository.dart';
import '../../../core/services/api_service.dart';
import '../../../core/storage/transcription_item.dart';
import '../../../core/theme/app_radii.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ai_badge.dart';
import '../../../core/utils/sentence_splitter.dart';
import '../../transcription/ui/transcription_view.dart';
import '../../transcription/ui/widgets/diarization_banner.dart';
import '../../transcription/ui/widgets/sentence_block.dart';

/// Document-style transcription view (Phase 2 redesign).
///
/// - Centered, max-width body (~720 px) on wide screens for comfortable reading.
/// - Editable title via inline TextField (pencil toggle).
/// - Action row: Copy / Share / Edit / Generate-title (existing).
/// - AI badge near AI-generated title.
/// - Per-sentence translate buttons preserved.
class TranscriptionDetailScreen extends StatefulWidget {
  const TranscriptionDetailScreen({super.key, required this.item});

  final TranscriptionItem item;

  @override
  State<TranscriptionDetailScreen> createState() =>
      _TranscriptionDetailScreenState();
}

class _TranscriptionDetailScreenState extends State<TranscriptionDetailScreen> {
  late TranscriptionItem _item = widget.item;
  bool _generating = false;
  bool _editingTitle = false;
  late final TextEditingController _titleCtrl =
      TextEditingController(text: _item.title ?? '');
  final FocusNode _titleFocus = FocusNode();
  final ApiService _api = ApiService();

  @override
  void dispose() {
    _titleCtrl.dispose();
    _titleFocus.dispose();
    _api.dispose();
    super.dispose();
  }

  // ── Actions ────────────────────────────────────────────────────────

  void _copyAll() {
    TranscriptionView.copyToClipboard(context, _item.text);
  }

  Future<void> _share() async {
    final title = _item.title;
    final body = (title != null && title.isNotEmpty)
        ? '$title\n\n${_item.text}'
        : _item.text;
    await Share.share(body, subject: title);
  }

  void _startEditingTitle() {
    setState(() {
      _titleCtrl.text = _item.title ?? '';
      _editingTitle = true;
    });
    Future<void>.delayed(const Duration(milliseconds: 50), () {
      if (mounted) _titleFocus.requestFocus();
    });
  }

  Future<void> _commitTitleEdit() async {
    if (!_editingTitle) return;
    final newTitle = _titleCtrl.text.trim();
    final wasTitle = _item.title ?? '';
    setState(() => _editingTitle = false);
    if (newTitle == wasTitle) return; // nothing to save

    final updated = _item.copyWith(
      title: newTitle.isEmpty ? null : newTitle,
      updatedAt: DateTime.now(),
    );
    setState(() => _item = updated);
    try {
      await TranscriptionRepository.instance.save(updated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save title: $e')),
      );
    }
  }

  Future<void> _onGenerateTitle() async {
    if (_generating) return;
    setState(() => _generating = true);
    try {
      final token =
          Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null) {
        throw ApiException(
          'You need to be signed in to generate a title.',
          ApiErrorKind.server,
          statusCode: 401,
        );
      }
      final result = await _api.compose(
        text: _item.text,
        accessToken: token,
        wantTitle: true,
      );
      final newTitle = result.title;
      if (newTitle == null || newTitle.isEmpty) {
        throw ApiException(
          'Server returned an empty title.',
          ApiErrorKind.badResponse,
        );
      }
      final updated = _item.copyWith(
        title: newTitle,
        updatedAt: DateTime.now(),
      );
      await TranscriptionRepository.instance.save(updated);
      if (!mounted) return;
      setState(() {
        _item = updated;
        _titleCtrl.text = newTitle;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          action: SnackBarAction(label: 'Retry', onPressed: _onGenerateTitle),
        ),
      );
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  // ── Build ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transcription'),
        actions: [
          IconButton(
            tooltip: _generating ? 'Generating title…' : 'Generate title',
            onPressed: _generating ? null : _onGenerateTitle,
            icon: _generating
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _titleRow(context),
                  const SizedBox(height: AppSpacing.sm),
                  _metaRow(context),
                  const SizedBox(height: AppSpacing.md),
                  _actionRow(context),
                  const SizedBox(height: AppSpacing.lg),
                  _body(context),
                  const SizedBox(height: AppSpacing.xl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleRow(BuildContext context) {
    final theme = Theme.of(context);
    final title = _item.title;
    final hasTitle = title != null && title.isNotEmpty;

    if (_editingTitle) {
      return TextField(
        controller: _titleCtrl,
        focusNode: _titleFocus,
        autofocus: true,
        style: theme.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
        decoration: const InputDecoration(
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
          hintText: 'Untitled',
        ),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _commitTitleEdit(),
        onTapOutside: (_) => _commitTitleEdit(),
      );
    }

    if (!hasTitle) {
      return InkWell(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        onTap: _startEditingTitle,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Text(
            'Untitled',
            style: theme.textTheme.headlineMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            onTap: _startEditingTitle,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Text(
                title,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.sm),
          child: AiBadge(),
        ),
      ],
    );
  }

  Widget _metaRow(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final created = _item.createdAt.toLocal();
    final stamp =
        '${created.year.toString().padLeft(4, '0')}-${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')} '
        '${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
    return Row(
      children: [
        Icon(Icons.schedule, size: 14, color: cs.onSurfaceVariant),
        const SizedBox(width: AppSpacing.xs + 2),
        Text(
          stamp,
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Text(
          '${_item.text.split(RegExp(r"\s+")).length} words',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _actionRow(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      children: [
        TextButton.icon(
          onPressed: _copyAll,
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
        ),
        TextButton.icon(
          onPressed: _share,
          icon: const Icon(Icons.ios_share, size: 18),
          label: const Text('Share'),
        ),
        TextButton.icon(
          onPressed: _editingTitle ? _commitTitleEdit : _startEditingTitle,
          icon: Icon(_editingTitle ? Icons.check : Icons.edit, size: 18),
          label: Text(_editingTitle ? 'Save' : 'Edit title'),
        ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final segments = _item.segments;

    // Diarized recordings with speaker labels render speaker-grouped blocks.
    // Recordings that fell back to flat text (or were always single-mode) use
    // the existing SentenceBlock rendering — preserving the per-sentence
    // translate UI for those rows.
    if (segments != null && segments.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final seg in segments) _SpeakerBlock(segment: seg),
        ],
      );
    }

    // Retrospective fallback banner: this row was *intended* to be diarized
    // but didn't get speaker labels (transient outage at record time, or
    // single-speaker detection). Single-mode rows have mode='single' or
    // null, neither of which triggers this.
    final fallbackBanner = (_item.mode == 'diarized')
        ? const DiarizationBanner(fallbackReason: 'provider_unavailable')
        : const SizedBox.shrink();

    final sentences = splitSentences(_item.text);

    if (sentences.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          fallbackBanner,
          SelectableText(
            _item.text,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontSize: 17,
              height: 1.6,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        fallbackBanner,
        for (int i = 0; i < sentences.length; i++)
          SentenceBlock(
            transcriptionId: _item.id,
            sentenceIndex: i,
            sentence: sentences[i],
          ),
      ],
    );
  }
}

/// One speaker turn rendered with a label header and the segment text.
/// Selectable so users can copy individual turns. No translate button —
/// translation is not session-aware enough to handle speaker context yet.
class _SpeakerBlock extends StatelessWidget {
  const _SpeakerBlock({required this.segment});

  final TranscriptionSegment segment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            segment.speakerLabel,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: cs.primary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          SelectableText(
            segment.text,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontSize: 17,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
