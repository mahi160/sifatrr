import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';

/// Movie lists come from Radarr, show lists from TMDB.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.services,
    required this.onOpen,
    required this.onSettings,
  });

  final Services services;
  final void Function(Media) onOpen;
  final VoidCallback onSettings;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  Kind _kind = Kind.all;

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    return Column(
      children: [
        KindBar(value: _kind, onChanged: (k) => setState(() => _kind = k)),
        Expanded(
          child: Synced(
            resources: [
              if (s.radarr.configured) s.discovery,
              if (_showLists) ...[s.trendingShows, s.popularShows],
              ...s.libraries,
            ],
            builder: _content,
          ),
        ),
      ],
    );
  }

  /// Show lists come from TMDB, and opening one needs Sonarr.
  bool get _showLists =>
      widget.services.tmdb.configured && widget.services.sonarr.configured;

  Widget _content(BuildContext context, List<String> errors) {
    final s = widget.services;
    List<Media> movies(String flag) => [
      if (s.radarr.configured)
        for (final m in s.discovery.data ?? const <Media>[])
          if (m.raw[flag] == true) m,
    ];
    final trending = _showLists ? s.trendingShows.data : null;
    final popular = _showLists ? s.popularShows.data : null;
    final owned = {for (final m in s.owned) (m.isMovie, m.tmdbId)};
    final sections = [
      (
        'Trending',
        'Being watched this week',
        interleave([movies('isTrending'), trending ?? const <Media>[]]),
      ),
      (
        'Popular',
        'Favourites right now',
        interleave([movies('isPopular'), popular ?? const <Media>[]]),
      ),
      (
        'For you',
        'Movies picked from your library',
        movies('isRecommendation'),
      ),
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      children: [
        Errors(errors),
        if (!s.tmdb.configured && s.sonarr.configured && _kind != Kind.movies)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Material(
              color: surface,
              borderRadius: BorderRadius.circular(18),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                leading: const Icon(Icons.tv, color: accent),
                title: const Text('Show lists need a TMDB key'),
                subtitle: const Text(
                  'It is free. Add it in Settings.',
                  style: TextStyle(color: muted),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onSettings,
              ),
            ),
          ),
        for (final (title, subtitle, items) in sections)
          if (items.any(_kind.includes)) ...[
            SectionHeader(title, subtitle: subtitle),
            PosterRail(
              items: items.where(_kind.includes).toList(),
              onOpen: widget.onOpen,
              badge: (m) =>
                  owned.contains((m.isMovie, m.tmdbId)) ? 'In library' : null,
            ),
          ],
      ],
    );
  }
}
