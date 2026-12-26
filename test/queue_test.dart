import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trakrr/api.dart';
import 'package:trakrr/data.dart';
import 'package:trakrr/device.dart';
import 'package:trakrr/queue.dart';
import 'package:trakrr/settings.dart';

import 'fakes.dart';

void main() {
  late FakeServers servers;
  late MemoryQueueStore store;

  setUp(() {
    servers = FakeServers();
    store = MemoryQueueStore();
  });

  Services services(
    AddQueue queue, {
    String host = 'home',
    DateTime Function() now = DateTime.now,
  }) => Services(
    Settings({'radarrUrl': '$host:7878', 'radarrKey': 'r-key'}),
    servers.client,
    store: MemoryStore(),
    queue: queue,
    now: now,
  );

  String saved({String? at = 'http://home:7878', int id = 61}) => jsonEncode({
    'movie': true,
    'tmdbId': id,
    'tvdbId': 0,
    'title': id == 61 ? 'Far Film' : 'Other Film',
    'year': 2024,
    'poster': null,
    'profile': 4,
    'folder': '/tv/Web',
    'monitor': 'all',
    'search': true,
    'at': ?at,
  });

  int posts() => servers.requests.where((r) => r.method == 'POST').length;

  /// Starts a send and holds it between reading the queue and posting.
  Future<(AddQueue, Future<List<Sent>>)> held() async {
    servers.stallLookup = Completer();
    final queue = AddQueue(store);
    final sending = queue.send(services(queue));
    while (!servers.requests.any((r) => r.url.path.endsWith('/lookup'))) {
      await Future<void>.delayed(Duration.zero);
    }
    return (queue, sending);
  }

  test('two senders add a title once', () async {
    store.files['add-movie-61'] = saved();
    final app = AddQueue(store), background = AddQueue(store);

    await Future.wait([
      app.send(services(app)),
      background.send(services(background)),
    ]);

    expect(posts(), 1);
    expect(store.files, isEmpty);
    expect(store.claimed, isEmpty);
  });

  test('a title cancelled before it was posted stays cancelled', () async {
    store.files['add-movie-61'] = saved();
    final (queue, sending) = await held();

    await queue.remove(queue.items.single);
    servers.stallLookup!.complete();

    expect(await sending, isEmpty);
    expect(posts(), 0);
    expect(store.files, isEmpty);
  });

  test('a replaced choice is not overwritten by the old send', () async {
    store.files['add-movie-61'] = saved();
    final (queue, sending) = await held();

    final replacement = saved().replaceFirst('/tv/Web', '/tv/Cartoon');
    await queue.put(Waiting.parse('add-movie-61', replacement));
    servers.stallLookup!.complete();
    await sending;

    expect(posts(), 0);
    expect(store.files['add-movie-61'], replacement);
  });

  test('a title being posted cannot be cancelled', () async {
    store.files['add-movie-61'] = saved();
    servers.stalls['POST movie'] = Completer();
    final queue = AddQueue(store);
    final sending = queue.send(services(queue));
    while (posts() == 0) {
      await Future<void>.delayed(Duration.zero);
    }

    await expectLater(queue.remove(queue.items.single), throwsA(anything));
    servers.stalls['POST movie']!.complete();
    await sending;

    expect(store.files, isEmpty);
  });

  test('another server is never given a queued title', () async {
    for (final at in ['http://home:7878', null]) {
      store.files['add-movie-61'] = saved(at: at);
      final queue = AddQueue(store);

      await queue.send(services(queue, host: 'other'));

      expect(posts(), 0, reason: 'chosen on $at');
      expect(store.files, contains('add-movie-61'));
    }
  });

  test('a saved addition that cannot be trusted is set aside', () async {
    store.files.addAll({
      'add-movie-1': '{}',
      'add-movie-2': 'not json',
      'add-movie-3': saved(), // Named for another title.
      'add-movie-61': saved(),
    });
    final queue = AddQueue(store);

    await queue.send(services(queue));

    expect(posts(), 1);
    expect(queue.unreadable, hasLength(3));
    await queue.discardUnreadable();
    expect(store.files, isEmpty);
  });

  test('a title whose lookup fails does not hold back the next', () async {
    store.files['add-movie-61'] = saved();
    store.files['add-movie-62'] = saved(id: 62); // Sent after Far Film.
    servers
      ..lookupErrors['tmdb:61'] = 500
      ..movieLookup = [
        {'title': 'Other Film', 'tmdbId': 62},
      ];
    final queue = AddQueue(store);

    final sent = await queue.send(services(queue));

    expect(sent.single.title.title, 'Other Film');
    expect(store.files.keys, ['add-movie-61']);
    expect(queue.blocked['add-movie-61'], 'Radarr: HTTP 500');
    expect(queue.items.single.error, isNull);
  });

  test('a server in trouble is left alone for a while', () async {
    store.files['add-movie-61'] = saved();
    var now = DateTime(2026);
    final queue = AddQueue(store);
    final s = services(queue, now: () => now);
    int lookups() =>
        servers.requests.where((r) => r.url.path.endsWith('/lookup')).length;

    servers.lookupErrors['tmdb:61'] = 429;
    await queue.send(s);
    await queue.send(s);
    expect(lookups(), 1);
    expect(queue.blocked['add-movie-61'], 'Radarr: HTTP 429');

    now = now.add(const Duration(minutes: 1));
    await queue.send(s);
    expect(lookups(), 2);
    // Twice as long the second time.
    now = now.add(const Duration(minutes: 1));
    await queue.send(s);
    expect(lookups(), 2);

    servers.lookupErrors['tmdb:61'] = 401;
    queue.resume();
    await queue.send(s);
    expect(
      queue.blocked['add-movie-61'],
      'Radarr rejected the API key. Update it in Settings.',
    );

    servers.down.add('home');
    s.reconnect();
    queue.resume();
    await queue.send(s);
    final asked = servers.requests.length;
    await queue.send(s);
    expect(servers.requests, hasLength(asked));
    expect(queue.items.single.error, isNull);
  });

  test('only the title asked for is ever added', () async {
    store.files['add-movie-61'] = saved();
    final queue = AddQueue(store);
    final s = services(queue);
    final wanted = Waiting.parse('add-movie-61', saved()).media;
    servers.movieLookup = [
      {'title': 'Hot Film', 'tmdbId': 60},
      {'title': 'Far Film', 'tmdbId': 61},
    ];
    expect((await s.resolve(wanted))?.tmdbId, 61);
    await queue.send(s);
    expect(jsonDecode(servers.post.body)['tmdbId'], 61);

    servers
      ..requests.clear()
      ..movies.removeLast()
      ..movieLookup = [
        {'title': 'Hot Film', 'tmdbId': 60},
        {'title': 'No Id', 'tmdbId': 0},
      ];
    store.files['add-movie-61'] = saved();
    final again = services(queue);
    expect(await again.resolve(wanted), isNull);
    await queue.send(again);
    expect(posts(), 0);
  });

  test('a storage failure keeps the title and says so', () async {
    final failing = FailingQueueStore()..files['add-movie-61'] = saved();
    final queue = AddQueue(failing);
    await queue.load();

    failing.failRead = true;
    await queue.load();
    expect(queue.failure, isNotNull);
    expect(queue.items, hasLength(1));
    failing.failRead = false;

    failing.failDelete = true;
    await expectLater(
      queue.remove(queue.items.single),
      throwsA(predicate((e) => '$e'.contains('Could not save'))),
    );
    expect(queue.items, hasLength(1));

    // Added, but still on the phone afterwards.
    final sent = await queue.send(services(queue));
    expect(sent.single.error, isNull);
    expect(queue.items, hasLength(1));
    failing.failDelete = false;
    await queue.send(services(queue));
    expect(posts(), 1);
    expect(failing.files, isEmpty);
    expect(failing.claimed, isEmpty);

    // A rename fails while noting a refusal.
    failing.files['add-movie-62'] = saved(id: 62);
    failing.failWrite = true;
    servers.movieLookup = [];
    expect(await queue.send(services(queue)), isEmpty);
    expect(queue.items.single.error, isNull);
    expect(queue.blocked['add-movie-62'], isNotNull);
  });

  test('the background job ends only when nothing is left', () async {
    final jobs = <bool>[];
    final queue = AddQueue(store);
    Future<void> run({Future<void> Function(bool)? watch}) => runQueueJob(
      queue,
      send: () => queue.send(services(queue)),
      notify: (_) async => throw StateError('notifications are off'),
      watch: watch ?? (waiting) async => jobs.add(waiting),
    );

    store.files['add-movie-61'] = saved();
    await run();
    expect(posts(), 1);
    expect(jobs, [false]);

    // The app queues a title while the job is being cancelled.
    jobs.clear();
    await run(
      watch: (waiting) async {
        jobs.add(waiting);
        if (!waiting) store.files['add-movie-62'] = saved(id: 62);
      },
    );
    expect(jobs, [false, true]);

    final failing = FailingQueueStore()..failRead = true;
    jobs.clear();
    await runQueueJob(
      AddQueue(failing),
      send: () async => [],
      notify: (_) async {},
      watch: (waiting) async => jobs.add(waiting),
    );
    expect(jobs, isEmpty);
  });

  test('files: one holder at a time, and a dead holder is replaced', () async {
    final folder = await Directory.systemTemp.createTemp('queue');
    addTearDown(() => folder.delete(recursive: true));
    final app = FileQueueStore(folder), background = FileQueueStore(folder);

    expect(await app.claim('add-movie-61'), isTrue);
    expect(await background.claim('add-movie-61'), isFalse);
    await app.write('add-movie-61', saved());
    expect(await background.readAll(), {'add-movie-61': saved()});

    await File('${folder.path}/add-movie-61.claim')
        .setLastModified(DateTime.now().subtract(const Duration(hours: 1)));
    expect(await background.claim('add-movie-61'), isTrue);
    await background.release('add-movie-61');
    expect(await app.claim('add-movie-61'), isTrue);
  });

  group('on real files', () {
    late Directory folder;
    late FileQueueStore files;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('queue');
      files = FileQueueStore(folder);
    });
    tearDown(() => folder.delete(recursive: true));

    List<String> names() =>
        [for (final f in folder.listSync()) f.uri.pathSegments.last]..sort();

    test('the app and its background task add a title once', () async {
      await files.write('add-movie-61', saved());
      final app = AddQueue(files);
      final background = AddQueue(FileQueueStore(folder));

      await Future.wait([
        app.send(services(app)),
        background.send(services(background)),
      ]);

      expect(posts(), 1);
      expect(names(), isEmpty);
    });

    test(
      'a half written file is never sent, a damaged one set aside',
      () async {
        await File('${folder.path}/add-movie-61.7.part').writeAsString('{"mov');
        await files.write('add-movie-62', '{"mov');
        final queue = AddQueue(files);

        await queue.send(services(queue));

        expect(posts(), 0);
        expect(names(), ['add-movie-61.7.part', 'bad-add-movie-62']);
        expect(await files.read('bad-add-movie-62'), '{"mov');
      },
    );

    test('a disk that cannot be written is reported', () async {
      // A file where the folder should be.
      final blocked = File('${folder.path}/blocked');
      await blocked.writeAsString('');
      final queue = AddQueue(FileQueueStore(Directory(blocked.path)));

      await expectLater(
        queue.put(Waiting.parse('add-movie-61', saved())),
        throwsA(isA<ApiException>()),
      );
      expect(names(), ['blocked']);
    });
  });
}
