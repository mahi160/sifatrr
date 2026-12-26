// Work counts for section E of TODO.md: what is fetched, read, built or written.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/data.dart';
import 'package:trakrr/images.dart';
import 'package:trakrr/jellyfin.dart';
import 'package:trakrr/media.dart';
import 'package:trakrr/posters.dart';
import 'package:trakrr/queue.dart';
import 'package:trakrr/screens/history.dart';
import 'package:trakrr/screens/activity.dart';
import 'package:trakrr/screens/downloads.dart';
import 'package:trakrr/screens/seasons.dart';
import 'package:trakrr/settings.dart';
import 'package:trakrr/states.dart';
import 'package:trakrr/store.dart';
import 'package:trakrr/updater.dart';

import 'fakes.dart';

const _settings = {
  'sonarrUrl': 'home:8989',
  'sonarrKey': 's-key',
  'radarrUrl': 'home:7878',
  'radarrKey': 'r-key',
};

Services _services(
  FakeServers servers, {
  AddQueue? queue,
  Map<String, String> settings = _settings,
}) => Services(
  Settings({...settings}),
  servers.client,
  store: MemoryStore(),
  queue: queue ?? AddQueue(MemoryQueueStore()),
  now: () => DateTime(2026, 3, 10, 9),
);

Waiting _waiting(int id, String at) => Waiting.of(
  Media({'tmdbId': id, 'title': 'Film $id'}, isMovie: true),
  at: at,
  profile: 4,
  folder: '/tv/Web',
);

int _gets(FakeServers servers, String path) => servers.requests
    .where((r) => r.method == 'GET' && r.url.path == '/api/v3/$path')
    .length;

class _CountingQueueStore extends MemoryQueueStore {
  int scans = 0, reads = 0;

  /// Deletions that succeed before the phone stops the app.
  int? deletesLeft;

  @override
  Future<Map<String, String>> readAll() {
    scans++;
    return super.readAll();
  }

  @override
  Future<String?> read(String name) {
    reads++;
    return super.read(name);
  }

  @override
  Future<void> delete(String name) async {
    final left = deletesLeft;
    if (left != null) {
      if (left == 0) throw const FileSystemException('Stopped');
      deletesLeft = left - 1;
    }
    return super.delete(name);
  }
}

class _CountingDevice extends FakeDevice {
  int writes = 0;

  @override
  Future<void> upcoming(String json) {
    writes++;
    return super.upcoming(json);
  }
}

