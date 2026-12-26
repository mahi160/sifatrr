import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:trakrr/screens/details.dart';

import 'fakes.dart';

void main() {
  late FakeServers servers;
  late MemoryStore store;
  late MemoryQueueStore queued;
  late FakeDevice device;
  MockStreamHandlerEventSink? network;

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
    await tapText(tester, 'Remove and blocklist');
    expect(servers.requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tapText(tester, 'Cancel');
    expect(servers.requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tapText(tester, 'Owned Film');
    await tapText(tester, 'Remove and blocklist');
    await tapText(tester, 'Remove download');

    final sent = servers.only('DELETE');
    expect(sent.url.path, '/api/v3/queue/bulk');
    expect(sent.url.queryParameters['blocklist'], 'true');
    expect(jsonDecode(sent.body), {
      'ids': [77],
    });
  });

  testWidgets('removing alone does not blocklist', (tester) async {
    servers.queue = [download()];
    await start(tester);
    await tapText(tester, 'Activity');
    await tapText(tester, 'Owned Film');
    await tapText(tester, 'Remove');
    await tapText(tester, 'Remove download');

    expect(servers.only('DELETE').url.queryParameters['blocklist'], 'false');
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

  testWidgets('what stops being watched is not deleted', (tester) async {
    configure(jellyfin);
    servers.movies.first['sizeOnDisk'] = 1610612736;
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Free up space');
    await tap(tester, find.byType(Checkbox));
    await tapText(tester, 'Delete 1 • 1.5 GB');

    // Unmarked on another device while the question is open.
    servers.filmPlayed = false;
    await tapText(tester, 'Delete files');

    expect(servers.requests.where((r) => r.method == 'DELETE'), isEmpty);
    expect(find.textContaining('No longer marked watched'), findsOneWidget);
    await tapText(tester, 'OK');
    expect(find.text('Select what to delete'), findsOneWidget);
  });

  testWidgets('a half done cleanup says what was changed', (tester) async {
    configure(jellyfin);
    servers
      ..deleteFails = true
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
        {'id': 31, 'seasonNumber': 1, 'episodeNumber': 1, 'episodeFileId': 91},
      ]
      ..watchedEpisodes = {1};
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Free up space');
    await tap(tester, find.byType(Checkbox));
    await tapText(tester, 'Review 1 to delete');
    expect(find.textContaining('size unknown'), findsOneWidget);
    await tapText(tester, 'Delete files');

    expect(find.textContaining('no longer monitored'), findsOneWidget);
    expect(find.textContaining('Disk is read only'), findsOneWidget);
  });

  testWidgets('nothing beyond what was confirmed is deleted', (tester) async {
    configure(jellyfin);
    Map<String, Object> episode(int number, int file) => {
      'id': 30 + number,
      'seasonNumber': 1,
      'episodeNumber': number,
      'episodeFileId': file,
    };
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
      // One file holds episodes 2 and 3, and only 2 is watched.
      ..episodeFiles = [episode(1, 91), episode(2, 92), episode(3, 92)]
      ..watchedEpisodes = {1, 2};
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Free up space');
    await tap(tester, find.byType(Checkbox));
    await tapText(tester, 'Review 1 to delete');
    expect(find.textContaining('1 file of watched'), findsOneWidget);

    servers.watchedEpisodes = {1, 2, 3}; // More would go now.
    await tapText(tester, 'Delete files');
    expect(find.textContaining('has changed'), findsOneWidget);
    await tapText(tester, 'OK');

    await tapText(tester, 'Review 1 to delete');
    servers.down.add('8096'); // Watched can no longer be checked.
    await tapText(tester, 'Delete files');

    expect(servers.requests.where((r) => r.method != 'GET'), isEmpty);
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
            'episodeFile': {'size': (i == 1 ? 400 : 600) << 20},
          },
      ]
      // The second has not reached Jellyfin as watched.
      ..watchedEpisodes = {1};
    await start(tester);
    await open(tester, 'Library');
    await tapText(tester, 'Free up space');
    await tap(tester, find.byType(Checkbox));
    await tapText(tester, 'Review 1 to delete');
    // Only what is watched goes, so only that is counted.
    expect(find.text('Delete 400 MB of files?'), findsOneWidget);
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

    Finder count(String label, int value) =>
        find.bySemanticsLabel('$label: $value');
    expect(count('Movies', 1), findsOneWidget);
    expect(count('Episodes', 1), findsOneWidget);
    expect(count('Hours', 2), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    await tapText(tester, 'All time');
    expect(count('Movies', 2), findsOneWidget);
    expect(count('Hours', 3), findsOneWidget);
  });

  testWidgets('the widget is given the coming releases', (tester) async {
    await start(tester);

    final saved = jsonDecode(device.releases) as Map;
    expect(saved['partial'], false);
    expect(saved['synced'], startsWith('2026-03-10'));
    expect((saved['releases'] as List).first, {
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

  testWidgets('a title saved by 0.3.0 waits to be told where', (tester) async {
    queued.files['add-movie-61'] = jsonEncode({
      'movie': true,
      'tmdbId': 61,
      'title': 'Far Film',
      'profile': 4,
      'folder': '/tv/Web',
      'monitor': 'all',
      'search': true,
    });
    await start(tester);
    expect(posts(), isEmpty);

    await tapText(tester, 'Send here');

    expect(posts(), [containsPair('rootFolderPath', '/tv/Web')]);
    expect(find.text('Waiting to be added'), findsNothing);
  });

  testWidgets('a queued title can be dropped', (tester) async {
    await queueWhileAway(tester);
    await tapText(tester, 'Cancel add');
    await comeHome(tester);

    expect(posts(), isEmpty);
    expect(find.text('Add'), findsOneWidget);
  });

  Map<String, Object?> saved({String title = 'Far Film', String? error}) => {
    'movie': true,
    'tmdbId': title == 'Far Film' ? 61 : 62,
    'title': title,
    'profile': 4,
    'folder': '/tv/Web',
    'monitor': 'all',
    'search': true,
    'at': 'http://home:7878',
    'error': ?error,
  };

  testWidgets('what is waiting shows though no server answers', (tester) async {
    queued.files['add-movie-61'] = jsonEncode(saved());
    queued.files['add-movie-62'] = jsonEncode(
      saved(title: 'Refused Film', error: 'No room'),
    );
    servers.down.add('home');
    await start(tester);

    expect(find.text('Waiting to be added'), findsOneWidget);
    expect(find.byTooltip('Remove Far Film'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await comeHome(tester);
    expect(find.text('Waiting to be added'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('one send is reported once', (tester) async {
    queued.files['add-movie-61'] = jsonEncode(saved());
    servers.stalls['POST movie'] = Completer();
    await startApp(
      tester,
      servers: servers,
      store: store,
      queued: queued,
      device: device,
      network: (events) => network = events,
    );
    network!.success(null);
    await tester.pump();
    // Queued while the first is still being sent.
    queued.files['add-movie-62'] = jsonEncode(saved(title: 'Other Film'));
    network!.success(null);
    await tester.pump();
    servers.stalls['POST movie']!.complete();
    await tester.pumpAndSettle();

    expect(find.text('Added Far Film'), findsOneWidget);
    // The follow-up round took up the new one.
    expect(
      servers.requests.where((r) => r.url.query.contains('tmdb%3A62')),
      isNotEmpty,
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(find.text('Added Far Film'), findsNothing);
  });

  testWidgets('what others dealt with is fetched again', (tester) async {
    await start(tester);
    await open(tester, 'Library');
    expect(find.text('Far Film'), findsNothing);

    // Added from elsewhere, so there is nothing left to send or to announce.
    servers.movies.add({'id': 8, 'tmdbId': 61, 'title': 'Far Film'});
    queued.files['add-movie-61'] = jsonEncode(saved());
    network!.success(null);
    await tester.pumpAndSettle();
    expect(find.text('Far Film'), findsOneWidget);
    expect(find.text('Added Far Film'), findsNothing);

    // Added and cleared by the background task.
    queued.files['add-movie-62'] = jsonEncode(
      saved(title: 'Other Film', error: 'No room'),
    );
    network!.success(null);
    await tester.pumpAndSettle();
    servers.movies.add({'id': 9, 'tmdbId': 62, 'title': 'Other Film'});
    queued.files.clear();
    network!.success(null);
    await tester.pumpAndSettle();
    expect(find.text('Other Film'), findsOneWidget);
  });

  testWidgets('a waiting show with a TVDB id opens without TMDB', (
    tester,
  ) async {
    queued.files['add-show-42'] = jsonEncode({
      ...saved(title: 'Hot Show', error: 'No room'),
      'movie': false,
      'tmdbId': 0,
      'tvdbId': 42,
      'at': 'http://home:8989',
    });
    await start(tester);
    await tester.tap(find.text('Hot Show').first);
    await tester.pumpAndSettle();

    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(
      servers.requests.where((r) => r.url.host == 'api.themoviedb.org'),
      isEmpty,
    );
  });

  testWidgets('waiting titles keep a job through failures and restarts', (
    tester,
  ) async {
    queued.files['add-movie-61'] = jsonEncode(saved());
    servers.down.add('home');
    device
      ..failWatch = true
      ..denyNotify = true;
    await start(tester);
    expect(device.watching, isFalse);

    device.failWatch = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect((device.watching, device.asked), (true, 1));

    // A new process finds the job gone.
    device.watching = false;
    await tester.pumpWidget(const SizedBox());
    await start(tester);
    expect(device.watching, isTrue);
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
