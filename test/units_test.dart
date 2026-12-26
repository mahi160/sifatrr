import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:trakrr/api.dart';
import 'package:trakrr/cleanup.dart';
import 'package:trakrr/data.dart';
import 'package:trakrr/diagnostics.dart';
import 'package:trakrr/jellyfin.dart';
import 'package:trakrr/media.dart';
import 'package:trakrr/queue.dart';
import 'package:trakrr/resource.dart';
import 'package:trakrr/settings.dart';

import 'fakes.dart';

void main() {
  var time = DateTime(2026, 3, 10, 9);
  DateTime clock() => time;
  setUp(() => time = DateTime(2026, 3, 10, 9));

  group('freshness follows the given clock', () {
    late MemoryStore store;
    var fetches = 0;
    Object? fails;
    Completer<void>? hold;

    Resource<Object?> resource() => Resource<Object?>(
      store: store,
      name: 'n',
      now: clock,
      parse: (json) => json,
      fetch: () async {
        fetches++;
        await hold?.future;
        if (fails != null) throw ApiException('down');
        return Uint8List.fromList(utf8.encode('[]'));
      },
    );

    setUp(() {
      store = MemoryStore()..now = clock;
      fetches = 0;
      fails = null;
      hold = null;
    });

    test('until the age is reached, or the clock goes back', () async {
      final r = resource();
      await r.load();
      time = time.add(const Duration(minutes: 5, seconds: -1));
      await r.load();
      expect(fetches, 1);
      time = time.add(const Duration(seconds: 1));
      await r.load();
      expect(fetches, 2);
      time = time.subtract(const Duration(hours: 1));
      await r.load();
      expect(fetches, 3);
      // A saved answer is aged by the same clock.
      await resource().load();
      expect(fetches, 3);
    });

    test('a failure is retried at the next load', () async {
      final r = resource();
      fails = true;
      await r.load();
      fails = null;
      await r.load();
      expect((fetches, r.error), (2, null));
    });

    test('a load forced during another asks once more', () async {
      final r = resource();
      hold = Completer();
      final first = r.load();
      while (fetches == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      final forced = [r.load(force: true), r.load(force: true)];
      hold!.complete();
      await Future.wait([first, ...forced]);
      expect(fetches, 2);
    });

    test('a server is left alone for half a minute', () async {
      final servers = FakeServers()..down.add('home');
      final server = ArrClient(
        name: 'Sonarr',
        urls: ['home:8989'],
        apiKey: 'k',
        client: servers.client,
        now: clock,
      );
      await expectLater(server.address(), throwsA(isA<NetworkException>()));
      time = time.add(const Duration(seconds: 29));
      expect(server.recentlyUnreachable, isTrue);
      time = time.add(const Duration(seconds: 1));
      expect(server.recentlyUnreachable, isFalse);
      time = time.subtract(const Duration(minutes: 1));
      expect(server.recentlyUnreachable, isFalse);
    });
  });

  test('a TMDB title reads the same from every list', () {
    Media read(Map<String, dynamic> item) =>
        Media.fromTmdb(item, isMovie: false);
    final show = read({
      'id': 7,
      'name': 'Hot Show',
      'first_air_date': '2026-01-01',
      'poster_path': '/p.jpg',
    });
    expect(
      (show.tmdbId, show.title, show.year, show.poster, show.partial),
      (7, 'Hot Show', 2026, 'https://image.tmdb.org/t/p/w342/p.jpg', true),
    );
    expect(read({'id': 8, 'name': 'Undated'}).year, isNull);
  });

  test('adding now and adding later tell the server the same', () async {
    final servers = FakeServers();
    final queue = AddQueue(MemoryQueueStore());
    final services = Services(
      Settings({'radarrUrl': 'home:7878', 'radarrKey': 'r-key'}),
      servers.client,
      store: MemoryStore(),
      queue: queue,
    );
    final film = Media({'tmdbId': 61, 'title': 'Far Film'}, isMovie: true);
    final found = await services.resolve(
      Media(film.raw, isMovie: true, partial: true),
    );

    await services.add(
      found!,
      addOptions(isMovie: true, profile: 4, folder: '/tv/Web', search: false),
    );
    final now = jsonDecode(servers.post.body);
    servers.requests.clear();
    servers.movies.removeLast();
    await queue.put(
      Waiting.of(
        film,
        at: services.radarr.identity,
        profile: 4,
        folder: '/tv/Web',
        search: false,
      ),
    );
    await queue.send(services);

    expect(jsonDecode(servers.post.body), now);
  });

  test('saved choices of the wrong shape are not used', () async {
    final store = MemoryQueueStore();
    final queue = AddQueue(store);
    for (final body in [
      '{"profiles": [{"id": "4"}], "folders": []}',
      '{"profiles": [], "folders": [1]}',
    ]) {
      store.files['options-Radarr'] = body;
      expect(await queue.options('Radarr'), isNull);
    }
  });

  test('what may be deleted is decided from the lists alone', () {
    Map<String, dynamic> episode(int number, int file) => {
      'id': 30 + number,
      'seasonNumber': 1,
      'episodeNumber': number,
      'episodeFileId': file,
    };
    final watched = {
      for (var i = 1; i <= 3; i++)
        (1, i): JellyItem({
          'Id': 'e$i',
          'UserData': {'Played': i < 3},
        }),
    };
    Cleanup plan(String status, List<Map<String, dynamic>> episodes) =>
        planCleanup(
          Media({'title': 'S', 'status': status}, isMovie: false),
          watched: watched,
          episodes: episodes,
        );

    // One file holds a watched and an unwatched episode: it stays.
    final some = plan('ended', [
      episode(1, 91),
      episode(2, 92),
      episode(3, 92),
    ]);
    expect(some.files.keys, [91]);
    expect(some.episodes, [31]);
    expect(some.whole, isFalse);
    expect(plan('ended', [episode(1, 91)]).whole, isTrue);
    expect(plan('continuing', [episode(1, 91)]).whole, isFalse);
    expect(() => plan('ended', [episode(3, 93)]), throwsA(isA<ApiException>()));
  });

  test('a swallowed failure is noted once, without what it says', () {
    final lines = <String>[];
    final sink = diagnosticsSink;
    diagnosticsSink = lines.add;
    addTearDown(() => diagnosticsSink = sink);
    resetDiagnostics();
    const secret = 'http://home:8989?apikey=s-key Private Title';

    for (var i = 0; i < 3; i++) {
      diagnose('cache write', const FileSystemException(secret));
      diagnose('cache read', const FormatException(secret));
      diagnose('refresh', ApiException(secret, status: 401));
    }

    expect(lines, [
      'trakrr: cache write failed (storage)',
      'trakrr: cache read failed (parse)',
      'trakrr: refresh failed (auth)',
    ]);
  });
}
