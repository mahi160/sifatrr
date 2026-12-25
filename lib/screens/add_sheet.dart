import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets.dart';

typedef _Options = ({
  List<dynamic> profiles,
  List<dynamic> folders,
  int? profile,
  String? folder,
});

/// Where and how to add a title. Closes once the server has accepted it.
class AddSheet extends StatefulWidget {
  const AddSheet({
    super.key,
    required this.media,
    required this.services,
    required this.changes,
  });

  final Media media;
  final Services services;

  /// The page's, so closing and reopening the sheet cannot add twice.
  final Changes changes;

  @override
  State<AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<AddSheet> {
  int? _profile;
  String? _folder;
  String _monitor = 'all';
  bool _search = true;
  String? _error;

  Media get media => widget.media;

  String get _server => widget.services.arr(movies: media.isMovie).name;

  Future<_Options> _loadOptions() async {
    final arr = widget.services.arr(movies: media.isMovie);
    final results = await Future.wait([
      arr.get('qualityprofile'),
      arr.get('rootfolder'),
    ]);
    final last = await lastChoice(arr.name);
    final profiles = results[0] as List;
    final folders = results[1] as List;
    return (
      profiles: profiles,
      folders: folders,
      // The last choice, unless the server no longer has it.
      profile: profiles.any((p) => p['id'] == last.profile)
          ? last.profile
          : null,
      folder: folders.any((f) => f['path'] == last.folder) ? last.folder : null,
    );
  }

  Future<void> _add(int profile, String folder) async {
    setState(() => _error = null);
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final added = await widget.changes.run(
      () async {
        await widget.services.add(media, {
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
        });
        try {
          await saveChoice(_server, profile, folder);
        } catch (_) {
          // Only the next add's defaults.
        }
      },
      done: 'Added ${media.title}',
      showError: (error) {
        if (!mounted) return false;
        setState(() => _error = error);
        return true;
      },
    );
    // Not when the sheet was dismissed meanwhile: that would close the page.
    if (added && (route?.isCurrent ?? false)) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: media.isMovie ? 320 : 392,
          child: Loader<_Options>(load: _loadOptions, builder: _form),
        ),
      ),
    );
  }

  Widget _form(BuildContext context, _Options options) {
    if (options.profiles.isEmpty || options.folders.isEmpty) {
      return ListView(
        children: const [
          Message(
            'Set up a quality profile and a root folder on the server first.',
          ),
        ],
      );
    }
    final profile =
        _profile ?? options.profile ?? options.profiles.first['id'] as int;
    final folder =
        _folder ?? options.folder ?? options.folders.first['path'] as String;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      children: [
        Text(
          'Add ${media.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        _dropdown<String>('Folder', folder, {
          for (final f in options.folders) f['path'] as String: f['path'],
        }, (v) => _folder = v),
        _dropdown<int>('Quality', profile, {
          for (final p in options.profiles) p['id'] as int: p['name'],
        }, (v) => _profile = v),
        if (!media.isMovie)
          _dropdown<String>('Monitor', _monitor, const {
            'all': 'All episodes',
            'future': 'Future episodes',
            'firstSeason': 'First season',
            'pilot': 'Pilot only',
          }, (v) => _monitor = v),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Search for it now'),
          value: _search,
          onChanged: (v) => setState(() => _search = v),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ListenableBuilder(
          listenable: widget.changes,
          builder: (context, _) => FilledButton(
            onPressed: widget.changes.busy ? null : () => _add(profile, folder),
            child: Text(widget.changes.busy ? 'Adding…' : 'Add to $_server'),
          ),
        ),
      ],
    );
  }

  Widget _dropdown<T>(
    String label,
    T value,
    Map<T, dynamic> choices,
    ValueChanged<T> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        dropdownColor: surface,
        decoration: InputDecoration(labelText: label, fillColor: surface),
        items: [
          for (final MapEntry(:key, value: text) in choices.entries)
            DropdownMenuItem(value: key, child: Text('$text')),
        ],
        onChanged: (v) => onChanged(v as T),
      ),
    );
  }
}
