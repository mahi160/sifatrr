import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../media.dart';
import '../settings.dart';
import '../widgets.dart';

/// Shows a title and, when it is not in the library yet, lets you add it.
/// Pops `true` after adding.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({super.key, required this.media, required this.services});

  final Media media;
  final Services services;

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

typedef _Options = ({List<dynamic> profiles, List<dynamic> folders});

class _DetailsScreenState extends State<DetailsScreen> {
  int? _profile;
  String? _folder;
  String _monitor = 'all';
  bool _search = true;
  bool _adding = false;

  Media get media => widget.media;

  Future<_Options> _loadOptions() async {
    final arr = widget.services.arr(movies: media.isMovie);
    final results = await Future.wait([
      arr.get('qualityprofile'),
      arr.get('rootfolder'),
    ]);
    return (profiles: results[0] as List, folders: results[1] as List);
  }

  Future<void> _add(int profile, String folder) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _adding = true);
    try {
      await widget.services.arr(movies: media.isMovie).post(
        media.isMovie ? 'movie' : 'series',
        {
          ...media.raw,
          'qualityProfileId': profile,
          'rootFolderPath': folder,
          'monitored': true,
          if (media.isMovie) ...{
            'minimumAvailability': 'released',
            'addOptions': {'searchForMovie': _search},
          } else ...{
            'seasonFolder': true,
            'addOptions': {
              'monitor': _monitor,
              'searchForMissingEpisodes': _search,
            },
          },
        },
      );
      messenger.showSnackBar(SnackBar(content: Text('Added ${media.title}')));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final facts = [
      if (media.year != null) '${media.year}',
      ?media.rating,
      if (media.inLibrary && media.status.isNotEmpty) media.status,
    ].join('  ·  ');
    final header = <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            height: 180,
            child: Poster(url: media.poster, title: media.title),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(media.title, style: text.titleLarge),
                const SizedBox(height: 8),
                Text(facts),
                if (media.imdbId != null)
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.https('www.imdb.com', '/title/${media.imdbId}/'),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('Open in IMDb'),
                  ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(media.overview),
      const SizedBox(height: 24),
    ];

    return Scaffold(
      appBar: AppBar(),
      body: media.inLibrary
          ? ListView(padding: const EdgeInsets.all(16), children: header)
          : Loader<_Options>(
              load: _loadOptions,
              builder: (context, options) => ListView(
                padding: const EdgeInsets.all(16),
                children: [...header, ..._form(options)],
              ),
            ),
    );
  }

  List<Widget> _form(_Options options) {
    if (options.profiles.isEmpty || options.folders.isEmpty) {
      return const [
        Text('Set up a quality profile and a root folder on the server first.'),
      ];
    }
    final profile = _profile ?? options.profiles.first['id'] as int;
    final folder = _folder ?? options.folders.first['path'] as String;
    return [
      DropdownButtonFormField<int>(
        initialValue: profile,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Quality'),
        items: [
          for (final p in options.profiles)
            DropdownMenuItem(
              value: p['id'] as int,
              child: Text(p['name'] as String),
            ),
        ],
        onChanged: (v) => _profile = v,
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: folder,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Folder'),
        items: [
          for (final f in options.folders)
            DropdownMenuItem(
              value: f['path'] as String,
              child: Text(f['path'] as String),
            ),
        ],
        onChanged: (v) => _folder = v,
      ),
      if (!media.isMovie) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _monitor,
          decoration: const InputDecoration(labelText: 'Monitor'),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All episodes')),
            DropdownMenuItem(value: 'future', child: Text('Future episodes')),
            DropdownMenuItem(value: 'firstSeason', child: Text('First season')),
            DropdownMenuItem(value: 'pilot', child: Text('Pilot only')),
          ],
          onChanged: (v) => _monitor = v!,
        ),
      ],
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Search for it now'),
        value: _search,
        onChanged: (v) => setState(() => _search = v),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _adding ? null : () => _add(profile, folder),
        child: Text(
          _adding
              ? 'Adding…'
              : 'Add to ${widget.services.arr(movies: media.isMovie).name}',
        ),
      ),
    ];
  }
}
