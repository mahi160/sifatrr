import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/device.dart';
import 'package:trakrr/main.dart';
import 'package:trakrr/queue.dart';
import 'package:trakrr/store.dart';

class MemoryQueueStore implements QueueStore {
  final files = <String, String>{};

  @override
  Future<Map<String, String>> readAll() async => {...files};

  final claimed = <String>{};

  @override
  Future<String?> read(String name) async => files[name];

  @override
  Future<void> write(String name, String body) async => files[name] = body;

  @override
  Future<void> delete(String name) async => files.remove(name);

  @override
  Future<bool> claim(String name) async => claimed.add(name);

  @override
  Future<void> release(String name) async => claimed.remove(name);
}

/// A phone whose storage can be made to fail.
class FailingQueueStore extends MemoryQueueStore {
  bool failRead = false, failWrite = false, failDelete = false;

  static const _error = FileSystemException('No space left');

  @override
  Future<Map<String, String>> readAll() async =>
      failRead ? throw _error : super.readAll();

  @override
  Future<void> write(String name, String body) async =>
      failWrite ? throw _error : super.write(name, body);

  @override
  Future<void> delete(String name) async =>
      failDelete ? throw _error : super.delete(name);
}

class FakeDevice implements Device {
  bool watching = false;
  bool failWatch = false;
  bool denyNotify = false;
  var asked = 0;
  var releases = '';

  @override
  Future<void> watchQueue(bool waiting) async {
    if (failWatch) throw PlatformException(code: 'unavailable');
    watching = waiting;
  }

  @override
  Future<void> askToNotify() async {
    asked++;
    if (denyNotify) throw PlatformException(code: 'denied');
  }

  @override
  Future<void> upcoming(String json) async => releases = json;
}

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

class MemoryStore implements Store {
  final files = <String, Saved>{};

  /// Stamps what is saved; [startApp] gives it the app's clock.
  DateTime Function() now = DateTime.now;

  @override
  String path(String folder, String key) => '$folder/$key';

  @override
  Future<Saved?> read(String folder, String key) async =>
      files[path(folder, key)];

  @override
  Future<void> write(String folder, String key, List<int> bytes) async =>
      files[path(folder, key)] = (bytes: Uint8List.fromList(bytes), at: now());

  @override
  Future<int?> length(String folder, String key) async =>
      files[path(folder, key)]?.bytes.length;

  @override
  Future<void> save(
    String folder,
    String key,
    Stream<List<int>> chunks,
  ) async => write(folder, key, [await for (final c in chunks) ...c]);

  @override
  Future<void> clear(String folder) async =>
      files.removeWhere((key, _) => key.startsWith('$folder/'));
}

/// Fake Sonarr (port 8989), Radarr (port 7878), Jellyfin (8096) and TMDB.
class FakeServers {
  final requests = <http.Request>[];
  final down = <String>{};
  Object? addError;

  /// Hosts where something else now answers, with a web page.
  final impostors = <String>{};

  bool deleteFails = false;

  /// An add arrives, but its answer does not.
  bool loseAdd = false;

  /// Holds back title lookups until completed.
  Completer<void>? stallLookup;

  /// What every movie lookup answers, when set.
  List<Map<String, dynamic>>? movieLookup;

  /// What every show lookup answers, when set.
  List<Map<String, dynamic>>? showLookup;

  /// Paths, by their ending, that fail while the rest of the server answers.
  final broken = <String>{};

  /// Holds back the answer to "has the code been approved?".
  Completer<void>? stallApproval;

  /// Holds back paths, by their ending and optionally their method
  /// (`'POST movie'`), until completed.
  final stalls = <String, Completer<void>>{};

  /// Each Jellyfin's own id, by host.
  final jellyfinIds = <String, String>{};

  /// Ids of movies whose deletion fails.
  final undeletable = <String>{};

  /// The status a lookup of a term fails with.
  final lookupErrors = <String, int>{};
  final movies = <Map<String, dynamic>>[
    {
      'id': 5,
      'tmdbId': 50,
      'title': 'Owned Film',
      'year': 2020,
      'hasFile': true,
      'monitored': true,
      'qualityProfileId': 4,
      'movieFile': {
        'size': 1610612736,
        'quality': {
          'quality': {'name': 'Bluray-1080p'},
        },
      },
    },
  ];
  final shows = <Map<String, dynamic>>[];
  var queue = <Map<String, dynamic>>[];
  String? release;
  int? apkSize;
  var episodes = 1;
  var approved = false;
  var filmPlayed = true;

