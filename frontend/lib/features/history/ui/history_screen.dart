import 'package:flutter/material.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/data/transcription_repository.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/storage/transcription_item.dart';
import '../../../core/ui/empty_state.dart';
import 'transcription_detail_screen.dart';
import 'widgets/history_tile.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    // Background refresh whenever the user opens history. Local Hive renders
    // immediately; cloud rows merge in as they arrive.
    _refreshFromCloud();
  }

  Future<void> _refreshFromCloud() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await TranscriptionRepository.instance.sync();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final storage = StorageService.instance;
    final userId = AuthService.instance.currentUserId;

    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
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
            valueListenable: storage.listenable(),
            builder: (context, _, __) {
              final List<TranscriptionItem> items =
                  userId == null ? const [] : storage.allForUser(userId);
              if (items.isEmpty) {
                return ListView(
                  // Wrap in ListView so RefreshIndicator still works on empty.
                  children: const [
                    SizedBox(height: 120),
                    EmptyState(
                      icon: Icons.history,
                      title: 'No transcriptions yet',
                      subtitle:
                          'Recordings you make will appear here and sync '
                          'across devices.',
                    ),
                  ],
                );
              }
              return ListView.separated(
                itemCount: items.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return HistoryTile(
                    item: item,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TranscriptionDetailScreen(item: item),
                      ),
                    ),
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

