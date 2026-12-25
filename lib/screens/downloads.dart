import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';

/// What the download client is doing for one title, refreshed while open.
class Downloads extends StatefulWidget {
  const Downloads({
    super.key,
    required this.media,
    required this.services,
    required this.onFinished,
  });

  final Media media;
  final Services services;

  /// A download left the queue, so the library has probably changed.
  final VoidCallback onFinished;

  @override
  State<Downloads> createState() => _DownloadsState();
}

class _DownloadsState extends State<Downloads> with Polling {
  List<Map<String, dynamic>> _items = const [];

  @override
  Duration get every => const Duration(seconds: 5);

  @override
  Future<void> poll() async {
    try {
      // A season pack is listed once per episode.
      final unique = <Object?, Map<String, dynamic>>{
        for (final record in await widget.services.queue(widget.media))
          record['downloadId'] ?? record['id']: record,
      };
      if (!mounted) return;
      final finished = _items.any(
        (old) => !unique.containsKey(old['downloadId'] ?? old['id']),
      );
      setState(() => _items = unique.values.toList());
      if (finished) widget.onFinished();
    } catch (_) {
      // Server errors already show where the library loads.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Downloading'),
        for (final item in _items) _Download(item),
      ],
    );
  }
}

class _Download extends StatelessWidget {
  const _Download(this.item);

  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final size = (item['size'] as num?)?.toDouble() ?? 0;
    final left = (item['sizeleft'] as num?)?.toDouble() ?? size;
    final done = size > 0 ? (1 - left / size).clamp(0.0, 1.0) : 0.0;
    final problem =
        item['errorMessage'] as String? ??
        (item['statusMessages'] as List?)?.firstOrNull?['title'] as String?;
    final state = switch (item['status']) {
      'downloading' => 'Downloading',
      'queued' => 'Queued',
      'paused' => 'Paused',
      'completed' => 'Waiting to import',
      'delay' => 'Delayed',
      _ => 'Needs attention',
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item['title'] as String? ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: done),
          const SizedBox(height: 8),
          Text(
            [
              state,
              '${(done * 100).round()}%',
              if (size > 0) formatSize(size.round()),
              if (item['timeleft'] case final String time) '$time left',
            ].join(' • '),
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          if (problem != null)
            Text(
              problem,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
        ],
      ),
    );
  }
}
