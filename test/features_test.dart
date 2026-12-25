import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  late FakeServers servers;
  late MemoryStore store;
  late MemoryQueueStore queued;
  late FakeDevice device;
  MockStreamHandlerEventSink? network;

  void configure([Map<String, String> extra = const {}]) {
    FlutterSecureStorage.setMockInitialValues({
      'sonarrUrl': 'home:8989',
      'sonarrKey': 's-key',
      'radarrUrl': 'home:7878',
      'radarrKey': 'r-key',
      ...extra,
    });
  }

  const jellyfin = {
    'jellyfinUrl': 'home:8096',
    'jellyfinToken': 'j-token',
    'jellyfinUserId': 'u1',
    'jellyfinUser': 'sifat',
  };

  setUp(() {
    servers = FakeServers();
    store = MemoryStore();
    queued = MemoryQueueStore();
    device = FakeDevice();
    configure();
  });

  Future<void> start(WidgetTester tester) => startApp(
    tester,
    servers: servers,
    store: store,
    queued: queued,
    device: device,
    network: (events) => network = events,
  );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.first);
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) =>
      tap(tester, find.text(text));

  Future<void> open(WidgetTester tester, String tab) =>
      tap(tester, find.byTooltip(tab));

  Map<String, dynamic> download({String? problem}) => {
    'id': 77,
    'movieId': 5,
    'downloadId': 'abc',
    'title': 'Owned.Film.2020.1080p',
    'movie': {'title': 'Owned Film'},
    'status': problem == null ? 'downloading' : 'completed',
    'trackedDownloadStatus': problem == null ? 'ok' : 'warning',
    'size': 100,
    'sizeleft': 25,
    'statusMessages': [
      if (problem != null)
        {
          'title': 'Owned.Film.2020.1080p',
          'messages': [problem],
        },
    ],
  };

  testWidgets('each poster says in words where the title stands', (
    tester,
  ) async {
    servers.movies.add({
      'id': 6,
      'tmdbId': 51,
      'title': 'Wanted Film',
      'monitored': true,
      'hasFile': false,
    });
    servers.shows.add({
      'id': 3,
      'tvdbId': 9,
      'title': 'Half Show',
      'monitored': true,
      'statistics': {'episodeFileCount': 2, 'episodeCount': 8},
    });
    await start(tester);
    await open(tester, 'Library');

    expect(find.text('Downloaded'), findsNWidgets(2)); // And the filter.
    expect(find.text('Missing'), findsNWidgets(2));
    expect(find.text('2 of 8 episodes'), findsOneWidget);
    // Nothing is watched, so there is no tick anywhere.
    expect(find.bySemanticsLabel('Watched'), findsNothing);
  });

  testWidgets('a download in the queue shows on the poster', (tester) async {
    servers.queue = [download()];
    await start(tester);
    await open(tester, 'Library');

    expect(find.text('Downloading'), findsOneWidget);
  });

  testWidgets('activity lists downloads, faults and space, and removes', (
    tester,
  ) async {
    servers
      ..queue = [download(problem: 'No video files found')]
      ..health = [
        {
          'type': 'error',
          'message': 'All lists are unavailable',
          'wikiUrl': 'https://wiki.test/lists',
        },
        {'type': 'warning', 'message': 'New update is available'},
      ];
    await start(tester);
    expect(find.textContaining('2 problems'), findsOneWidget);
    await tapText(tester, 'Activity');

    expect(find.text('No video files found'), findsOneWidget);
    expect(find.text('All lists are unavailable'), findsOneWidget);
    expect(find.text('New update is available'), findsNothing);
    await tester.scrollUntilVisible(find.text('Free up space'), 200);
    expect(find.text('100.0 GB free of 3.9 TB'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Owned Film'), -200);
    await tapText(tester, 'Owned Film');
    await tapText(tester, 'Remove and find another');
    expect(servers.requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tapText(tester, 'Remove download');

    final sent = servers.only('DELETE');
    expect(sent.url.path, '/api/v3/queue/bulk');
    expect(sent.url.queryParameters['blocklist'], 'true');
    expect(jsonDecode(sent.body), {
      'ids': [77],
    });
  });

  testWidgets('a release can be picked by hand, after a question', (
    tester,
  ) async {
    servers.offers = [
      {
        'guid': 'bad',
        'indexerId': 1,
        'title': 'Film.CAM',
        'rejections': ['CAM is not wanted in profile'],
      },
      {
        'guid': 'good',
        'indexerId': 2,
        'title': 'Film.1080p',
        'size': 2147483648,
        'seeders': 12,
        'rejections': <String>[],
      },
    ];
    await start(tester);
    await tapText(tester, 'Owned Film');
    await tap(tester, find.byTooltip('Choose a release'));

    expect(find.text('2.0 GB • 12 seeders'), findsOneWidget);
    expect(find.text('CAM is not wanted in profile'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Film.1080p')).dy,
      lessThan(tester.getTopLeft(find.text('Film.CAM')).dy),
    );

    await tapText(tester, 'Film.1080p');
    expect(servers.requests.where((r) => r.method == 'POST'), isEmpty);
    await tapText(tester, 'Download');

    expect(jsonDecode(servers.post.body), {'guid': 'good', 'indexerId': 2});
  });

  testWidgets('freeing space deletes what was watched, for good', (
    tester,
  ) async {
    configure(jellyfin);
    servers.movies.first['sizeOnDisk'] = 1610612736;
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Free up space');
    expect(find.textContaining('Watched by sifat'), findsOneWidget);

    await tap(tester, find.byType(Checkbox));
    await tapText(tester, 'Delete 1 • 1.5 GB');
    expect(servers.requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tapText(tester, 'Delete files');

    final sent = servers.only('DELETE');
    expect(sent.url.path, '/api/v3/movie/5');
    expect(sent.url.queryParameters, {
      'deleteFiles': 'true',
      'addImportExclusion': 'true',
    });
  });

  testWidgets('a show still airing loses only its watched episodes', (
    tester,
  ) async {
    configure(jellyfin);
    servers
      ..movies.clear()
      ..shows.add({
        'id': 3,
        'tvdbId': 9,
        'title': 'Long Show',
        'status': 'continuing',
        'statistics': {'sizeOnDisk': 1073741824},
      })
      ..shownInJellyfin = [
        {
          'Id': 'show',
          'Type': 'Series',
          'Name': 'Long Show',
          'ProviderIds': {'Tvdb': '9'},
          'UserData': {'Played': true},
        },
      ]
      ..episodeFiles = [
        for (var i = 1; i <= 2; i++)
          {
            'id': 30 + i,
            'seasonNumber': 1,
            'episodeNumber': i,
            'episodeFileId': 90 + i,
          },
      ]
      // The second has not reached Jellyfin as watched.
      ..watchedEpisodes = {1};
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Free up space');
    await tap(tester, find.byType(Checkbox));
    await tapText(tester, 'Delete 1 • 1.0 GB');
    await tapText(tester, 'Delete files');

    expect(jsonDecode(servers.only('PUT').body), {
      'episodeIds': [31],
      'monitored': false,
    });
    final sent = servers.only('DELETE');
    expect(sent.url.path, '/api/v3/episodefile/bulk');
    expect(jsonDecode(sent.body), {
      'episodeFileIds': [91],
    });
  });

  testWidgets('collections show only what is missing from a started set', (
    tester,
  ) async {
    Map<String, Object> film(
      int id,
      String title, [
      String status = 'released',
    ]) => {'tmdbId': id, 'title': title, 'status': status};
    servers.collections = [
      {
        'tmdbId': 4,
        'title': 'Awaited Set',
        'movies': [film(50, 'Owned Film'), film(53, 'Untitled', 'announced')],
      },
      {
        'tmdbId': 1,
        'title': 'Owned Set',
        'movies': [film(50, 'Owned Film'), film(52, 'Missing Sequel')],
      },
      {
        'tmdbId': 2,
        'title': 'Complete Set',
        'movies': [film(50, 'Owned Film')],
      },
      {
        'tmdbId': 3,
        'title': 'Unstarted Set',
        'movies': [film(70, 'Other')],
      },
    ];
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Collections');

    expect(find.text('Owned Set'), findsOneWidget);
    expect(find.text('You have 1 of 2. Missing:'), findsNWidgets(2));
    // What can be had now comes before what is only announced.
    expect(
      tester.getTopLeft(find.text('Owned Set')).dy,
      lessThan(tester.getTopLeft(find.text('Awaited Set')).dy),
    );
    expect(find.bySemanticsLabel(RegExp('Missing Sequel')), findsWidgets);
    expect(find.text('Complete Set'), findsNothing);
    expect(find.text('Unstarted Set'), findsNothing);
  });

  testWidgets('history counts and lists what was watched', (tester) async {
    configure(jellyfin);
    Map<String, Object> played(String name, String type, String at) => {
      'Id': name,
      'Name': name,
      'Type': type,
      'RunTimeTicks': 36000000000, // An hour.
      'UserData': {'Played': true, 'LastPlayedDate': at},
    };
    servers.history = [
      played('New Film', 'Movie', '2026-03-09T12:00:00Z'),
      played('An Episode', 'Episode', '2026-03-02T12:00:00Z'),
      played('Old Film', 'Movie', '2025-01-05T12:00:00Z'),
    ];
    await start(tester);
    await tapText(tester, 'History');

    String number(String label) => tester
        .widget<Text>(
          find
              .descendant(
                of: find.ancestor(
                  of: find.text(label),
                  matching: find.byType(Column),
                ),
                matching: find.byType(Text),
              )
              .first,
        )
        .data!;
    expect(
      (number('Movies'), number('Episodes'), number('Hours')),
      ('1', '1', '2'),
    );
    expect(find.text('Yesterday'), findsOneWidget);
    await tapText(tester, 'All time');
    expect((number('Movies'), number('Hours')), ('2', '3'));
  });

  testWidgets('the widget is given the coming releases', (tester) async {
    await start(tester);

    final releases = jsonDecode(device.releases) as List;
    expect(releases.first, {
      'day': '2026-03-10',
      'title': 'Some Show',
      'detail': 'S2 • E3 - Pilot Light',
      'downloaded': false,
    });
  });

  /// Away from the servers but online, then queue a film found on TMDB.
  Future<void> queueWhileAway(WidgetTester tester) async {
    configure({'tmdbKey': 'key'});
    await start(tester); // Connected once: folders and qualities are saved.
    servers.down.add('home');
    network!.success(null);
    await tester.pumpAndSettle();

    await open(tester, 'Search');
    await tester.enterText(find.byType(TextField), 'far');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.textContaining('out of reach'), findsWidgets);
    await tapText(tester, 'Far Film');
    expect(find.text('Seen from far away.'), findsOneWidget);
    await tapText(tester, 'Add');
    await tapText(tester, 'Add when connected');
  }

  Future<void> comeHome(WidgetTester tester) async {
    servers.down.clear();
    network!.success(null);
    await tester.pumpAndSettle();
  }

  Iterable<Object?> posts() => [
    for (final r in servers.requests)
      if (r.method == 'POST') jsonDecode(r.body),
  ];

  testWidgets('a title queued while away is added once back', (tester) async {
    await queueWhileAway(tester);
    expect(find.text('Waiting to add'), findsOneWidget);
    expect(find.text('Cancel add'), findsOneWidget);
    expect(posts(), isEmpty);
    expect((device.watching, device.asked), (true, 1));

    // It is kept across a restart, still away.
    await tester.pumpWidget(const SizedBox());
    await start(tester);
    expect(find.text('Waiting to be added'), findsOneWidget);

    await comeHome(tester);

    expect(posts(), [containsPair('rootFolderPath', '/tv/Cartoon')]);
    expect(posts().single, containsPair('tmdbId', 61));
    expect(find.text('Waiting to be added'), findsNothing);
    expect(find.text('Added Far Film'), findsOneWidget);
    expect(device.watching, false);
  });

  testWidgets('a queued title someone else added is not added twice', (
    tester,
  ) async {
    await queueWhileAway(tester);
    servers.movies.add({'id': 8, 'tmdbId': 61, 'title': 'Far Film'});

    await comeHome(tester);

    expect(posts(), isEmpty);
    expect(queued.files.keys.where((k) => k.startsWith('add-')), isEmpty);
  });

  testWidgets('a refused queued title says why and can be retried', (
    tester,
  ) async {
    await queueWhileAway(tester);
    servers.addError = [
      {'errorMessage': 'Root folder is not writable'},
    ];
    await comeHome(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open(tester, 'Home');
    expect(find.text('Radarr: Root folder is not writable'), findsOneWidget);

    servers.addError = null;
    await tapText(tester, 'Retry');

    expect(posts(), hasLength(2));
    expect(find.text('Waiting to be added'), findsNothing);
  });

  testWidgets('a queued title can be dropped', (tester) async {
    await queueWhileAway(tester);
    await tapText(tester, 'Cancel add');
    await comeHome(tester);

    expect(posts(), isEmpty);
    expect(find.text('Add'), findsOneWidget);
  });

  testWidgets('the new screens fit large text', (tester) async {
    configure(jellyfin);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    servers
      ..queue = [download(problem: 'No video files were found in the folder')]
      ..shows.add({
        'id': 3,
        'tvdbId': 9,
        'title': 'A Show With A Very Long Name Indeed',
        'status': 'continuing',
        'seasons': [
          {'seasonNumber': 1, 'monitored': false},
        ],
        'statistics': {'sizeOnDisk': 1 << 40},
      })
      ..collections = [
        {
          'tmdbId': 1,
          'title': 'A Collection With A Very Long Name Indeed',
          'movies': [
            {'tmdbId': 50, 'title': 'Owned Film'},
            {'tmdbId': 52, 'title': 'Missing Sequel'},
          ],
        },
      ];
    await start(tester);

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tapText(tester, 'Activity');
    await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
    await tester.pumpAndSettle();
    await back();
    await tapText(tester, 'History');
    await back();
    await open(tester, 'Library');
    await tapText(tester, 'Collections');
    await back();
    await tapText(tester, 'Free up space');
    await tapText(tester, 'Everything');
    await back();
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    await tapText(tester, 'Owned Film');
    await back();
  });
}