void main() {
  testWidgets('idle ticks publish and write nothing (E01)', (tester) async {
    FlutterSecureStorage.setMockInitialValues({..._settings});
    final queued = MemoryQueueStore();
    final device = _CountingDevice();
    final at = _services(FakeServers()).radarr.identity;
    // Refused, so it stays without anything to send.
    final refused = Waiting({..._waiting(61, at).raw, 'error': 'No'});
    await AddQueue(queued).put(refused);
    await startApp(
      tester,
      servers: FakeServers(),
      store: MemoryStore(),
      queued: queued,
      device: device,
    );
    final marks = tester.widget<Marked>(find.byType(Marked)).notifier!;
    var published = 0;
    marks.addListener(() => published++);
    final writes = device.writes;

    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
    }
    expect(published, 0);
    expect(device.writes, writes);

    // The background task dealt with it.
    queued.files.remove(refused.name);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(published, greaterThan(0));
    expect(marks.value.waiting, isEmpty);
  });

  test('a queue read that finds nothing new tells nobody (E01)', () async {
    final store = MemoryQueueStore();
    final queue = AddQueue(store);
    var told = 0;
    queue.addListener(() => told++);
    for (var i = 0; i < 4; i++) {
      await queue.load();
    }
    expect(told, 1);
    // Saved by the background task.
    final w = _waiting(61, 'home:7878');
    store.files[w.name] = jsonEncode(w.raw);
    await queue.load();
    expect(told, 2);
  });

  test('a batch reads each saved addition once (E02)', () async {
    for (final count in [10, 50]) {
      final servers = FakeServers();
      final store = _CountingQueueStore();
      final queue = AddQueue(store);
      final services = _services(servers, queue: queue);
      // Already in the library, so each is only cleared.
      for (var id = 1; id <= count; id++) {
        servers.movies.add({'id': 100 + id, 'tmdbId': 1000 + id});
        final w = _waiting(1000 + id, services.radarr.identity);
        await store.write(w.name, jsonEncode(w.raw));
      }
      await queue.send(services);
      expect((store.scans, store.reads), (2, count));
      expect(store.files, isEmpty);
    }
  });

  test('a batch cut short is finished without adding twice (E02)', () async {
    final servers = FakeServers();
    final store = _CountingQueueStore();
    final queue = AddQueue(store);
    final services = _services(servers, queue: queue);
    servers.movieLookup = [
      {'tmdbId': 61, 'title': 'Far Film'},
      {'tmdbId': 62, 'title': 'Farther Film'},
    ];
    for (final id in [61, 62]) {
      await queue.put(_waiting(id, services.radarr.identity));
    }
    store.deletesLeft = 1;
    await queue.send(services);
    expect(store.files, hasLength(1));

    store.deletesLeft = null;
    await AddQueue(store).send(services);
    expect(store.files, isEmpty);
    expect(servers.requests.where((r) => r.method == 'POST'), hasLength(2));
  });

  testWidgets('twenty deletions refresh the library once (E03)', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({..._settings});
    final servers = FakeServers();
    servers.movies
      ..clear()
      ..addAll([
        for (var i = 1; i <= 20; i++)
          {'id': i, 'tmdbId': i, 'title': 'Film $i', 'sizeOnDisk': i << 30},
      ]);
    servers.undeletable.add('3');
    await startApp(
      tester,
      servers: servers,
      store: MemoryStore(),
      queued: MemoryQueueStore(),
      device: FakeDevice(),
    );
    await tester.tap(find.byTooltip('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Free up space'));
    await tester.pumpAndSettle();
    // Tall enough for every row.
    tester.view.physicalSize = const Size(1200, 9000);
    await tester.pumpAndSettle();
    for (var i = 1; i <= 20; i++) {
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is Checkbox && w.semanticLabel == 'Select Film $i',
        ),
      );
      await tester.pump();
    }
    final movies = _gets(servers, 'movie');
    final calendar = _gets(servers, 'calendar');
    await tester.tap(find.textContaining('Delete 20'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete files'));
    await tester.pumpAndSettle();

    expect(servers.requests.where((r) => r.method == 'DELETE'), hasLength(20));
    expect(_gets(servers, 'movie') - movies, 1);
    // Sonarr was not touched, so this is Radarr's alone.
    expect(_gets(servers, 'calendar') - calendar, 1);
    expect(find.text('Not everything was deleted'), findsOneWidget);
  });

  test('the library is sorted once for each list (E04)', () async {
    final servers = FakeServers();
    servers.movies.addAll([
      {
        'id': 6,
        'tmdbId': 51,
        'title': 'Another',
        'sizeOnDisk': 1,
        'added': '2026-01-01T00:00:00Z',
      },
    ]);
    final services = _services(servers);
    await services.library(movies: true).load();
    final newest = services.newest;
    expect([for (final m in newest) m.title], ['Another', 'Owned Film']);
    expect(services.byName.first.title, 'Another');
    expect(services.biggest.first.title, 'Another');
    // Another feed changing leaves the order as it is.
    await services.queues.last.load();
    expect(identical(services.newest, newest), isTrue);

    servers.movies.removeLast();
    await services.library(movies: true).load(force: true);
    expect([for (final m in services.newest) m.title], ['Owned Film']);
  });

  testWidgets('a long queue builds only the cards in view (E05)', (
    tester,
  ) async {
    final servers = FakeServers()
      ..queue = [
        for (var i = 1; i <= 500; i++)
          {'id': i, 'downloadId': 'd$i', 'title': 'Download $i'},
      ];
    final services = _services(servers);
    await tester.pumpWidget(
      MaterialApp(
        home: ActivityScreen(services: services, onOpen: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.childrenDelegate, isA<SliverChildBuilderDelegate>());
    expect(
      find.byType(DownloadCard, skipOffstage: false).evaluate().length,
      inExclusiveRange(0, 40),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    final at = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final offset = at.position.pixels;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(at.position.pixels, offset);

    final asked = _gets(servers, 'queue');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 15));
    expect(_gets(servers, 'queue'), asked);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('only what is on screen is fetched again (E06)', () async {
    final servers = FakeServers();
    final services = _services(
      servers,
      settings: {..._settings, 'jellyfinUrl': 'home:8096'},
    );
    await services.history.load();
    services.history.expire();
    var asked = servers.requests.length;
    services.refreshStale();
    await pumpEventQueue();
    expect(servers.requests.length, asked);

    void shown() {}
    services.history.addListener(shown);
    services.refreshStale();
    await pumpEventQueue();
    expect(servers.requests.length, greaterThan(asked));
    services.history.removeListener(shown);

    asked = _gets(servers, 'qualityprofile');
    await Future.wait([
      services.choices(movies: true),
      services.choices(movies: true),
    ]);
    expect(_gets(servers, 'qualityprofile') - asked, 1);
    // Done with, so the next ask is a fresh one.
    await services.choices(movies: true);
    expect(_gets(servers, 'qualityprofile') - asked, 2);
  });

  test('a play date is read once (E07)', () {
    final item = JellyItem({
      'UserData': {'LastPlayedDate': '2025-12-31T23:00:00Z'},
    });
    expect(identical(item.lastPlayed, item.lastPlayed), isTrue);
    expect(JellyItem({}).lastPlayed, isNull);
  });

  testWidgets('history totals span the year end and undated items (E07)', (
    tester,
  ) async {
    Map<String, Object> played(String id, int hours, [String? on]) => {
      'Id': id,
      'Name': id,
      'Type': 'Movie',
      'RunTimeTicks': hours * 36000000000,
      'UserData': {'Played': true, 'LastPlayedDate': ?on},
    };
    final servers = FakeServers()
      ..history = [
        played('New', 2, '2026-01-15T12:00:00Z'),
        played('Old', 3, '2025-12-15T12:00:00Z'),
        played('Undated', 4),
      ];
    final services = _services(
      servers,
      settings: {..._settings, 'jellyfinUrl': 'home:8096'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HistoryScreen(services: services, onOpen: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    // Nine hours in all; the chart has only the dated five.
    for (final text in ['9', '3h', '2h', 'Dec', 'Jan']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('episodes are asked for only when their show changes (E08)', (
    tester,
  ) async {
    final servers = FakeServers()..episodes = 3;
    final services = _services(servers);
    final changes = Changes();
    addTearDown(changes.dispose);
    Widget page({bool monitored = true}) => MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          slivers: [
            Seasons(
              media: Media({
                'id': 3,
                'seasons': [
                  {'seasonNumber': 1, 'monitored': monitored},
                ],
              }, isMovie: false),
              services: services,
              changes: changes,
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    // The same show in a list fetched again, as when another title changed.
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(_gets(servers, 'episode'), 1);

    await tester.pumpWidget(page(monitored: false));
    await tester.pumpAndSettle();
    expect(_gets(servers, 'episode'), 2);
  });

  test('two sizes of one image share a transfer (E09)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    var transfers = 0;
    final client = MockClient((_) async {
      transfers++;
      return http.Response('not an image', 200);
    });
    final image = CachedImage('http://home/poster.jpg', MemoryStore(), client);
    Future<void> show() async {
      final failed = [Completer<void>(), Completer<void>()];
      for (final (i, width) in [100, 200].indexed) {
        ResizeImage(image, width: width)
            .resolve(ImageConfiguration.empty)
            .addListener(
              ImageStreamListener(
                (_, _) {},
                onError: (_, _) => failed[i].complete(),
              ),
            );
      }
      await Future.wait([for (final f in failed) f.future]);
      await pumpEventQueue();
    }

    await show();
    expect(transfers, 1);
    // What did not decode is asked for again.
    await show();
    expect(transfers, 2);
  });

  group('the APK is written as it arrives (E10)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory directory;
    late FileStore store;
    final installed = <Object?>[];
    var downloads = 0;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('trakrr');
      store = FileStore(directory);
      installed.clear();
      downloads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(Updater.channel, (call) async {
            installed.add(call.arguments);
            return null;
          });
    });
    tearDown(() => directory.delete(recursive: true));

    List<String> files() {
      final updates = Directory('${directory.path}/updates');
      return [
        if (updates.existsSync())
          for (final f in updates.listSync()) f.path,
      ];
    }

    Future<Updater> updater(
      Stream<List<int>> Function() body, {
      int? size,
      int? length,
    }) async {
      final updater = Updater(
        client: MockClient.streaming((request, _) async {
          if (request.url.host == 'api.github.com') {
            final release = json({
              'tag_name': 'v9.0.0',
              'assets': [
                {
                  'name': 'trakrr-9.0.0.apk',
                  'size': ?size,
                  'browser_download_url': 'https://github.test/app.apk',
                },
              ],
            });
            return http.StreamedResponse(Stream.value(release.bodyBytes), 200);
          }
          downloads++;
          return http.StreamedResponse(body(), 200, contentLength: length);
        }),
        store: store,
        version: '1.0.0',
      );
      await updater.check();
      return updater;
    }

    Stream<List<int>> chunks() =>
        Stream.fromIterable(List.generate(64, (i) => List.filled(1 << 16, i)));

    test('whole, and used again without a second download', () async {
      final u = await updater(chunks, size: 64 << 16, length: 64 << 16);
      await u.install();
      await u.install();
      expect(u.error, isNull);
      expect(downloads, 1);
      expect(installed, hasLength(2));
      expect(await File(installed.first as String).length(), 64 << 16);
      expect(files(), [installed.first]);
    });

    test('of no stated length', () async {
      final u = await updater(chunks);
      await u.install();
      expect(u.error, isNull);
      expect(installed, hasLength(1));
    });

    test('but not when cut off, short or out of room', () async {
      for (final body in [
        () async* {
          yield [1, 2, 3];
          throw http.ClientException('connection lost');
        },
        () => Stream.value([1, 2, 3]),
        () async* {
          yield [1, 2, 3];
          throw const FileSystemException('No space left');
        },
      ]) {
        final u = await updater(body, size: 10);
        await u.install();
        expect(u.error, isNotNull);
        expect(files(), isEmpty);
      }
      expect(installed, isEmpty);
    });
  });
}