  var health = <Map<String, dynamic>>[];
  var collections = <Map<String, dynamic>>[];

  /// What Sonarr's calendar lists, when set.
  List<Map<String, dynamic>>? episodeCalendar;
  var history = <Map<String, dynamic>>[];
  var offers = <Map<String, dynamic>>[];
  var episodeFiles = <Map<String, dynamic>>[];

  /// Which of a show's episodes Jellyfin marks watched.
  var watchedEpisodes = <int>{};
  var shownInJellyfin = <Map<String, dynamic>>[];

  http.Request get post => requests.singleWhere((r) => r.method == 'POST');

  http.Request only(String method) =>
      requests.singleWhere((r) => r.method == method);

  http.Response _jellyfin(http.Request request) {
    final session = {
      'AccessToken': 'j-token',
      'User': {'Id': 'u1', 'Name': 'sifat'},
    };
    final film = {
      'Id': 'film',
      'Name': 'Owned Film',
      'Type': 'Movie',
      'ProviderIds': {'Tmdb': '50'},
      'UserData': {'Played': filmPlayed},
    };
    Map<String, Object> episode(String name, int number) => {
      'Id': 'ep$number',
      'Name': name,
      'Type': 'Episode',
      'SeriesId': 'show',
      'SeriesName': 'Some Show',
      'ParentIndexNumber': 1,
      'IndexNumber': number,
      'RunTimeTicks': 100,
      'UserData': {'PlaybackPositionTicks': 40},
    };
    return switch (request.url.path) {
      '/System/Info/Public' => json({
        'ProductName': 'Jellyfin Server',
        'Id': jellyfinIds[request.url.host] ?? 'first',
      }),
      '/QuickConnect/Enabled' => json(true),
      '/QuickConnect/Initiate' => json({'Secret': 'shh', 'Code': '123456'}),
      '/QuickConnect/Connect' => json({'Authenticated': approved}),
      '/Users/AuthenticateWithQuickConnect' ||
      '/Users/AuthenticateByName' => json(session),
      '/Items' => json({
        'Items': request.url.queryParameters['filters'] == 'IsPlayed'
            ? history
            : [film, ...shownInJellyfin],
      }),
      '/Shows/show/Episodes' => json({
        'Items': [
          for (final e in episodeFiles)
            {
              'Id': 'e${e['episodeNumber']}',
              'Type': 'Episode',
              'ParentIndexNumber': 1,
              'IndexNumber': e['episodeNumber'],
              'UserData': {
                'Played': watchedEpisodes.contains(e['episodeNumber']),
              },
            },
        ],
      }),
      '/UserItems/Resume' => json({
        'Items': [episode('Half Done', 1)],
      }),
      '/Shows/NextUp' => json({
        'Items': [episode('Up Next', 2)],
      }),
      '/Sessions' => json([
        {'UserName': 'idle', 'DeviceName': 'Laptop'},
        {
          'UserName': 'sifat',
          'DeviceName': 'TV',
          'NowPlayingItem': episode('On Screen', 3),
          'PlayState': {'PositionTicks': 50, 'IsPaused': false},
        },
      ]),
      '/UserPlayedItems/film' => () {
        filmPlayed = request.method == 'POST';
        return json({'Played': filmPlayed});
      }(),
      _ => json(<Object>[], 404),
    };
  }

  /// Requests no handler expected; each was answered with a 404.
  final unexpected = <String>[];

  http.Response _refuse(http.Request request) {
    unexpected.add('${request.method} ${request.url.path}');
    return json({'message': 'Unexpected request'}, 404);
  }

