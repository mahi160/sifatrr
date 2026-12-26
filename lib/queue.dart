import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'diagnostics.dart';
import 'marks.dart';
import 'media.dart';

/// What Radarr or Sonarr is told when adding a title.
Map<String, Object?> addOptions({
  required bool isMovie,
  required int profile,
  required String folder,
  String monitor = 'all',
  bool search = true,
}) => {
  'qualityProfileId': profile,
  'rootFolderPath': folder,
  'monitored': true,
  if (isMovie) ...{
    'minimumAvailability': 'released',
    'addOptions': {'searchForMovie': search},
  } else ...{
    'seasonFolder': true,
    'addOptions': {'monitor': monitor, 'searchForMissingEpisodes': search},
  },
};

/// What sending needs: the two servers and the clock.
abstract interface class QueueTarget {
  ArrClient arr({required bool movies});
  DateTime Function() get now;
}

/// A title to add once its server can be reached. Holds what was chosen, not
/// the server's object, which is looked up when sending.
class Waiting {
  Waiting(this.raw);

  Waiting.of(
    Media m, {
    required String at,
    required int profile,
    required String folder,
    String monitor = 'all',
    bool search = true,
  }) : raw = {
         'movie': m.isMovie,
         'tmdbId': m.tmdbId,
         'tvdbId': m.tvdbId,
         'title': m.title,
         'year': m.year,
         'poster': m.poster,
         'profile': profile,
         'folder': folder,
         'monitor': monitor,
         'search': search,
         'at': at,
       };

  /// Reads what was saved as [name], throwing when it cannot be trusted.
  factory Waiting.parse(String name, String body) {
    final raw = jsonDecode(body);
    if (raw
        case <String, dynamic>{
          'movie': final bool movie,
          'title': final String title,
          'folder': final String _,
          'profile': final int _,
          'monitor': final String _,
          'search': final bool _,
        }
        when title.isNotEmpty) {
      final w = Waiting(raw);
      // These may be absent, but not something else.
      if (raw['year'] is int? &&
          raw['poster'] is String? &&
          raw['tmdbId'] is int? &&
          raw['tvdbId'] is int? &&
          raw['error'] is String? &&
          raw['at'] is String? &&
          (raw[movie ? 'tmdbId' : 'tvdbId'] as int? ?? 0) > 0 &&
          w.name == name) {
        return w;
      }
    }
    throw const FormatException('Not a saved addition.');
  }

  final Map<String, dynamic> raw;

  bool get isMovie => raw['movie'] == true;
  String get title => raw['title'] as String;
  String get folder => raw['folder'] as String;
  int get profile => raw['profile'] as int;

  /// Why it could not be added; null while it is still to be sent.
  String? get error => raw['error'] as String?;

  /// The server it was chosen on ([Server.identity]); null when saved by 0.3.0,
  /// which did not say, so it is only sent once the user confirms where.
  String? get at => raw['at'] as String?;

  /// To be sent without asking anything more.
  bool get sendable => error == null && at != null;

  /// Sonarr adds shows by TVDB id, Radarr movies by TMDB id.
  int get _id => raw[isMovie ? 'tmdbId' : 'tvdbId'] as int;
  String get name => 'add-${isMovie ? 'movie' : 'show'}-$_id';

  Media get media => Media(
    {
      'tmdbId': raw['tmdbId'],
      'tvdbId': raw['tvdbId'],
      'title': title,
      'year': raw['year'],
      'remotePoster': raw['poster'],
    },
    isMovie: isMovie,
    partial: true,
  );
}

/// Where the queue is kept: one entry per name, so the app and its background
/// task never overwrite each other's.
abstract class QueueStore {
  Future<Map<String, String>> readAll();
  Future<String?> read(String name);
  Future<void> write(String name, String body);
  Future<void> delete(String name);

  /// Takes the sole right to send or change [name], across the app and its
  /// background task. False while someone else holds it.
  Future<bool> claim(String name);
  Future<void> release(String name);
}

/// Not in the cache folder, which Android may empty.
class FileQueueStore implements QueueStore {
  FileQueueStore(this.directory);

  final Directory directory;

  File _file(String name) => File('${directory.path}/$name');

  File _claim(String name) => File('${directory.path}/$name.claim');

  /// Longer than a send can take: its holder was killed.
  static const _abandoned = Duration(minutes: 5);

  @override
  Future<Map<String, String>> readAll() async {
    if (!await directory.exists()) return {};
    final files = <String, String>{};
    await for (final entry in directory.list()) {
      if (entry is! File ||
          entry.path.endsWith('.part') ||
          entry.path.endsWith('.claim')) {
        continue;
      }
      final name = entry.uri.pathSegments.last;
      if (await read(name) case final body?) files[name] = body;
    }
    return files;
  }

