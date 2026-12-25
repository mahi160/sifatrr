import 'jellyfin.dart';
import 'media.dart';

/// What is known about titles beyond what a list sent: whether they are in the
/// library, downloading, waiting to be added or watched.
class Marks {
  Marks({
    WatchIndex? watched,
    List<Media> owned = const [],
    this.downloading = const {},
    this.stuck = const {},
    this.waiting = const {},
  }) : watched = watched ?? WatchIndex.empty {
    for (final m in owned) {
      for (final key in keysOf(m)) {
        _owned[key] = m;
      }
    }
  }

  static final empty = Marks();

  final WatchIndex watched;

  /// Library ids, as [idOf] writes them.
  final Set<String> downloading;
  final Set<String> stuck;

  /// TMDB and TVDB keys of titles queued to be added.
  final Set<String> waiting;

  final _owned = <String, Media>{};

  static String idOf(bool isMovie, int id) => '${isMovie ? 'm' : 's'}:$id';

  /// What a title is matched by when its library id is not known.
  static Iterable<String> keysOf(Media m) sync* {
    final kind = m.isMovie ? 'm' : 's';
    if (m.tmdbId != 0) yield '$kind:tmdb:${m.tmdbId}';
    if (!m.isMovie && m.tvdbId != 0) yield '$kind:tvdb:${m.tvdbId}';
  }

  /// The library's copy of [m], which may itself be from a search or a list.
  Media? copyOf(Media m) {
    for (final key in keysOf(m)) {
      if (_owned[key] case final copy?) return copy;
    }
    return m.inLibrary ? m : null;
  }

  bool isWaiting(Media m) => keysOf(m).any(waiting.contains);

  /// What to say under a poster; null for something not in the library.
  Status? statusOf(Media m) {
    final copy = copyOf(m);
    if (copy == null) {
      return isWaiting(m) ? (label: 'Waiting to add', tone: Tone.busy) : null;
    }
    final id = idOf(copy.isMovie, copy.id);
    if (stuck.contains(id)) return (label: 'Stuck', tone: Tone.wanted);
    if (downloading.contains(id)) {
      return (label: 'Downloading', tone: Tone.busy);
    }
    return copy.state;
  }
}
