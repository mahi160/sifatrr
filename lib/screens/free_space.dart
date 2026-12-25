import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';

/// The biggest things on disk, watched ones first in mind, to delete together.
class FreeSpaceScreen extends StatefulWidget {
  const FreeSpaceScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media) onOpen;

  @override
  State<FreeSpaceScreen> createState() => _FreeSpaceScreenState();
}

class _FreeSpaceScreenState extends State<FreeSpaceScreen> {
  late bool _watchedOnly = services.jellyfin.configured;
  final _chosen = <(bool, int)>{};
  final _changes = Changes();

  Services get services => widget.services;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changes.messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  (bool, int) _id(Media m) => (m.isMovie, m.id);

  List<Media> get _titles => [
    for (final m in services.owned)
      if (m.sizeOnDisk > 0 &&
          (!_watchedOnly || (services.watchIndex.find(m)?.played ?? false)))
        m,
  ]..sort((a, b) => b.sizeOnDisk.compareTo(a.sizeOnDisk));

  static bool _airing(Media m) => !m.isMovie && m.raw['status'] != 'ended';

  Future<void> _delete(List<Media> titles) async {
    final size = formatSize(titles.fold(0, (sum, m) => sum + m.sizeOnDisk));
    final watched = _watchedOnly;
    final sure = await confirm(
      context,
      title: 'Delete $size of files?',
      body: [
        for (final m in titles) '• ${m.title}',
        '',
        'This cannot be undone. Your import lists will not add these again.',
        if (watched && titles.any(_airing))
          'Shows still airing stay in Sonarr; only watched episodes go.',
      ].join('\n'),
      action: 'Delete files',
    );
    if (!sure || !mounted) return;
    final failed = <String>[];
    await _changes.run(() async {
      // One at a time, so a failure names its title and the rest still go.
      for (final m in titles) {
        try {
          if (watched && !m.isMovie) {
            await services.clearWatched(m);
          } else {
            await services.delete(m, files: true);
          }
          _chosen.remove(_id(m));
        } catch (e) {
          failed.add('${m.title}: $e');
        }
      }
    });
    if (failed.isNotEmpty) {
      _changes.say(failed.join('\n'));
    } else {
      _changes.say('Deleted');
    }
  }

  @override
  Widget build(BuildContext context) {
    final jellyfin = services.jellyfin.configured;
    final user = services.jellyfinUser;
    return Scaffold(
      appBar: AppBar(title: const Text('Free up space')),
      body: ListenableBuilder(
        listenable: _changes,
        builder: (context, _) => Column(
          children: [
            if (jellyfin)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (label, value) in [
                        ('Watched', true),
                        ('Everything', false),
                      ])
                        Pill(
                          label: label,
                          selected: _watchedOnly == value,
                          onTap: () => setState(() {
                            _watchedOnly = value;
                            _chosen.clear();
                          }),
                        ),
                    ],
                  ),
                ),
              ),
            if (_changes.busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: Synced(
                resources: [
                  ...services.libraries,
                  if (jellyfin) services.watched,
                ],
                builder: (context, errors) {
                  final titles = _titles;
                  return ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: titles.length + 1,
                    itemBuilder: (context, i) {
                      if (i > 0) return _row(titles[i - 1]);
                      return Column(
                        children: [
                          Errors(errors),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            child: Text(
                              titles.isEmpty
                                  ? 'Nothing to delete here.'
                                  : _watchedOnly
                                  ? 'Watched by '
                                        '${user.isEmpty ? 'you' : user} on '
                                        'Jellyfin, biggest first. Others may '
                                        'not have seen them.'
                                  : 'Everything on disk, biggest first.',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: Listenable.merge([_changes, ...services.libraries]),
        builder: (context, _) {
          final titles = [
            for (final m in _titles)
              if (_chosen.contains(_id(m))) m,
          ];
          final size = titles.fold(0, (sum, m) => sum + m.sizeOnDisk);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: FilledButton(
                onPressed: titles.isEmpty || _changes.busy
                    ? null
                    : () => _delete(titles),
                child: Text(
                  titles.isEmpty
                      ? 'Select what to delete'
                      : 'Delete ${titles.length} • ${formatSize(size)}',
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _row(Media m) {
    final watched = services.watchIndex.find(m)?.played ?? false;
    final chosen = _chosen.contains(_id(m));
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: SizedBox(
        width: 40,
        height: 58,
        child: Artwork(url: m.poster, title: m.title, width: 40, radius: 8),
      ),
      title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          formatSize(m.sizeOnDisk),
          m.isMovie ? 'Movie' : 'Show',
          if (watched && !_watchedOnly) 'Watched',
          if (_airing(m)) 'Still airing',
        ].join(' • '),
        style: const TextStyle(color: muted, fontSize: 12),
      ),
      trailing: Checkbox(
        value: chosen,
        semanticLabel: 'Select ${m.title}',
        onChanged: _changes.busy
            ? null
            : (_) => setState(
                () => chosen ? _chosen.remove(_id(m)) : _chosen.add(_id(m)),
              ),
      ),
      onTap: () => widget.onOpen(m),
    );
  }
}
