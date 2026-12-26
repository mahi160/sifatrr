import 'api.dart';
import 'jellyfin.dart';
import 'media.dart';

/// What deleting [title] takes with it: [whole]ly, or only [files] (file id to
/// bytes, null when the server does not say) and the [episodes] in them.
typedef Cleanup = ({
  Media title,
  bool whole,
  Map<int, int?> files,
  List<int> episodes,
});

/// What of [show] can go: the files of which every episode, as Sonarr lists
/// them in [episodes], is [watched]. A finished show with nothing else left
/// goes entirely.
Cleanup planCleanup(
  Media show, {
  required Map<(int, int), JellyItem> watched,
  required List<Map<String, dynamic>> episodes,
}) {
  // One file can hold two episodes; it goes only when both are watched.
  final files = <int, List<Map<String, dynamic>>>{};
  for (final e in episodes) {
    if (e['episodeFileId'] case final int file when file > 0) {
      (files[file] ??= []).add(e);
    }
  }
  bool seen(Map<String, dynamic> e) =>
      watched[(e['seasonNumber'], e['episodeNumber'])]?.played ?? false;
  final done = [
    for (final MapEntry(:key, :value) in files.entries)
      if (value.every(seen)) key,
  ];
  if (done.isEmpty) {
    throw ApiException('No downloaded episode of ${show.title} is watched.');
  }
  return (
    title: show,
    whole: done.length == files.length && show.raw['status'] == 'ended',
    files: {
      for (final file in done)
        file: files[file]!.first['episodeFile']?['size'] as int?,
    },
    episodes: [
      for (final file in done)
        for (final e in files[file]!) e['id'] as int,
    ],
  );
}
