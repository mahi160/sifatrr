import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';
import 'releases.dart';

/// A show's seasons; open one to see and manage its episodes.
class Seasons extends StatefulWidget {
  const Seasons({
    super.key,
    required this.media,
    required this.services,
    required this.changes,
    this.jellyfin,
  });

  final Media media;
  final Services services;
  final Changes changes;

  /// The show on Jellyfin, when it is there.
  final JellyItem? jellyfin;

  @override
  State<Seasons> createState() => _SeasonsState();
}

class _SeasonsState extends State<Seasons> {
  /// Each season's episodes, in order.
  Map<int, List<Map<String, dynamic>>>? _episodes;
  String? _error;
  Map<(int, int), JellyItem> _watched = const {};
  String? _watchedError;

  /// The latest requests; answers to earlier ones are dropped.
  int _episodeRequest = 0, _watchedRequest = 0;
  final _open = <int>{};

  Services get services => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
    _loadWatched();
  }

  @override
  void didUpdateWidget(Seasons old) {
    super.didUpdateWidget(old);
    // A new object means the library or the watch history was fetched again;
    // only a change to this show is a reason to ask for its episodes again.
    if (old.media.id != widget.media.id) _episodes = null;
    if (old.jellyfin?.id != widget.jellyfin?.id) {
      _watched = const {};
      _watchedError = null;
    }
    if (!identical(old.media.raw, widget.media.raw) &&
        (_error != null ||
            jsonEncode(old.media.raw) != jsonEncode(widget.media.raw))) {
      _load();
    }
    if (!identical(old.jellyfin, widget.jellyfin)) _loadWatched();
  }

  Future<void> _loadWatched() async {
    final request = ++_watchedRequest;
    final id = widget.jellyfin?.id;
    if (id == null) return;
    try {
      final watched = await services.watchedEpisodes(id);
      if (!mounted || request != _watchedRequest) return;
      setState(() {
        _watched = watched;
        _watchedError = null;
      });
    } catch (e) {
      if (!mounted || request != _watchedRequest) return;
      // Old marks would offer the wrong action.
      setState(() {
        _watched = const {};
        _watchedError = 'What is watched could not be loaded. $e';
      });
    }
  }

  Future<void> _load() async {
    final request = ++_episodeRequest;
    try {
      final episodes = await services.episodes(widget.media.id)
        ..sort(
          (a, b) =>
              (a['episodeNumber'] as int).compareTo(b['episodeNumber'] as int),
        );
      final bySeason = <int, List<Map<String, dynamic>>>{};
      for (final e in episodes) {
        (bySeason[e['seasonNumber'] as int] ??= []).add(e);
      }
      if (mounted && request == _episodeRequest) {
        setState(() {
          _episodes = bySeason;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && request == _episodeRequest) setState(() => _error = '$e');
    }
  }

  /// Null while another change is running, which disables the button.
  VoidCallback? _change(Future<void> Function() action, [String? done]) =>
      widget.changes.busy ? null : () => widget.changes.run(action, done: done);

  void _releases(String what, {int? season, int? episode}) => push(
    context,
    (_) => ReleasesScreen(
      media: widget.media,
      services: services,
      season: season,
      episode: episode,
      what: what,
    ),
  );

  /// The things to do with a season or an episode, by name.
  Widget _menu(String what, List<(String, VoidCallback?)> actions) =>
      PopupMenuButton<VoidCallback>(
        tooltip: '$what options',
        color: surface,
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          for (final (label, action) in actions)
            PopupMenuItem(
              value: action,
              enabled: action != null,
              child: Text(label),
            ),
        ],
      );

  /// Slivers, so a season of hundreds only builds the rows near the screen.
  @override
  Widget build(BuildContext context) {
    // Counted in one pass, not once over everything for each season.
    final seen = <int, int>{};
    for (final MapEntry(:key, :value) in _watched.entries) {
      if (value.played) seen[key.$1] = (seen[key.$1] ?? 0) + 1;
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeader('Seasons'),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(_error!, style: const TextStyle(color: muted)),
                ),
              if (_watchedError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _watchedError!,
                        style: const TextStyle(color: muted),
                      ),
                      TextButton(
                        onPressed: _loadWatched,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        for (final season in widget.media.seasons)
          _season(season, seen[season['seasonNumber']] ?? 0),
      ],
    );
  }

  Widget _season(Map<String, dynamic> season, int seen) {
    final number = season['seasonNumber'] as int;
    final open = _open.contains(number);
    final episodes = _episodes?[number] ?? const [];
    const corner = Radius.circular(18);
    return SliverPadding(
      key: ValueKey(number),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      sliver: DecoratedSliver(
        decoration: const BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.all(corner),
        ),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(child: _header(season, number, open, seen)),
            if (open)
              SliverList.builder(
                itemCount: episodes.length,
                itemBuilder: (context, i) => ClipRRect(
                  borderRadius: i == episodes.length - 1
                      ? const BorderRadius.vertical(bottom: corner)
                      : BorderRadius.zero,
                  child: Material(
                    type: MaterialType.transparency,
                    child: _episode(episodes[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(Map<String, dynamic> season, int number, bool open, int seen) {
    final name = number == 0 ? 'Specials' : 'Season $number';
    final stats = season['statistics'] as Map? ?? const {};
    final files = stats['episodeFileCount'] as int? ?? 0;
    final aired = stats['episodeCount'] as int? ?? 0;
    final size = stats['sizeOnDisk'] as int? ?? 0;
    final monitored = season['monitored'] == true;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.only(left: 16, right: 4),
              title: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                [
                  '$files of $aired episodes',
                  if (seen > 0) '$seen watched',
                  if (size > 0) formatSize(size),
                  if (!monitored) 'not monitored',
                ].join(' • '),
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _menu(name, [
                    (
                      'Search automatically',
                      _change(
                        () => services.searchSeason(widget.media, number),
                        'Searching $name',
                      ),
                    ),
                    ('Choose a release', () => _releases(name, season: number)),
                    (
                      monitored ? 'Stop monitoring' : 'Monitor',
                      _change(
                        () => services.setSeasonMonitored(
                          widget.media,
                          number,
                          !monitored,
                        ),
                      ),
                    ),
                  ]),
                  Icon(open ? Icons.expand_less : Icons.expand_more),
                  const SizedBox(width: 8),
                ],
              ),
              onTap: () => setState(
                () => open ? _open.remove(number) : _open.add(number),
              ),
            ),
            LinearProgressIndicator(
              value: aired > 0 ? files / aired : 0,
              minHeight: 3,
              backgroundColor: outline,
            ),
            if (open && _episodes == null && _error == null)
              const Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _episode(Map<String, dynamic> episode) {
    final id = episode['id'] as int;
    final monitored = episode['monitored'] == true;
    final file = episode['episodeFile'] as Map?;
    final air = DateTime.tryParse(episode['airDateUtc'] as String? ?? '');
    final String state;
    if (episode['hasFile'] == true) {
      final size = file?['size'] as int?;
      state = [
        file?['quality']?['quality']?['name'] as String? ?? 'Downloaded',
        if (size != null) formatSize(size),
      ].join(' • ');
    } else if (air == null) {
      state = 'No air date';
    } else if (air.isAfter(services.now())) {
      state = 'Airs ${dayLabel(dayOf(air.toLocal()), services.now())}';
    } else {
      state = 'Missing';
    }
    final title = '${episode['episodeNumber']}. ${episode['title'] ?? ''}';
    final seen =
        _watched[(
          episode['seasonNumber'] as int,
          episode['episodeNumber'] as int,
        )];
    final overview = episode['overview'] as String? ?? '';
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          state,
          if (seen != null && !seen.played && seen.progress > 0)
            '${(seen.progress * 100).round()}% watched',
          if (!monitored) 'not monitored',
        ].join(' • '),
        style: TextStyle(color: state == 'Missing' ? accentText : muted),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (seen != null)
            IconButton(
              tooltip: seen.played
                  ? 'Mark $title unwatched'
                  : 'Mark $title watched',
              icon: seen.played
                  ? const WatchedMark(size: 22)
                  : const Icon(Icons.radio_button_unchecked, color: muted),
              onPressed: _change(
                () => services.setPlayed(seen.id, !seen.played),
              ),
            ),
          _menu(title, [
            (
              'Search automatically',
              _change(
                () => services.searchEpisode(widget.media, id),
                'Searching episode ${episode['episodeNumber']}',
              ),
            ),
            (
              'Choose a release',
              () => _releases(
                'S${episode['seasonNumber']} • E${episode['episodeNumber']}',
                episode: id,
              ),
            ),
            (
              monitored ? 'Stop monitoring' : 'Monitor',
              _change(() async {
                await services.setEpisodeMonitored(id, !monitored);
                episode['monitored'] = !monitored;
              }),
            ),
          ]),
        ],
      ),
      onTap: overview.isEmpty
          ? null
          : () => showModalBottomSheet<void>(
              context: context,
              useSafeArea: true,
              showDragHandle: true,
              isScrollControlled: true,
              builder: (context) => SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(overview, style: const TextStyle(height: 1.45)),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
