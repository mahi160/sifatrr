import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/data.dart';
import 'package:trakrr/images.dart';
import 'package:trakrr/jellyfin.dart';
import 'package:trakrr/marks.dart';
import 'package:trakrr/media.dart';
import 'package:trakrr/models.dart';
import 'package:trakrr/queue.dart';
import 'package:trakrr/resource.dart';
import 'package:trakrr/screens/details.dart';
import 'package:trakrr/screens/seasons.dart';
import 'package:trakrr/screens/watching.dart';
import 'package:trakrr/settings.dart';
import 'package:trakrr/widgets.dart';

import 'fakes.dart';

const _arr = {
  'sonarrUrl': 'home:8989',
  'sonarrKey': 's-key',
  'radarrUrl': 'home:7878',
  'radarrKey': 'r-key',
};
const _jellyfin = {
  'jellyfinUrl': 'home:8096',
  'jellyfinToken': 'j-token',
  'jellyfinUserId': 'u1',
};

/// Services over servers that answer what [answer] says; probes are answered.
Services _services(
  FutureOr<Object?> Function(http.Request request) answer, {
  Map<String, String> settings = _arr,
  MemoryStore? store,
}) => Services(
  Settings({...settings}),
  MockClient((request) async {
    final path = request.url.path;
    if (path == '/ping') return json({'status': 'OK'});
    if (path == '/System/Info/Public') {
      return json({'ProductName': 'Jellyfin Server'});
    }
    final body = await answer(request);
    return body is http.Response ? body : json(body ?? <Object>[]);
  }),
  store: store ?? MemoryStore(),
  queue: AddQueue(MemoryQueueStore()),
);

Media _show(Map<String, dynamic> raw) => Media(raw, isMovie: false);

JellyItem _item(String id, Map<String, String> ids, {bool played = true}) =>
    JellyItem({
      'Id': id,
      'Type': 'Movie',
      'ProviderIds': ids,
      'UserData': {'Played': played},
    });

