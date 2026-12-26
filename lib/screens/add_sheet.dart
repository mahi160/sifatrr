import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../data.dart';
import '../media.dart';
import '../queue.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets.dart';

typedef _Options = ({
  List<dynamic> profiles,
  List<dynamic> folders,
  int? profile,
  String? folder,
  bool away,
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

  /// The server stopped answering while the sheet was open.
  bool _lost = false;

  Media get media => widget.media;

  String get _server => widget.services.arr(movies: media.isMovie).name;

  Future<_Options> _loadOptions() async {
    final choices = await widget.services.choices(movies: media.isMovie);
    final last = await lastChoice(_server);
    final profiles = choices.profiles;
    final folders = choices.folders;
    return (
      profiles: profiles,
      folders: folders,
      // The last choice, unless the server no longer has it.
      profile: profiles.any((p) => p['id'] == last.profile)
          ? last.profile
          : null,
      folder: folders.any((f) => f['path'] == last.folder) ? last.folder : null,
      away: choices.away,
    );
  }

  Future<void> _remember(int profile, String folder) async {
    try {
      await saveChoice(_server, profile, folder);
    } catch (_) {
      // Only the next add's defaults.
    }
  }

  Future<void> _add(int profile, String folder, {required bool away}) async {
    setState(() => _error = null);
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    var listed = true;
    final added = await widget.changes.run(
      () async {
        if (away) {
          if (!media.isMovie && media.tvdbId == 0) {
            throw ApiException(
              'This show cannot be queued: TMDB has no TVDB id for it, and '
              'Sonarr needs one.',
            );
          }
          await widget.services.queue.put(
            Waiting.of(
              media,
              at: widget.services.arr(movies: media.isMovie).identity,
              profile: profile,
              folder: folder,
              monitor: _monitor,
              search: _search,
            ),
          );
        } else {
          var title = media;
          // Looked up apart from the add: a failure here has written nothing.
          if (title.partial) {
            final full = await widget.services.resolve(title);
            if (full == null) {
              throw ApiException(
                '$_server could not find this title. Nothing was added.',
              );
            }
            if (full.partial) {
              if (mounted) setState(() => _lost = true);
              throw ApiException(
                '$_server is out of reach. Nothing was added.',
              );
            }
            if (full.inLibrary) {
              throw ApiException('${media.title} is already on $_server.');
            }
            title = full;
          }
          try {
            listed = await widget.services.add(
              title,
              addOptions(
                isMovie: title.isMovie,
                profile: profile,
                folder: folder,
                monitor: _monitor,
                search: _search,
              ),
            );
          } on NetworkException catch (e) {
            // Offer to queue it; sending checks whether it arrived after all.
            if (mounted) setState(() => _lost = true);
            unawaited(widget.services.changed(movies: media.isMovie));
            throw ApiException(
              'No answer, so it may or may not have been added. ${e.message}',
            );
          }
        }
        await _remember(profile, folder);
      },
      done: away
          ? '${media.title} will be added once $_server is reachable'
          : 'Added ${media.title}',
      showError: (error) {
        if (!mounted) return false;
        setState(() => _error = error);
        return true;
      },
    );
    if (added && !listed) {
      widget.changes.say(
        'Added ${media.title}. The library could not be refreshed yet.',
      );
    }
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
          height: media.isMovie ? 370 : 442,
          child: Loader<_Options>(
            load: _loadOptions,
            builder: (context, options) => ListenableBuilder(
              listenable: widget.changes,
              builder: (context, _) => _form(context, options),
            ),
          ),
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
    final away = options.away || _lost;
    // Nothing can be changed while what was chosen is on its way.
    final busy = widget.changes.busy;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      children: [
        Text(
          'Add ${media.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        if (away)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '$_server is out of reach. This is added once you are connected.',
              style: const TextStyle(color: wanted, fontSize: 13),
            ),
          ),
        const SizedBox(height: 16),
        _dropdown<String>('Folder', folder, {
          for (final f in options.folders) f['path'] as String: f['path'],
        }, busy ? null : (v) => setState(() => _folder = v)),
        _dropdown<int>('Quality', profile, {
          for (final p in options.profiles) p['id'] as int: p['name'],
        }, busy ? null : (v) => setState(() => _profile = v)),
        if (!media.isMovie)
          _dropdown<String>('Monitor', _monitor, const {
            'all': 'All episodes',
            'future': 'Future episodes',
            'firstSeason': 'First season',
            'pilot': 'Pilot only',
          }, busy ? null : (v) => setState(() => _monitor = v)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Search for it now'),
          value: _search,
          onChanged: busy ? null : (v) => setState(() => _search = v),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        FilledButton(
          onPressed: busy ? null : () => _add(profile, folder, away: away),
          child: Text(
            busy
                ? 'Adding…'
                : away
                ? 'Add when connected'
                : 'Add to $_server',
          ),
        ),
      ],
    );
  }

  Widget _dropdown<T>(
    String label,
    T value,
    Map<T, dynamic> choices,
    ValueChanged<T>? onChanged,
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
        onChanged: onChanged == null ? null : (v) => onChanged(v as T),
      ),
    );
  }
}
