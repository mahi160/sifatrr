import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'data.dart';
import 'marks.dart';
import 'media.dart';

/// A title to add once its server can be reached. Holds what was chosen, not
/// the server's object, which is looked up when sending.
class Waiting {
  Waiting(this.raw);

  Waiting.of(
    Media m, {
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
       };

  final Map<String, dynamic> raw;

  bool get isMovie => raw['movie'] == true;
  String get title => raw['title'] as String;
  String get folder => raw['folder'] as String;
  int get profile => raw['profile'] as int;

  /// Why it could not be added; null while it is still to be sent.
  String? get error => raw['error'] as String?;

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
  Future<void> write(String name, String body);
  Future<void> delete(String name);
}

/// Not in the cache folder, which Android may empty.
class FileQueueStore implements QueueStore {
  FileQueueStore(this.directory);

  final Directory directory;

  File _file(String name) => File('${directory.path}/$name');

  @override
  Future<Map<String, String>> readAll() async {
    if (!await directory.exists()) return {};
    final files = <String, String>{};
    await for (final entry in directory.list()) {
      if (entry is! File || entry.path.endsWith('.part')) continue;
      try {
        files[entry.uri.pathSegments.last] = await entry.readAsString();
      } on FileSystemException {
        // Removed meanwhile.
      }
    }
    return files;
  }

  @override
  Future<void> write(String name, String body) async {
    await directory.create(recursive: true);
    final part = File('${directory.path}/$name.part');
    await part.writeAsString(body);
    await part.rename(_file(name).path);
  }

  @override
  Future<void> delete(String name) async {
    try {
      await _file(name).delete();
    } on FileSystemException {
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

  /// Titles that will be sent once their server answers.
  bool get pending => items.any((w) => w.error == null);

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
    for (final MapEntry(:key, :value) in (await store.readAll()).entries) {
      if (!key.startsWith('add-')) continue;
      try {
        found.add(Waiting(jsonDecode(value) as Map<String, dynamic>));
      } catch (_) {
        await store.delete(key);
      }
    }
    items = found..sort((a, b) => a.title.compareTo(b.title));
    notifyListeners();
  }

  Future<void> put(Waiting w) async {
    await store.write(w.name, jsonEncode(w.raw));
    await load();
  }

  Future<void> remove(Waiting w) async {
    await store.delete(w.name);
    await load();
  }

  Future<void> retry(Waiting w) => put(Waiting({...w.raw}..remove('error')));

  Future<Map<String, dynamic>?> options(String server) async {
    final body = (await store.readAll())['options-$server'];
    return body == null ? null : jsonDecode(body) as Map<String, dynamic>;
  }

  Future<void> saveOptions(String server, Map<String, Object?> options) =>
      store.write('options-$server', jsonEncode(options));

  /// Adds whatever can be added now. A call while one is running joins it.
  Future<List<Sent>> send(Services services) =>
      _sending ??= _send(services).whenComplete(() => _sending = null);

  Future<List<Sent>> _send(Services services) async {
    await load();
    final sent = <Sent>[];
    // Each server on its own: one being away must not hold back the other.
    for (final movies in [true, false]) {
      final waiting = [
        for (final w in items)
          if (w.isMovie == movies && w.error == null) w,
      ];
      final server = services.arr(movies: movies);
      if (waiting.isEmpty || !server.configured) continue;
      try {
        await _sendTo(server, waiting, sent);
      } on ApiException {
        // Out of reach or unwell: everything left stays waiting.
      }
    }
    return sent;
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

    Future<void> fail(Waiting w, String error) async {
      await put(Waiting({...w.raw, 'error': error}));
      sent.add((title: w, error: error));
    }

    for (final w in waiting) {
      final id = w.raw[idKey];
      // Checking first makes a repeat harmless, e.g. after a lost answer.
      if (owned.contains(id)) {
        await remove(w);
        continue;
      }
      if (!(profiles as List).any((p) => p['id'] == w.profile) ||
          !(folders as List).any((f) => f['path'] == w.folder)) {
        await fail(w, 'That folder or quality is no longer on the server.');
        continue;
      }
      try {
        final found = await server.get('$kind/lookup', {
          'term': '${w.isMovie ? 'tmdb' : 'tvdb'}:$id',
        }) as List;
        if (found.isEmpty) {
          await fail(w, '${server.name} cannot find it.');
          continue;
        }
        await server.post(kind, {
          ...found.first as Map<String, dynamic>,
          ...addOptions(
            isMovie: w.isMovie,
            profile: w.profile,
            folder: w.folder,
            monitor: w.raw['monitor'] as String,
            search: w.raw['search'] == true,
          ),
        });
        await remove(w);
        sent.add((title: w, error: null));
      } on ApiException catch (e) {
        if (e.status != 400) rethrow;
        // Refused: perhaps something else added it first.
        owned = await library();
        if (owned.contains(id)) {
          await remove(w);
        } else {
          await fail(w, e.message);
        }
      }
    }
  }
}