void main() {
  test('services at one address keep separate saved answers (C01)', () {
    final s = _services(
      (_) => null,
      settings: {..._arr, 'radarrUrl': 'home:8989'},
    );
    for (final pair in [s.calendars, s.queues, s.healths]) {
      final names = {for (final r in pair) (r as Resource<Object?>).name};
      expect(names, hasLength(2));
    }
  });

  testWidgets('a replaced list of the same length is loaded (C01)', (
    tester,
  ) async {
    Resource<String> resource(String name) => Resource<String>(
      store: MemoryStore(),
      name: name,
      fetch: () async => utf8.encode(jsonEncode(name)),
      parse: (json) => json as String,
    );
    final first = resource('first'), second = resource('second');
    Widget page(Resource<String> r) => MaterialApp(
      home: Synced(
        resources: [r],
        builder: (_, _) => ListView(children: [Text(r.data ?? '-')]),
      ),
    );
    await tester.pumpWidget(page(first));
    await tester.pumpAndSettle();
    await tester.pumpWidget(page(second));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
  });

  group('the queue (C02)', () {
    final all = [
      for (var i = 1; i <= 501; i++)
        {
          'id': i,
          // One pack lies across the first page's end.
          'downloadId': i >= 199 && i <= 202 ? 'pack' : 'd$i',
          'status': 'downloading',
        },
    ];

    Future<Resource<List<Download>>> load(
      Object? Function(int page) page,
    ) async {
      final s = _services(
        (r) => page(int.parse(r.url.queryParameters['page']!)),
        settings: {'radarrUrl': 'home:7878', 'radarrKey': 'r'},
      );
      await s.queues.single.load();
      return s.queues.single;
    }

    Map<String, Object> page(int n, {int limit = 200}) => {
      'totalRecords': all.length,
      'records': all.skip((n - 1) * limit).take(limit).toList(),
    };

    test('is read to its last page', () async {
      final queue = await load(page);
      expect(queue.data, hasLength(498));
      expect(queue.data!.singleWhere((d) => d.key == 'pack').ids, [
        199,
        200,
        201,
        202,
      ]);
    });

    test('is a failure, not a part, when a page is missing', () async {
      for (final broken in <Object Function()>[
        () => json({'message': 'Broken'}, 500),
        () => page(1), // The same page again.
        () => {'totalRecords': 501, 'records': <Object>[]},
      ]) {
        final queue = await load((n) => n == 3 ? broken() : page(n));
        expect(queue.data, isNull);
        expect(queue.error, isNotNull);
      }
    });
  });

  test('a pack shows what is wrong with any of it (C03)', () {
    final fine = {'id': 1, 'downloadId': 'p', 'status': 'downloading'};
    final bad = {
      'id': 2,
      'downloadId': 'p',
      'status': 'completed',
      'trackedDownloadStatus': 'warning',
      'errorMessage': 'No space',
    };
    for (final records in [
      [fine, bad],
      [bad, fine],
    ]) {
      final d = Download.group(records, isMovie: false).single;
      expect(d.stuck, isTrue);
      expect(d.ids, unorderedEquals([1, 2]));
      expect(d.problems, ['No space']);
    }
    final blank = Download.group([
      {'id': 3, 'downloadId': ''},
      {'id': 4, 'downloadId': ''},
    ], isMovie: false);
    expect(blank.map((d) => d.key).toSet(), hasLength(2));
  });

  group('disks', () {
    Map<String, Object> mount(String path, [int free = 5]) => {
      'path': path,
      'freeSpace': free,
      'totalSpace': 10,
    };
    List<Map<String, String>> folders(List<String> paths) => [
      for (final p in paths) {'path': p},
    ];

    test('one server down leaves the other\'s, and says so (C05)', () async {
      final s = _services(
        (r) => r.url.port == 8989
            ? json({'message': 'Broken'}, 500)
            : r.url.path.endsWith('rootfolder')
            ? folders(['/movies'])
            : [mount('/')],
      );
      final (:disks, :errors) = await s.disks();
      expect(disks.single.folders, ['/movies']);
      expect(errors.single, contains('Sonarr'));
    });

    test('are told apart by mount, not by size (C06)', () async {
      final s = _services((r) {
        final sonarr = r.url.port == 8989;
        if (r.url.path.endsWith('rootfolder')) {
          return folders(
            sonarr
                ? ['/tv/', '/tv2', '/tv/kids/a', r'D:\Shows']
                : ['/tv', '/other'],
          );
        }
        return sonarr
            ? [
                mount('/'),
                mount('/tv'),
                mount('/tv2/'),
                mount('/tv/kids'),
                mount(r'D:\'),
              ]
            // Same path and size as Sonarr's /tv, but not the same free space.
            : [mount('/tv'), mount('/other')];
      });
      final (:disks, errors: _) = await s.disks();
      expect(
        [for (final d in disks) d.folders.join(' ')],
        unorderedEquals([
          '/tv /tv/',
          '/tv2',
          '/tv/kids/a',
          r'D:\Shows',
          '/other',
        ]),
      );
    });
  });

  testWidgets('pulling Activity refreshes storage (C05)', (tester) async {
    FlutterSecureStorage.setMockInitialValues({..._arr});
    final servers = FakeServers();
    await startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: FakeDevice(),
    );
    servers.broken.add('/diskspace');
    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Disk space: Radarr'), findsOneWidget);

    servers.broken.clear();
    await tester.fling(find.text('Downloads'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.textContaining('Disk space:'), findsNothing);
    expect(find.textContaining('free of'), findsWidgets);
  });

  test('marking makes a seen history stale, not an unseen one (C07)', () async {
    var fetched = 0;
    var fail = false;
    Services make() => _services((r) {
      if (r.url.queryParameters['filters'] == 'IsPlayed') fetched++;
      if (fail) return json({'message': 'Broken'}, 500);
      return {'Items': <Object>[]};
    }, settings: _jellyfin);

    final unseen = make();
    await unseen.setPlayed('x', true);
    unseen.refreshStale();
    await pumpEventQueue();
    expect(fetched, 0);

    final s = make();
    await s.history.load();
    await s.setPlayed('x', true);
    await s.history.load();
    expect(fetched, 2);

    void listener() {}
    s.history.addListener(listener); // On screen.
    await s.setPlayed('x', false);
    await s.history.load();
    expect(fetched, 3);

    fail = true;
    await expectLater(s.setPlayed('x', true), throwsA(anything));
    await s.history.load();
    fail = false;
    await s.history.load();
    expect(s.history.error, isNull);
    expect(s.history.expired, isFalse);
  });

  testWidgets('only the latest episode answers count (C08)', (tester) async {
    final episodes = <Completer<Object>>[];
    var watchFails = true;
    final services = _services((r) {
      if (r.url.path.endsWith('/Episodes')) {
        if (watchFails) return json({'message': 'Broken'}, 500);
        return {
          'Items': [
            {'Id': 'e1', 'ParentIndexNumber': 1, 'IndexNumber': 1},
          ],
        };
      }
      episodes.add(Completer());
      return episodes.last.future;
    }, settings: {..._arr, ..._jellyfin});
    final changes = Changes();
    addTearDown(changes.dispose);
    Widget page(int version, JellyItem? item) => MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          slivers: [
            Seasons(
              media: _show({
                'id': 3,
                'version': version,
                'seasons': [
                  {'seasonNumber': 1},
                ],
              }),
              services: services,
              changes: changes,
              jellyfin: item,
            ),
          ],
        ),
      ),
    );
    List<Object> answer(String title) => [
      {'id': 31, 'seasonNumber': 1, 'episodeNumber': 1, 'title': title},
    ];
    final item = JellyItem({'Id': 'show'});

    await tester.pumpWidget(page(1, item));
    await tester.pump();
    await tester.pumpWidget(page(2, item));
    await tester.pump();
    episodes[1].complete(answer('Newer'));
    await tester.pump();
    episodes[0].complete(answer('Older'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Season 1'));
    await tester.pumpAndSettle();
    expect(find.text('1. Newer'), findsOneWidget);

    expect(find.textContaining('could not be loaded'), findsOneWidget);
    watchFails = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mark 1. Newer watched'), findsOneWidget);

    await tester.pumpWidget(page(2, null));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mark 1. Newer watched'), findsNothing);
    for (final late in episodes.where((e) => !e.isCompleted)) {
      late.complete(answer('Newer'));
    }
    await tester.pumpAndSettle();
  });

  testWidgets('a title removed elsewhere loses its controls (C09)', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({..._arr});
    final servers = FakeServers();
    await startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: FakeDevice(),
    );
    await tester.tap(find.text('Owned Film'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsOneWidget);

    final services = tester
        .widget<DetailsScreen>(find.byType(DetailsScreen))
        .services;
    servers.broken.add('/movie');
    await services.changed(movies: true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsOneWidget);

    servers.broken.clear();
    servers.movies.clear();
    await services.changed(movies: true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsNothing);
    expect(find.text('Add'), findsOneWidget);
  });

  test('an accepted add shows though the list cannot be read (C10)', () async {
    var posted = false;
    final s = _services((r) {
      if (r.method == 'POST') {
        posted = true;
        return {...jsonDecode(r.body) as Map<String, dynamic>, 'id': 9};
      }
      if (posted && r.url.path.endsWith('/movie')) {
        return json({'message': 'Broken'}, 500);
      }
      return <Object>[];
    });
    final library = s.library(movies: true);
    await library.load();
    final film = Media({'tmdbId': 61, 'title': 'Far Film'}, isMovie: true);
    expect(await s.add(film, const {}), isFalse);
    expect(library.data!.single.id, 9);
    expect(library.error, isNotNull);
  });

  testWidgets('a lost answer to an add is not sent twice (C10)', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({..._arr});
    final servers = FakeServers()..loseAdd = true;
    await startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: FakeDevice(),
    );
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).hitTestable(), 'hot');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PosterCard).hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    final send = find.textContaining('Add to ');
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();

    expect(servers.requests.where((r) => r.method == 'POST'), hasLength(1));
    // The library was read again, and has it.
    expect(find.byTooltip('More actions'), findsOneWidget);
  });

  test('damaged saved credits are repaired, not trusted (C11)', () async {
    var answer = <String, Object>{
      'credits': {
        'cast': [
          {'name': 'Ada Actor'},
        ],
      },
    };
    final store = MemoryStore();
    final s = _services(
      (_) => answer,
      settings: {'tmdbKey': 'abc'},
      store: store,
    );
    final film = Media({'tmdbId': 50}, isMovie: true);
    await store.write('data', 'title-movie-50', utf8.encode('{broken'));
    expect((await s.extras(film, 'US'))!.cast.single.name, 'Ada Actor');

    // A day old, and the server now answers nonsense.
    final saved = (await store.read('data', 'title-movie-50'))!;
    store.files['data/title-movie-50'] = (
      bytes: saved.bytes,
      at: DateTime(2000),
    );
    answer = {'status_message': 'Odd'};
    expect((await s.extras(film, 'US'))!.cast.single.name, 'Ada Actor');
    expect((await store.read('data', 'title-movie-50'))!.bytes, saved.bytes);

    store.files.clear();
    await expectLater(s.extras(film, 'US'), throwsA(isA<Exception>()));
  });

  test('unclear identity never authorizes deletion (C12)', () {
    final film = Media({'tmdbId': 50, 'imdbId': 'tt1'}, isMovie: true);
    JellyItem? certain(List<JellyItem> items) =>
        WatchIndex(items).certain(film);
    expect(
      certain([
        _item('a', {'Tmdb': '50'}),
      ]),
      isNotNull,
    );
    expect(
      certain([
        _item('a', {'Imdb': 'tt1'}),
      ]),
      isNotNull,
    );
    expect(
      certain([
        _item('a', {'Tmdb': '51', 'Imdb': 'tt1'}),
      ]),
      isNull,
    );
    expect(
      certain([
        _item('a', {'Tmdb': '50'}),
        _item('b', {'Tmdb': '50'}, played: false),
      ]),
      isNull,
    );
    expect(
      certain([
        _item('a', {'Tmdb': '0'}),
      ]),
      isNull,
    );
    final series = JellyItem({
      'Id': 's',
      'Type': 'Series',
      'ProviderIds': {'Tmdb': '50'},
    });
    expect(WatchIndex([series]).certain(film), isNull);

    final show = _show({'id': 1, 'tvdbId': 9, 'tmdbId': 7});
    final other = _show({'tvdbId': 8, 'tmdbId': 7});
    expect(Marks(owned: [show]).copyOf(other), isNull);
    final wrong = JellyItem({
      'Id': 's',
      'Type': 'Series',
      'ProviderIds': {'Tvdb': '8', 'Tmdb': '7'},
    });
    expect(WatchIndex([wrong]).find(show), isNull);
  });

  testWidgets('yesterday goes when the day changes (C13)', (tester) async {
    FlutterSecureStorage.setMockInitialValues({..._arr});
    var now = DateTime(2026, 3, 10, 23, 59);
    final servers = FakeServers();
    await startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: FakeDevice(),
      now: () => now,
    );
    int fetches() =>
        servers.requests.where((r) => r.url.path.endsWith('calendar')).length;
    await tester.tap(find.text('Releases'));
    await tester.pumpAndSettle();
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Some Show'), findsWidgets);
    final before = fetches();

    now = DateTime(2026, 3, 11, 0, 1);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Some Show'), findsNothing);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Some Movie'), findsWidgets);
    expect(fetches(), before + 2);
  });

  test('the horizon moves over a month end and a clock change (C13)', () async {
    var now = DateTime(2026, 3, 7, 23);
    final s = Services(
      Settings({'radarrUrl': 'home:7878', 'radarrKey': 'r'}),
      MockClient(
        (r) async => r.url.path == '/ping'
            ? json({'status': 'OK'})
            : json([
                for (final day in ['03-07', '03-08', '04-06', '04-07'])
                  {'title': day, 'digitalRelease': '2026-${day}T00:00:00Z'},
              ]),
      ),
      store: MemoryStore(),
      queue: AddQueue(MemoryQueueStore()),
      now: () => now,
    );
    await s.calendars.single.load();
    List<String> days() => [for (final r in s.releases) r.media.title];
    expect(days(), ['03-07', '03-08', '04-06']);
    expect(s.rollOver(), isFalse);
    now = DateTime(2026, 3, 8, 0, 1);
    expect(s.rollOver(), isTrue);
    expect(days(), ['03-08', '04-06', '04-07']);
  });

  testWidgets('one of two sessions ending refreshes history (C07)', (
    tester,
  ) async {
    var sessions = ['a', 'b'];
    var fetched = 0;
    final s = _services((r) {
      if (r.url.queryParameters['filters'] == 'IsPlayed') fetched++;
      if (r.url.path != '/Sessions') return {'Items': <Object>[]};
      return [
        for (final id in sessions)
          {
            'Id': id,
            'NowPlayingItem': {'Id': 'film', 'Type': 'Movie', 'Name': 'Film'},
          },
      ];
    }, settings: _jellyfin);
    await tester.runAsync(s.history.load);
    s.history.addListener(() {});
    await tester.pumpWidget(
      Images(
        store: MemoryStore(),
        client: MockClient((_) async => http.Response('', 404)),
        child: MaterialApp(
          home: Scaffold(
            body: NowPlaying(
              services: s,
              kind: Kind.all,
              active: true,
              onOpen: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fetched, 1);
    sessions = ['a'];
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(fetched, 2);
  });

  testWidgets('a paused download is in the queue, not downloading (C14)', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({..._arr});
    final servers = FakeServers()
      ..queue = [
        {'id': 77, 'movieId': 5, 'status': 'paused'},
      ];
    await startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: FakeDevice(),
    );
    expect(find.text('1 in queue'), findsOneWidget);
    expect(find.textContaining('downloading'), findsNothing);
    expect(find.text('In queue'), findsOneWidget);
  });

  test('labels, filters and counts agree (C14)', () {
    Media show(int? have, int? total, {bool monitored = true}) => _show({
      'id': 1,
      'monitored': monitored,
      if (have != null)
        'statistics': {'episodeFileCount': have, 'episodeCount': total},
    });
    Media film({bool monitored = true, bool available = true}) => Media({
      'id': 1,
      'monitored': monitored,
      'isAvailable': available,
    }, isMovie: true);
    for (final (media, label, downloaded, missing) in [
      (show(null, null), 'In library', false, false),
      (show(2, 0), 'Downloaded', true, false),
      (show(0, 0), 'Not released', false, false),
      (show(1, 2), '1 of 2 episodes', false, true),
      (show(1, 2, monitored: false), '1 of 2 episodes', false, false),
      (film(available: false), 'Not released', false, false),
      (film(monitored: false), 'Not monitored', false, false),
      (film(), 'Missing', false, true),
    ]) {
      expect(
        (media.state!.label, media.downloaded, media.missing),
        (label, downloaded, missing),
        reason: '${media.raw}',
      );
    }
    for (final (status, state, stuck, active) in [
      ('downloading', 'Downloading', false, true),
      ('queued', 'Queued', false, false),
      ('paused', 'Paused', false, false),
      ('delay', 'Delayed', false, false),
      ('completed', 'Waiting to import', false, false),
      ('warning', 'Needs attention', true, false),
      ('failed', 'Needs attention', true, false),
      ('somethingNew', 'Needs attention', true, false),
    ]) {
      final d = Download([
        {'id': 1, 'status': status},
      ], isMovie: true);
      expect((d.state, d.stuck, d.active), (state, stuck, active));
    }
    expect(Marks(queued: {'m:1'}).statusOf(film())!.label, 'In queue');
  });
}