  @override
  Future<String?> read(String name) async {
    try {
      return await _file(name).readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> write(String name, String body) async {
    await directory.create(recursive: true);
    // Its own temporary file: the other writer may be saving this name too.
    final part = File(
      '${directory.path}/$name.${Random().nextInt(1 << 32)}.part',
    );
    await part.writeAsString(body);
    await part.rename(_file(name).path);
  }

  @override
  Future<void> delete(String name) async {
    try {
      await _file(name).delete();
    } on PathNotFoundException {
      // Already gone.
    }
  }

  @override
  Future<bool> claim(String name) async {
    await directory.create(recursive: true);
    final claim = _claim(name);
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await claim.create(exclusive: true);
        return true;
      } on PathExistsException {
        try {
          final age = DateTime.now().difference(await claim.lastModified());
          if (age < _abandoned) return false;
          await claim.delete();
        } on PathNotFoundException {
          // Released meanwhile.
        }
      }
    }
    return false;
  }

  @override
  Future<void> release(String name) async {
    try {
      await _claim(name).delete();
    } on PathNotFoundException {
      // Already gone.
    }
  }
}

/// What one send did with a title: added it, or why not.
typedef Sent = ({Waiting title, String? error});

class AddQueue extends ChangeNotifier {
  AddQueue(this.store);

  final QueueStore store;
  List<Waiting> items = const [];
  Future<List<Sent>>? _sending;

  /// Saved additions that could not be read, set aside and never sent.
  List<String> unreadable = const [];

  /// Why the queue itself could not be read; [items] may be out of date.
  String? failure;

  /// Why a title that is still to be sent was not, by [Waiting.name].
  final blocked = <String, String>{};

  /// How long each server is left alone after failing, by whether it is Radarr.
  final _wait = <bool, ({Duration delay, DateTime until})>{};
  int _round = 0;

  /// Tries every server again at the next send, e.g. on another network.
  void resume() {
    _wait.clear();
    _round++;
  }

  /// Titles that will be sent once their server answers.
  bool get pending => items.any((w) => w.sendable);

  Set<String> get keys => {
    for (final w in items)
      if (w.error == null) ...Marks.keysOf(w.media),
  };

  Waiting? of(Media m) {
    final keys = Marks.keysOf(m).toSet();
    for (final w in items) {
      if (Marks.keysOf(w.media).any(keys.contains)) return w;
    }
    return null;
  }

  /// Reads it again: the background task changes it too.
  Future<void> load() async {
    final found = <Waiting>[];
    final bad = <String>[];
    final Map<String, String> files;
    try {
      files = await store.readAll();
    } on FileSystemException catch (e) {
      diagnose('queue read', e);
      failure = 'Saved additions could not be read from this phone.';
      _announce();
      return;
    }
    failure = null;
    for (final MapEntry(:key, :value) in files.entries) {
      if (key.startsWith('bad-')) bad.add(key);
      if (!key.startsWith('add-')) continue;
      try {
        found.add(Waiting.parse(key, value));
      } on FormatException {
        try {
          await store.write('bad-$key', value);
          await store.delete(key);
          bad.add('bad-$key');
        } on FileSystemException {
          bad.add(key); // Set aside next time; never sent meanwhile.
        }
      }
    }
    items = found..sort((a, b) => a.title.compareTo(b.title));
    unreadable = bad;
    _announce();
  }

  String? _announced;

  /// Tells listeners only when a read found something else than last time.
  void _announce() {
    final now = jsonEncode([
      [for (final w in items) w.raw],
      unreadable,
      failure,
      blocked,
    ]);
    if (now == _announced) return;
    _announced = now;
    notifyListeners();
  }

  static const _unsaved = 'Could not save the change on this phone.';

  Future<void> discardUnreadable() async {
    try {
      for (final name in unreadable) {
        await store.delete(name);
      }
    } on FileSystemException {
      throw ApiException(_unsaved);
    }
    await load();
  }

  /// Runs [change] while holding [name]; throws when it is being sent.
  Future<void> _held(Waiting w, Future<void> Function() change) async {
    try {
      if (!await store.claim(w.name)) {
        throw ApiException('${w.title} is being added right now.');
      }
      try {
        await change();
      } finally {
        await store.release(w.name);
      }
    } on FileSystemException {
      throw ApiException(_unsaved);
    }
  }

  Future<void> put(Waiting w) async {
    await _held(w, () => store.write(w.name, jsonEncode(w.raw)));
    blocked.remove(w.name);
    resume();
    await load();
  }

  Future<void> remove(Waiting w) async {
    await _held(w, () => store.delete(w.name));
    await load();
  }

  /// Sends [w] again, to the server now known as [at].
  Future<void> retry(Waiting w, {required String at}) =>
      put(Waiting({...w.raw, 'at': at}..remove('error')));

  Future<Map<String, dynamic>?> options(String server) async {
    final body = await store.read('options-$server');
    if (body == null) return null;
    try {
      final saved = jsonDecode(body);
      if (saved
          case <String, dynamic>{
            'profiles': final List<dynamic> profiles,
            'folders': final List<dynamic> folders,
          }
          when profiles.every(
                (p) => p is Map && p['id'] is int && p['name'] is String,
              ) &&
              folders.every((f) => f is Map && f['path'] is String)) {
        return saved;
      }
    } on FormatException {
      // Saved again the next time the server answers.
    }
    return null;
  }

