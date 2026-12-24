import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';

/// A show's seasons; open one to see and manage its episodes.
class Seasons extends StatefulWidget {
  const Seasons({super.key, required this.media, required this.services});

  final Media media;
  final Services services;

  @override
  State<Seasons> createState() => _SeasonsState();
}

class _SeasonsState extends State<Seasons> {
  List<Map<String, dynamic>>? _episodes;
  String? _error;
  final _open = <int>{};

  Services get services => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final episodes = await services.episodes(widget.media.id);
      if (mounted) {
        setState(() {
          _episodes = episodes;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    final messenger = ScaffoldMessenger.of(context);
    String? message = done;
    try {
      await action();
    } catch (e) {
      message = '$e';
    }
    if (message != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Seasons'),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(_error!, style: const TextStyle(color: muted)),
          ),
        for (final season in widget.media.seasons) _season(season),
      ],
    );
  }

  Widget _season(Map<String, dynamic> season) {
    final number = season['seasonNumber'] as int;
    final name = number == 0 ? 'Specials' : 'Season $number';
    final stats = season['statistics'] as Map? ?? const {};
    final files = stats['episodeFileCount'] as int? ?? 0;
    final aired = stats['episodeCount'] as int? ?? 0;
    final size = stats['sizeOnDisk'] as int? ?? 0;
    final monitored = season['monitored'] == true;
    final open = _open.contains(number);
    final episodes =
        [
          for (final e in _episodes ?? const <Map<String, dynamic>>[])
            if (e['seasonNumber'] == number) e,
        ]..sort(
          (a, b) =>
              (a['episodeNumber'] as int).compareTo(b['episodeNumber'] as int),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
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
                  if (size > 0) formatSize(size),
                ].join(' • '),
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Search $name',
                    icon: const Icon(Icons.search),
                    onPressed: () => _run(
                      () => services.searchSeason(widget.media, number),
                      'Searching $name',
                    ),
                  ),
                  IconButton(
                    tooltip: monitored ? 'Unmonitor $name' : 'Monitor $name',
                    icon: Icon(
                      monitored ? Icons.bookmark : Icons.bookmark_border,
                      color: monitored ? accent : null,
                    ),
                    onPressed: () => _run(() async {
                      await services.setSeasonMonitored(
                        widget.media,
                        number,
                        !monitored,
                      );
                      await _load();
                    }),
                  ),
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
            if (open)
              for (final episode in episodes) _episode(episode),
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
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        state,
        style: TextStyle(color: state == 'Missing' ? accent : muted),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Search $title',
            iconSize: 20,
            icon: const Icon(Icons.search),
            onPressed: () => _run(
              () => services.searchEpisode(widget.media, id),
              'Searching episode ${episode['episodeNumber']}',
            ),
          ),
          IconButton(
            tooltip: monitored ? 'Unmonitor $title' : 'Monitor $title',
            iconSize: 20,
            icon: Icon(
              monitored ? Icons.bookmark : Icons.bookmark_border,
              color: monitored ? accent : null,
            ),
            onPressed: () => _run(() async {
              await services.setEpisodeMonitored(id, !monitored);
              if (mounted) setState(() => episode['monitored'] = !monitored);
            }),
          ),
        ],
      ),
      onTap: () {
        final overview = episode['overview'] as String? ?? '';
        if (overview.isEmpty) return;
        showModalBottomSheet<void>(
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
        );
      },
    );
  }
}
