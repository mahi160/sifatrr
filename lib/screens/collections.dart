import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../models.dart';
import '../resource.dart';
import '../theme.dart';
import '../widgets.dart';

typedef _Gap = ({FilmSet set, List<Media> missing});

bool _isOut(_Gap gap) => gap.missing.any(
  (m) => const {'released', 'inCinemas'}.contains(m.raw['status']),
);

/// Film series you own part of, with what is missing from each.
class CollectionsScreen extends StatelessWidget {
  const CollectionsScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media) onOpen;

  @override
  Widget build(BuildContext context) {
    final library = services.library(movies: true);
    return Scaffold(
      appBar: AppBar(title: const Text('Collections')),
      body: Synced(
        resources: [services.collections, library],
        builder: (context, errors) {
          final owned = {
            for (final m in library.data ?? const <Media>[]) m.tmdbId,
          };
          // Sets with a film to get now come before those only waiting on a
          // sequel; within each, the nearly complete ones are quickest wins.
          final sets =
              <_Gap>[
                for (final FilmSet set in services.collections.data ?? const [])
                  (
                    set: set,
                    missing: [
                      for (final film in set.films)
                        if (!owned.contains(film.tmdbId)) film,
                    ],
                  ),
              ]..removeWhere((s) {
                final have = s.set.films.length - s.missing.length;
                return have == 0 || s.missing.isEmpty;
              });
          sets.sort((a, b) {
            if (_isOut(a) != _isOut(b)) return _isOut(a) ? -1 : 1;
            final by = a.missing.length.compareTo(b.missing.length);
            return by != 0 ? by : a.set.title.compareTo(b.set.title);
          });
          final later = sets.indexWhere((s) => !_isOut(s));
          if (sets.isEmpty) {
            // Without both lists, nothing is known to be missing or not.
            final needed = <Resource<Object?>>[services.collections, library];
            final String? text = needed.every((r) => r.data != null)
                ? 'No collection is missing a film.'
                : needed.any((r) => r.data == null && r.error != null)
                ? 'Collections cannot be checked until Radarr answers. '
                      'Pull down to try again.'
                : null;
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [Errors(errors), if (text != null) Message(text)],
            );
          }
          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16,
            ),
            itemCount: sets.length,
            itemBuilder: (context, i) {
              final (:set, :missing) = sets[i];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (i == 0) Errors(errors),
                  if (i == later)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 24, 16, 0),
                      child: Text(
                        'Nothing to get yet: the missing films are not out.',
                        style: TextStyle(color: muted),
                      ),
                    ),
                  SectionHeader(
                    set.title,
                    subtitle:
                        'You have ${set.films.length - missing.length} of '
                        '${set.films.length}. Missing:',
                  ),
                  PosterRail(items: missing, onOpen: onOpen),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
