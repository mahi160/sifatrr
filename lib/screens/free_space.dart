import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../cleanup.dart';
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

  /// How far deleting has got; the page is not left meanwhile.
  String? _progress;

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
    for (final m in services.biggest)
      if (m.sizeOnDisk > 0 &&
          (!_watchedOnly || (services.watchIndex.certain(m)?.played ?? false)))
        m,
  ];

  static bool _airing(Media m) => !m.isMovie && m.raw['status'] != 'ended';

  /// What Jellyfin says is watched now; an old answer is not consent.
  Future<void> _checkWatched() async {
    await services.watched.load(force: true);
    if (services.watched.error case final error?) {
      throw ApiException('Cannot check what is watched. $error');
    }
  }

  bool _listed(Media m) => _titles.any((t) => _id(t) == _id(m));

  /// What would be deleted, asked about before anything is.
  Future<List<Cleanup>> _plan(
    List<Media> titles, {
    required bool watched,
    required List<String> failed,
  }) async {
    final plans = <Cleanup>[];
    await _changes.run(() async {
      if (watched) await _checkWatched();
      for (final m in titles) {
        try {
          if (watched && !_listed(m)) {
            throw ApiException('No longer marked watched.');
          }
          plans.add(
            watched && !m.isMovie
                ? await services.planWatched(m)
                : (title: m, whole: true, files: const {}, episodes: const []),
          );
        } catch (e) {
          failed.add('${m.title}: $e');
        }
      }
    });
    return plans;
  }

  Future<bool> _confirm(List<Cleanup> plans) {
    var total = 0;
    var unknown = false;
    final lines = <String>[];
    for (final plan in plans) {
      final m = plan.title;
      if (plan.whole) {
        total += m.sizeOnDisk;
        lines.add(
          '• ${m.title}: ${formatSize(m.sizeOnDisk)}, removed from '
          '${services.arr(movies: m.isMovie).name}',
        );
      } else {
        final sizes = plan.files.values;
        final known = sizes.nonNulls.fold(0, (sum, size) => sum + size);
        final all = sizes.every((size) => size != null);
        total += known;
        unknown |= !all;
        final count = sizes.length == 1 ? '1 file' : '${sizes.length} files';
        lines.add(
          '• ${m.title}: $count of watched episodes, '
          '${all ? formatSize(known) : 'size unknown'}',
        );
      }
    }
    return confirm(
      context,
      title: !unknown
          ? 'Delete ${formatSize(total)} of files?'
          : total > 0
          ? 'Delete at least ${formatSize(total)} of files?'
          : 'Delete these files?',
      body: [
        ...lines,
        '',
        'This cannot be undone.',
        if (plans.any((p) => p.whole))
          'Your import lists will not add removed titles again.',
        if (plans.any((p) => !p.whole))
          'Shows with only some episodes going stay in Sonarr.',
      ].join('\n'),
      action: 'Delete files',
    );
  }

  Future<void> _delete(List<Media> titles) async {
    final watched = _watchedOnly;
    final failed = <String>[];
    final plans = await _plan(titles, watched: watched, failed: failed);
    if (!mounted) return;
    if (plans.isNotEmpty) {
      if (!await _confirm(plans) || !mounted) return;
      await _changes.run(() async {
        if (watched) await _checkWatched();
        // One at a time, so a failure names its title and the rest still go.
        final touched = <bool>{};
        for (final (i, plan) in plans.indexed) {
          final m = plan.title;
          setState(() => _progress = 'Deleting ${i + 1} of ${plans.length}…');
          try {
            if (watched && !_listed(m)) {
              throw ApiException('No longer marked watched.');
            }
            if (watched && !m.isMovie) {
              touched.add(m.isMovie);
              await services.clearWatched(plan, refresh: false);
            } else {
              touched.add(m.isMovie);
              await services.delete(m, files: true, refresh: false);
            }
            _chosen.remove(_id(m));
          } catch (e) {
            failed.add('${m.title}: $e');
          }
        }
        // Each server's lists once, after everything, failures included.
        await Future.wait([
          for (final movies in touched) services.changed(movies: movies),
        ]);
      });
      if (mounted) setState(() => _progress = null);
    }
    if (failed.isEmpty) return _changes.say('Deleted');
    if (!mounted) return _changes.say(failed.join('\n'));
    // Stays until read: what was and was not deleted matters.
    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: surface,
        scrollable: true,
        title: const Text('Not everything was deleted'),
        content: Text(failed.join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
    if (again != true || !mounted) return;
    // What failed is still selected; it is reviewed and confirmed afresh.
    final left = [
      for (final m in _titles)
        if (_chosen.contains(_id(m))) m,
    ];
    if (left.isNotEmpty) await _delete(left);
  }

  @override
  Widget build(BuildContext context) {
    final jellyfin = services.jellyfin.configured;
    final user = services.jellyfinUser;
    return PopScope(
      canPop: _progress == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _changes.say('Still deleting. Wait for it to finish.');
      },
      child: _screen(jellyfin, user),
    );
  }

  Widget _screen(bool jellyfin, String user) {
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
                          onTap: _changes.busy
                              ? null
                              : () => setState(() {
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
        listenable: Listenable.merge([
          _changes,
          ...services.libraries,
          if (jellyfin) services.watched,
        ]),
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
                  _progress ??
                      (titles.isEmpty
                          ? 'Select what to delete'
                          // How much of a watched show goes is not known yet.
                          : _watchedOnly && titles.any((m) => !m.isMovie)
                          ? 'Review ${titles.length} to delete'
                          : 'Delete ${titles.length} • ${formatSize(size)}'),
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
        child: Artwork(
          url: m.poster,
          title: m.title,
          decorative: true,
          width: 40,
          radius: 8,
        ),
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
      onTap: _changes.busy ? null : () => widget.onOpen(m),
    );
  }
}
