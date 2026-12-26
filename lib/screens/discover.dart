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
    final shown = sections.any((section) => section.$3.any(_kind.includes));
    final setUp = switch (_kind) {
      Kind.movies when !s.radarr.configured => 'Radarr to see movie lists',
      Kind.shows when !s.sonarr.configured => 'Sonarr to see show lists',
      _ => null,
    };
    // The card asking for a TMDB key is a next step of its own.
    final needsKey =
        !s.tmdb.configured && s.sonarr.configured && _kind != Kind.movies;
    final loading = [
      if (s.radarr.configured) s.discovery,
      if (_showLists) ...[s.trendingShows, s.popularShows],
    ].any((r) => r.data == null && r.error == null);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      children: [
        Errors(errors),
        if (needsKey)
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
            ),
          ],
        if (setUp != null)
          Message(
            'Set up $setUp.',
            action: FilledButton(
              onPressed: widget.onSettings,
              child: const Text('Open Settings'),
            ),
          )
        else if (!shown && !needsKey && !loading)
          Message(
            errors.isEmpty
                ? 'Nothing to show here yet. Pull down to refresh.'
                : 'These lists could not be loaded. Pull down to try again.',
          ),
      ],
    );
  }
}