  /// Changes, each to only what it names.
  http.Response _write(http.Request request, String path, bool sonarr) {
    final titles = sonarr ? shows : movies;
    final title = sonarr ? 'series' : 'movie';
    final body = request.body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    final ok = json(<String, Object>{});
    bool named(Object? ids, Object? id) => (ids as List).contains(id);
    final one = path.startsWith('$title/')
        ? titles.where((t) => '$title/${t['id']}' == path).firstOrNull
        : null;
    switch (request.method) {
      case 'POST' when path == title:
        if (addError != null) return json(addError!, 400);
        final added = {...body, 'id': 9};
        titles.add(added);
        if (loseAdd) throw http.ClientException('connection lost');
        return json(added, 201);
      case 'POST' when path == 'command' || path == 'release':
        return ok;
      case 'PUT' when path == '$title/editor':
        final ids = body[sonarr ? 'seriesIds' : 'movieIds'];
        for (final t in titles.where((t) => named(ids, t['id']))) {
          t.addAll({...body}..remove(sonarr ? 'seriesIds' : 'movieIds'));
        }
        return ok;
      case 'PUT' when sonarr && one != null:
        titles[titles.indexOf(one)] = body;
        return ok;
      case 'PUT' when sonarr && path == 'episode/monitor':
        for (final e in episodeFiles) {
          if (named(body['episodeIds'], e['id'])) {
            e['monitored'] = body['monitored'];
          }
        }
        return ok;
      case 'DELETE':
        if (deleteFails) return json({'message': 'Disk is read only'}, 500);
        if (path == 'queue/bulk') {
          queue.removeWhere((r) => named(body['ids'], r['id']));
        } else if (sonarr && path == 'episodefile/bulk') {
          for (final e in episodeFiles) {
            if (named(body['episodeFileIds'], e['episodeFileId'])) {
              e['episodeFileId'] = 0;
            }
          }
        } else if (path.startsWith('$title/')) {
          final id = path.substring(title.length + 1);
          if (undeletable.contains(id)) {
            return json({'message': 'Disk is read only'}, 500);
          }
          // Deleting what is already gone is not a fault of the request.
          titles.removeWhere((t) => '${t['id']}' == id);
        } else {
          return _refuse(request);
        }
        return http.Response('', 200);
    }
    return _refuse(request);
  }

  late final client = MockClient((request) async {
    requests.add(request);
    final url = request.url;
    if (down.contains(url.host) || down.contains('${url.port}')) {
      throw http.ClientException('unreachable');
    }
    if (impostors.contains(url.host)) {
      return http.Response('<html>A printer</html>', 200);
    }
    if (url.host == 'api.github.com') {
      return release == null
          ? json({'message': 'Not Found'}, 404)
          : json({
              'tag_name': 'v$release',
              'assets': [
                {
                  'name': 'trakrr-$release.apk',
                  'size': ?apkSize,
                  'browser_download_url': 'https://github.test/app.apk',
                },
              ],
            });
    }
    if (url.host == 'github.test') return http.Response('apk', 200);
    if (url.host == 'api.themoviedb.org') {
      if (url.path == '/3/search/movie') {
        return json({
          'results': [
            {
              'id': 61,
              'title': 'Far Film',
              'release_date': '2024-05-01',
              'overview': 'Seen from far away.',
            },
          ],
        });
      }
      if (url.path == '/3/search/tv') {
        return json({'results': <Object>[]});
      }
      if (url.path.endsWith('/external_ids')) return json({'tvdb_id': 42});
      if (url.path.endsWith('/movie/50')) {
        return json({
          'credits': {
            'cast': [
              {'name': 'Ada Actor', 'character': 'Hero'},
            ],
          },
          'watch/providers': {
            'results': {
              'US': {
                'flatrate': [
                  {'provider_name': 'Netflix'},
                ],
              },
            },
          },
          'recommendations': {
            'results': [
              {'id': 60, 'title': 'Hot Film', 'release_date': '2025-01-01'},
            ],
          },
        });
      }
      return json({
        'results': [
          {'id': 7, 'name': 'Hot Show', 'first_air_date': '2026-01-01'},
        ],
      });
    }
    if (broken.any(url.path.endsWith)) {
      return json({'message': 'Broken'}, 500);
    }
    if (url.path == '/QuickConnect/Connect' && stallApproval != null) {
      await stallApproval!.future;
    }
    for (final MapEntry(:key, :value) in stalls.entries.toList()) {
      final [...method, ending] = key.split(' ');
      if (url.path.endsWith(ending) &&
          (method.isEmpty || method.single == request.method)) {
        await value.future;
      }
    }
    if (url.port == 8096) return _jellyfin(request);
    if (url.path == '/ping') return json({'status': 'OK'});
    final path = url.path.replaceFirst('/api/v3/', '');
    if (path.endsWith('/lookup') && stallLookup != null) {
      await stallLookup!.future;
    }
    if (path.endsWith('/lookup')) {
      final term = url.queryParameters['term'];
      if (lookupErrors[term] case final status?) {
        return http.Response('Lookup failed', status);
      }
      if (path == 'movie/lookup' && movieLookup != null) {
        return json(movieLookup!);
      }
      if (path == 'series/lookup' && showLookup != null) {
        return json(showLookup!);
      }
    }
    final sonarr = url.port == 8989;
    if (request.method != 'GET') return _write(request, path, sonarr);
    return switch (path) {
      'system/status' => json({'appName': sonarr ? 'Sonarr' : 'Radarr'}),
      'calendar' when sonarr && episodeCalendar != null => json(
        episodeCalendar!,
      ),
      'calendar' when sonarr => json([
        {
          'seasonNumber': 2,
          'episodeNumber': 3,
          'title': 'Pilot Light',
          'airDateUtc': '2026-03-10T12:00:00Z',
          'hasFile': false,
          'series': {'id': 1, 'title': 'Some Show'},
        },
      ]),
      'calendar' => json([
        {
          'id': 2,
          'title': 'Some Movie',
          'inCinemas': '2025-11-01T00:00:00Z',
          'digitalRelease': '2026-03-11T00:00:00Z',
          'physicalRelease': null,
          'hasFile': true,
        },
      ]),
      'series' => json(shows),
      'movie' => json(movies),
      'queue/details' => json(queue),
      'queue' => json({'records': sonarr ? const <Object>[] : queue}),
      'health' => json(sonarr ? const <Object>[] : health),
      'diskspace' => json([
        {'path': '/', 'freeSpace': 10 << 30, 'totalSpace': 20 << 30},
        {'path': '/tv', 'freeSpace': 100 << 30, 'totalSpace': 4000 << 30},
      ]),
      'collection' => json(collections),
      'release' => json(offers),
      'episode' when episodeFiles.isNotEmpty => json(episodeFiles),
      'episode' => json([
        for (var i = 1; i <= episodes; i++)
          {
            'id': 30 + i,
            'seasonNumber': 1,
            'episodeNumber': i,
            'title': i == 1 ? 'First One' : 'Part $i',
            'airDateUtc': '2026-01-01T00:00:00Z',
            'hasFile': false,
            'monitored': true,
          },
      ]),
      'series/lookup' => json([
        {
          'title': 'Hot Show',
          'tvdbId': 42,
          'year': 2026,
          'overview': 'A very long story. ' * 80,
        },
      ]),
      'movie/lookup' when url.queryParameters['term'] == 'tmdb:61' => json([
        {'title': 'Far Film', 'tmdbId': 61, 'year': 2024},
      ]),
      'movie/lookup' => json([
        {'title': 'Hot Film', 'tmdbId': 60, 'year': 2025},
      ]),
      'importlist/movie' => json([
        {'title': 'Hot Film', 'tmdbId': 60, 'isTrending': true},
      ]),
      'qualityprofile' => json([
        {'id': 4, 'name': 'HD-1080p'},
        {'id': 6, 'name': 'Ultra-HD'},
      ]),
      'rootfolder' => json([
        {'path': '/tv/Cartoon'},
        {'path': '/tv/Web'},
      ]),
      _ when path.startsWith('series/') => switch (shows.where(
        (show) => 'series/${show['id']}' == path,
      )) {
        final found when found.isNotEmpty => json(found.first),
        _ => _refuse(request),
      },
      'credit' || 'queue/status' => json(<Object>[]),
      _ => _refuse(request),
    };
  });
}