  Future<void> saveOptions(String server, Map<String, Object?> options) =>
      store.write('options-$server', jsonEncode(options));

  /// Adds whatever can be added now. A call while one is running joins it.
  Future<List<Sent>> send(QueueTarget services) =>
      _sending ??= _send(services).whenComplete(() => _sending = null);

  Future<List<Sent>> _send(QueueTarget services) async {
    await load();
    final sent = <Sent>[];
    // Each server on its own: one being away must not hold back the other.
    for (final movies in [true, false]) {
      final server = services.arr(movies: movies);
      final waiting = [
        for (final w in items)
          if (w.isMovie == movies && w.sendable && w.at == server.identity) w,
      ];
      if (waiting.isEmpty || !server.configured) continue;
      final wait = _wait[movies];
      if (wait != null && services.now().isBefore(wait.until)) continue;
      final round = _round;
      for (final w in waiting) {
        blocked.remove(w.name);
      }
      try {
        await _sendTo(server, waiting, sent);
        _wait.remove(movies);
      } on ApiException catch (e) {
        diagnose('queue send', e);
        // Out of reach or unwell: everything left stays waiting.
        if (e is! NetworkException) {
          for (final w in waiting) {
            blocked[w.name] = e.status == 401
                ? '${e.message} Update it in Settings.'
                : e.message;
          }
        }
        if (round != _round) continue;
        var delay = wait == null ? const Duration(minutes: 1) : wait.delay * 2;
        if (delay > const Duration(minutes: 15)) {
          delay = const Duration(minutes: 15);
        }
        _wait[movies] = (delay: delay, until: services.now().add(delay));
      }
    }
    await load();
    return sent;
  }

  /// Runs [change] only if nobody else is sending [w] and what is saved is
  /// still [w]: not cancelled, replaced or already dealt with.
  Future<void> _ifUnchanged(Waiting w, Future<void> Function() change) async {
    if (!await store.claim(w.name)) return;
    try {
      if (await store.read(w.name) == jsonEncode(w.raw)) await change();
    } finally {
      await store.release(w.name);
    }
  }

  Future<void> _sendTo(
    ArrClient server,
    List<Waiting> waiting,
    List<Sent> sent,
  ) async {
    final kind = waiting.first.isMovie ? 'movie' : 'series';
    final idKey = waiting.first.isMovie ? 'tmdbId' : 'tvdbId';
    Future<Set<Object?>> library() async => {
      for (final m in await server.get(kind) as List) m[idKey],
    };
    var owned = await library();
    final [profiles, folders] = await Future.wait([
      server.get('qualityprofile'),
      server.get('rootfolder'),
    ]);

    for (final w in waiting) {
      final id = w.raw[idKey];
      Future<void> done() => store.delete(w.name);
      Future<void> fail(String error) async {
        await store.write(w.name, jsonEncode({...w.raw, 'error': error}));
        sent.add((title: w, error: error));
      }

      try {
        // Checking first makes a repeat harmless, e.g. after a lost answer.
        if (owned.contains(id)) {
          await _ifUnchanged(w, done);
          continue;
        }
        if (!(profiles as List).any((p) => p['id'] == w.profile) ||
            !(folders as List).any((f) => f['path'] == w.folder)) {
          await _ifUnchanged(
            w,
            () => fail('That folder or quality is no longer on the server.'),
          );
          continue;
        }
        final found = await server.get('$kind/lookup', {
          'term': '${w.isMovie ? 'tmdb' : 'tvdb'}:$id',
        }) as List;
        final match = found
            .cast<Map<String, dynamic>>()
            .where((m) => m[idKey] == id)
            .firstOrNull;
        if (match == null) {
          await _ifUnchanged(w, () => fail('${server.name} cannot find it.'));
          continue;
        }
        // From here on it can no longer be cancelled.
        await _ifUnchanged(w, () async {
          try {
            await server.post(kind, {
              ...match,
              ...addOptions(
                isMovie: w.isMovie,
                profile: w.profile,
                folder: w.folder,
                monitor: w.raw['monitor'] as String,
                search: w.raw['search'] == true,
              ),
            });
          } on ApiException catch (e) {
            if (e.status != 400) rethrow;
            // Refused: perhaps something else added it first.
            owned = await library();
            return owned.contains(id) ? done() : fail(e.message);
          }
          // Noted first: a failed cleanup must not lose the news.
          sent.add((title: w, error: null));
          await done();
        });
      } on ApiException catch (e) {
        // Trouble with the server as a whole stops here; anything else is
        // this title's alone, which stays waiting while the rest are tried.
        if (e is NetworkException ||
            e is WrongServerException ||
            const {401, 403, 429, 502, 503, 504}.contains(e.status)) {
          rethrow;
        }
        blocked[w.name] = e.message;
      } on FileSystemException catch (e) {
        diagnose('queue update', e);
        blocked[w.name] = 'Could not be updated on this phone.';
      }
    }
  }
}
