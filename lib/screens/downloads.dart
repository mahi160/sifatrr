import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../diagnostics.dart';
import '../media.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

/// What the download client is doing for one title, refreshed while open.
class Downloads extends StatefulWidget {
  const Downloads({
    super.key,
    required this.media,
    required this.services,
    required this.changes,
    required this.onFinished,
  });

  final Media media;
  final Services services;
  final Changes changes;

  /// A download left the queue, so the library has probably changed.
  final VoidCallback onFinished;

  @override
  State<Downloads> createState() => _DownloadsState();
}

class _DownloadsState extends State<Downloads> with Polling {
  List<Download> _items = const [];
  DateTime? _checked;
  bool _failed = false;

  @override
  Duration get every => const Duration(seconds: 5);

  @override
  Future<void> poll() async {
    try {
      final items = await widget.services.downloadsOf(widget.media);
      if (!mounted) return;
      final keys = {for (final d in items) d.key};
      final finished = _items.any((old) => !keys.contains(old.key));
      setState(() {
        _items = items;
        _checked = widget.services.now();
        _failed = false;
      });
      if (finished) widget.onFinished();
    } catch (e) {
      diagnose('download progress', e);
      // What was there stays, marked as old: nothing is known to have ended.
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty && !_failed) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_items.isNotEmpty) const SectionHeader('Downloading'),
        for (final item in _items)
          DownloadCard(
            item,
            removing: widget.changes.item == (item.isMovie, item.key),
            onTap: widget.changes.busy
                ? null
                : () async {
                    await manageDownload(
                      context,
                      widget.services,
                      widget.changes,
                      item,
                    );
                    if (mounted) await pollNow();
                  },
          ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              _checked == null
                  ? 'Download progress is unavailable.'
                  : 'Download progress is not updating. Last checked '
                        '${TimeOfDay.fromDateTime(_checked!).format(context)}.',
              style: const TextStyle(color: wanted, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

class DownloadCard extends StatelessWidget {
  const DownloadCard(
    this.download, {
    super.key,
    required this.onTap,
    this.removing = false,
  });

  final Download download;
  final VoidCallback? onTap;
  final bool removing;

  @override
  Widget build(BuildContext context) {
    final d = download;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          d.title,
                          if (d.detail.isNotEmpty) d.detail,
                        ].join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right, size: 18, color: muted),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: d.done,
                  color: d.stuck ? wanted : busy,
                  backgroundColor: outline,
                ),
                const SizedBox(height: 8),
                Text(
                  removing ? 'Removing…' : d.progressText,
                  style: TextStyle(
                    color: d.stuck ? wanted : muted,
                    fontSize: 12,
                  ),
                ),
                if (d.problems.firstOrNull case final problem?)
                  Text(
                    problem,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Everything about one download, and the two ways to give up on it.
Future<void> manageDownload(
  BuildContext context,
  Services services,
  Changes changes,
  Download download,
) async {
  final server = services.arr(movies: download.isMovie).name;
  final blocklist = await showOptions<bool>(
    context,
    (context) => [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              download.title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(download.release, style: const TextStyle(color: muted)),
            const SizedBox(height: 4),
            Text(download.progressText),
            for (final problem in download.problems)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(problem, style: const TextStyle(color: wanted)),
              ),
          ],
        ),
      ),
      ListTile(
        leading: const Icon(Icons.autorenew),
        title: const Text('Remove and blocklist'),
        subtitle: Text('$server will not pick this release again'),
        onTap: () => Navigator.pop(context, true),
      ),
      ListTile(
        leading: const Icon(Icons.delete_outline),
        title: const Text('Remove'),
        subtitle: const Text('Cancels the download'),
        onTap: () => Navigator.pop(context, false),
      ),
    ],
  );
  if (blocklist == null || !context.mounted) return;
  final sure = await confirm(
    context,
    title: 'Remove this download?',
    body: 'What has been downloaded so far is deleted.',
    action: 'Remove download',
  );
  if (!sure) return;
  await changes.run(
    () => services.removeDownload(download, blocklist: blocklist),
    done: 'Removed ${download.title}',
    item: (download.isMovie, download.key),
  );
}