/// A phone set up with Sonarr and Radarr at `home`, plus [extra].
void configure([Map<String, String> extra = const {}]) {
  FlutterSecureStorage.setMockInitialValues({
    'sonarrUrl': 'home:8989',
    'sonarrKey': 's-key',
    'radarrUrl': 'home:7878',
    'radarrKey': 'r-key',
    ...extra,
  });
}

/// Starts the app on a phone with a three-button navigation bar 48dp tall.
/// [network] is given what stands in for Android reporting a network change.
Future<void> startApp(
  WidgetTester tester, {
  required FakeServers servers,
  required Store store,
  required QueueStore queued,
  required FakeDevice device,
  void Function(MockStreamHandlerEventSink)? network,
  DateTime Function()? now,
}) async {
  tester.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('trakrr/network'),
    MockStreamHandler.inline(
      // A block body: returning the sink would be sent back as an answer.
      onListen: (_, events) {
        network?.call(events);
      },
    ),
  );
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.padding = const FakeViewPadding(bottom: 144);
  tester.view.viewPadding = const FakeViewPadding(bottom: 144);
  addTearDown(tester.view.reset);
  final clock = now ?? () => DateTime(2026, 3, 10, 9);
  if (store is MemoryStore) store.now = clock;
  await tester.pumpWidget(
    TrakrrApp(
      key: UniqueKey(),
      client: servers.client,
      store: store,
      queueStore: queued,
      device: device,
      version: '1.1.0',
      now: clock,
    ),
  );
  await tester.pumpAndSettle();
}
