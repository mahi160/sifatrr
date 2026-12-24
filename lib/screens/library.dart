import 'package:material_ui/material_ui.dart';

import '../media.dart';
import '../settings.dart';
import '../widgets.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media media) onOpen;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _movies = false;
  String _filter = '';

  Future<List<Media>> _load() async {
    final arr = widget.services.arr(movies: _movies);
    final movies = _movies;
    final data = await arr.get(movies ? 'movie' : 'series') as List;
    return [
      for (final raw in data)
        Media(raw as Map<String, dynamic>, isMovie: movies),
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  @override
  Widget build(BuildContext context) {
    final arr = widget.services.arr(movies: _movies);
    return Column(
      children: [
        KindToggle(
          movies: _movies,
          onChanged: (v) => setState(() => _movies = v),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Filter library',
              prefixIcon: Icon(Icons.filter_list),
            ),
            onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: !arr.configured
              ? Message('Add ${arr.name} in Settings.')
              : Loader<List<Media>>(
                  key: ValueKey(_movies),
                  load: _load,
                  builder: (context, all) {
                    final shown = all
                        .where((m) => m.title.toLowerCase().contains(_filter))
                        .toList();
                    return PosterGrid(
                      itemCount: shown.length,
                      item: (i) => (
                        title: shown[i].title,
                        poster: shown[i].poster,
                        subtitle: shown[i].status,
                        onTap: () => widget.onOpen(shown[i]),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
