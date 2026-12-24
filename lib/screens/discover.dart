import 'package:material_ui/material_ui.dart';

import '../media.dart';
import '../settings.dart';
import '../widgets.dart';

/// TMDB trending until you search; search goes through Sonarr/Radarr.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media media) onOpen;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final _query = TextEditingController();
  bool _movies = false;
  String _term = '';
  bool _opening = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<List<Media>> _lookup(String term, bool movies) async {
    final data = await widget.services.arr(movies: movies).get(
      '${movies ? 'movie' : 'series'}/lookup',
      {'term': term},
    ) as List;
    return [
      for (final raw in data)
        Media(raw as Map<String, dynamic>, isMovie: movies),
    ];
  }

  Future<void> _openTrending(Map<String, dynamic> item, bool movies) async {
    if (_opening) return;
    final messenger = ScaffoldMessenger.of(context);
    final title = (item['title'] ?? item['name']) as String;
    final arr = widget.services.arr(movies: movies);
    if (!arr.configured) {
      messenger.showSnackBar(
        SnackBar(content: Text('Add ${arr.name} in Settings.')),
      );
      return;
    }
    setState(() => _opening = true);
    try {
      final tmdbId = item['id'] as int;
      final id = movies ? tmdbId : await widget.services.tmdb.tvdbId(tmdbId);
      final found = id == null
          ? <Media>[]
          : await _lookup('${movies ? 'tmdb' : 'tvdb'}:$id', movies);
      if (!mounted) return;
      if (found.isEmpty) {
        // No id match: let the user choose from a title search.
        _query.text = title;
        setState(() => _term = title);
      } else {
        widget.onOpen(found.first);
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _results() {
    final movies = _movies;
    final term = _term;
    final arr = widget.services.arr(movies: movies);
    if (!arr.configured) return Message('Add ${arr.name} in Settings.');
    return Loader<List<Media>>(
      key: ValueKey((movies, term)),
      load: () => _lookup(term, movies),
      builder: (context, found) => found.isEmpty
          ? ListView(children: const [Message('No matches.')])
          : PosterGrid(
              itemCount: found.length,
              item: (i) => (
                title: found[i].title,
                poster: found[i].poster,
                subtitle: found[i].inLibrary
                    ? 'In library'
                    : '${found[i].year ?? ''}',
                onTap: () => widget.onOpen(found[i]),
              ),
            ),
    );
  }

  Widget _trending() {
    final movies = _movies;
    if (!widget.services.tmdb.configured) {
      return const Message(
        'Add a TMDB key in Settings to see what is trending.\n'
        'Search works without it.',
      );
    }
    return Loader<List<Map<String, dynamic>>>(
      key: ValueKey(movies),
      load: () => widget.services.tmdb.trending(movies: movies),
      builder: (context, items) => PosterGrid(
        itemCount: items.length,
        item: (i) {
          final item = items[i];
          final path = item['poster_path'] as String?;
          final date =
              (item['release_date'] ?? item['first_air_date'] ?? '') as String;
          return (
            title: (item['title'] ?? item['name']) as String,
            poster: path == null
                ? null
                : 'https://image.tmdb.org/t/p/w342$path',
            subtitle: date.length >= 4 ? date.substring(0, 4) : null,
            onTap: () => _openTrending(item, movies),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        KindToggle(
          movies: _movies,
          onChanged: (v) => setState(() => _movies = v),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            controller: _query,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search to add',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _term.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _query.clear();
                        setState(() => _term = '');
                      },
                    ),
            ),
            onSubmitted: (v) => setState(() => _term = v.trim()),
          ),
        ),
        if (_opening) const LinearProgressIndicator(),
        Expanded(child: _term.isEmpty ? _trending() : _results()),
      ],
    );
  }
}
