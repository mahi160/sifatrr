import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'downloads.dart';
import 'free_space.dart';

/// What the servers are doing, what is wrong with them and how full they are.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media) onOpen;

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> with Polling {
  final _changes = Changes();
  List<Disk> _disks = const [];

  Services get services => widget.services;

  @override
  Duration get every => const Duration(seconds: 5);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changes.messenger = ScaffoldMessenger.of(context);
  }

  @override
  void initState() {
    super.initState();
    _loadDisks();
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  @override
  Future<void> poll() async {
    await Future.wait([for (final q in services.queues) q.load(force: true)]);
  }

  Future<void> _loadDisks() async {
    try {
      final disks = await services.disks();
      if (mounted) setState(() => _disks = disks);
    } catch (_) {
      // The lists above already say the server is out of reach.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Activity')),
      body: Synced(
        resources: [...services.queues, ...services.healths],
        builder: (context, errors) {
          final downloads = services.downloads
            ..sort((a, b) => a.stuck == b.stuck ? 0 : (a.stuck ? -1 : 1));
          final problems = services.problems;
          const quiet = EdgeInsets.symmetric(horizontal: 16);
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16,
            ),
            children: [
              Errors(errors),
              const SectionHeader('Downloads'),
              if (downloads.isEmpty)
                const Padding(
                  padding: quiet,
                  child: Text(
                    'Nothing is downloading.',
                    style: TextStyle(color: muted),
                  ),
                ),
              for (final d in downloads)
                DownloadCard(
                  d,
                  onTap: () => manageDownload(context, services, _changes, d),
                ),
              if (problems.isNotEmpty) ...[
                const SectionHeader('Problems'),
                for (final p in problems) _problem(p),
              ],
              if (_disks.isNotEmpty) ...[
                const SectionHeader('Storage'),
                for (final disk in _disks) _disk(disk),
                Padding(
                  padding: quiet,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => FreeSpaceScreen(
                            services: services,
                            onOpen: widget.onOpen,
                          ),
                        ),
                      );
                      if (mounted) await _loadDisks();
                    },
                    icon: const Icon(Icons.cleaning_services_outlined),
                    label: const Text('Free up space'),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _problem(Problem p) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        leading: const Icon(Icons.warning_amber_rounded, color: wanted),
        title: Text(
          p.message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13),
        ),
        subtitle: Text(
          '${p.server} • Tap for more',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
        onTap: () => showOptions<void>(
          context,
          (_) => [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(p.message),
            ),
            if (p.help != null)
              ListTile(
                leading: const Icon(Icons.open_in_new),
                title: const Text('How to fix this'),
                onTap: () => openLink(context, p.help!),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _disk(Disk disk) {
    final used = disk.total > 0 ? 1 - disk.free / disk.total : 0.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatSize(disk.free)} free of ${formatSize(disk.total)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: used,
            minHeight: 8,
            borderRadius: BorderRadius.circular(4),
            color: used > 0.9 ? wanted : good,
            backgroundColor: outline,
          ),
          const SizedBox(height: 4),
          Text(
            // The top folders say which disk this is; all of them are noise.
            {for (final f in disk.folders) '/${f.split('/')[1]}'}.join('  '),
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
