import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trakrr/api.dart';
import 'package:trakrr/images.dart';
import 'package:trakrr/main.dart';
import 'package:trakrr/screens/details.dart';
import 'package:trakrr/store.dart';
import 'package:trakrr/updater.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

class MemoryStore implements Store {
  final files = <String, Saved>{};

  @override
  String path(String folder, String key) => '$folder/$key';

  @override
  Future<Saved?> read(String folder, String key) async =>
      files[path(folder, key)];

  @override
  Future<void> write(String folder, String key, List<int> bytes) async =>
      files[path(folder, key)] = (
        bytes: Uint8List.fromList(bytes),
        at: DateTime.now(),
      );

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

  /// Holds back every change until completed.
  Completer<void>? stall;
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
      '/System/Info/Public' => json({'ProductName': 'Jellyfin Server'}),
      '/QuickConnect/Enabled' => json(true),
      '/QuickConnect/Initiate' => json({'Secret': 'shh', 'Code': '123456'}),
      '/QuickConnect/Connect' => json({'Authenticated': approved}),
      '/Users/AuthenticateWithQuickConnect' ||
      '/Users/AuthenticateByName' => json(session),
      '/Items' => json({
        'Items': [film],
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
                  'name': 'app.apk',
                  'size': ?apkSize,
                  'browser_download_url': 'https://github.test/app.apk',
                },
              ],
            });
    }
    if (url.host == 'github.test') return http.Response('apk', 200);
    if (url.host == 'api.themoviedb.org') {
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
    if (url.port == 8096) return _jellyfin(request);
    if (url.path == '/ping') return json({'status': 'OK'});
    if (request.method != 'GET' && stall != null) await stall!.future;
    final path = url.path.replaceFirst('/api/v3/', '');
    final sonarr = url.port == 8989;
    if (request.method == 'POST' && path != 'command') {
      if (addError != null) return json(addError!, 400);
      final added = {
        ...jsonDecode(request.body) as Map<String, dynamic>,
        'id': 9,
      };
      (sonarr ? shows : movies).add(added);
      return json(added, 201);
    }
    if (request.method == 'DELETE') {
      movies.clear();
      return http.Response('', 200);
    }
    if (request.method != 'GET') return json(<String, Object>{});
    return switch (path) {
      'system/status' => json({'appName': sonarr ? 'Sonarr' : 'Radarr'}),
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
      'movie/lookup' => json([
        {'title': 'Hot Film', 'tmdbId': 60, 'year': 2025},
      ]),
      'importlist/movie' => json([
        {'title': 'Hot Film', 'tmdbId': 60, 'isTrending': true},
      ]),
      'qualityprofile' => json([
        {'id': 4, 'name': 'HD-1080p'},
      ]),
      'rootfolder' => json([
        {'path': '/tv/Cartoon'},
        {'path': '/tv/Web'},
      ]),
      _ when path.startsWith('series/') => json(shows.first),
      _ => json(<Object>[]),
    };
  });
}

void main() {
  late FakeServers servers;
  late MemoryStore store;
  // Stands in for Android reporting a network coming or going.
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

  setUp(() {
    servers = FakeServers();
    store = MemoryStore();
    configure();
  });

  /// A phone with a three-button navigation bar 48dp tall.
  Future<void> start(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('trakrr/network'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          network = events;
        },
      ),
    );
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.padding = const FakeViewPadding(bottom: 144);
    tester.view.viewPadding = const FakeViewPadding(bottom: 144);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TrakrrApp(
        key: UniqueKey(),
        client: servers.client,
        store: store,
        version: '1.1.0',
        now: () => DateTime(2026, 3, 10, 9),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String tab) async {
    await tester.tap(find.byTooltip(tab));
    await tester.pumpAndSettle();
  }

  /// Types a term and waits out the typing pause; no enter key.
  Future<void> search(WidgetTester tester) async {
    await open(tester, 'Search');
    await tester.enterText(find.byType(TextField), 'hot');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).first);
    await tester.pumpAndSettle();
  }

  testWidgets('first launch walks through each service', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await start(tester);
    expect(find.text('Welcome to Trakrr'), findsOneWidget);
    await tapText(tester, 'Get started');

    Future<void> enter(String label, String value) =>
        tester.enterText(find.widgetWithText(TextField, label), value);

    // A server that cannot be reached keeps you on its step.
    await enter('Sonarr address', 'nowhere:8989');
    await enter('Sonarr API key', 's-key');
    servers.down.add('nowhere');
    await tapText(tester, 'Connect');
    expect(find.textContaining('Cannot reach Sonarr'), findsOneWidget);

    await enter('Sonarr address', 'home:8989');
    await tapText(tester, 'Connect');
    expect(find.text('Connect Radarr'), findsOneWidget);
    await tapText(tester, 'Skip');

    await enter('Jellyfin address', 'home:8096');
    await tester.tap(find.text('Sign in with Quick Connect'));
    // A spinner runs while waiting, so the screen never settles.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('123456'), findsOneWidget);
    servers.approved = true;
    await tester.pump(const Duration(seconds: 3));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Add TMDB'), findsOneWidget);
    await tapText(tester, 'Skip');
    expect(find.text('You are set'), findsOneWidget);
    await tapText(tester, 'Open Trakrr');

    expect(find.text('Continue watching'), findsOneWidget);
    const storage = FlutterSecureStorage();
    expect(await storage.read(key: 'sonarrUrl'), 'home:8989');
    expect(await storage.read(key: 'radarrUrl'), '');
    expect(await storage.read(key: 'jellyfinToken'), 'j-token');
  });

  testWidgets('a password signs in to Jellyfin and is not kept', (
    tester,
  ) async {
    await start(tester);
    await open(tester, 'Settings');
    final address = find.widgetWithText(TextField, 'Jellyfin address');
    await tester.ensureVisible(address);
    await tester.enterText(address, 'home:8096');
    Future<void> press(String text) async {
      await tester.ensureVisible(find.text(text));
      await tapText(tester, text);
    }

    await press('Use a password instead');
    await tester.enterText(find.widgetWithText(TextField, 'Username'), 'sifat');
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'hunter2',
    );
    await press('Sign in');

    final sent = servers.requests.singleWhere(
      (r) => r.url.path == '/Users/AuthenticateByName',
    );
    expect(jsonDecode(sent.body), {'Username': 'sifat', 'Pw': 'hunter2'});
    final saved = await const FlutterSecureStorage().readAll();
    expect(saved['jellyfinToken'], 'j-token');
    expect(saved.values, isNot(contains('hunter2')));
  });

  const signedIn = {
    'jellyfinUrl': 'home:8096',
    'jellyfinToken': 'j-token',
    'jellyfinUserId': 'u1',
    'jellyfinUser': 'sifat',
  };

  testWidgets('home shows what is playing and what to watch', (tester) async {
    configure(signedIn);
    await start(tester);

    expect(find.text('Now playing'), findsOneWidget);
    expect(find.text('sifat on TV'), findsOneWidget);
    expect(find.text('S1 • E3 - On Screen'), findsOneWidget);
    expect(find.text('Continue watching'), findsOneWidget);
    expect(find.text('S1 • E1 - Half Done'), findsOneWidget);
    expect(find.text('Next up'), findsOneWidget);
    // Idle sessions are not listed.
    expect(find.textContaining('Laptop'), findsNothing);
    expect(
      servers.requests
          .firstWhere((r) => r.url.path == '/Items')
          .headers['Authorization'],
      contains('Token="j-token"'),
    );
  });

  testWidgets('watched titles are marked and can be unmarked', (tester) async {
    configure(signedIn);
    await start(tester);
    await open(tester, 'Library');
    expect(find.bySemanticsLabel(RegExp('Watched')), findsOneWidget);

    await tapText(tester, 'Unseen');
    expect(find.text('Owned Film'), findsNothing);
    await tapText(tester, 'All');
    await tester.tap(find.text('Owned Film'));
    await tester.pumpAndSettle();
    expect(find.text('Watched'), findsOneWidget);

    await tester.tap(find.byTooltip('Mark as unwatched'));
    await tester.pumpAndSettle();

    expect(servers.only('DELETE').url.path, '/UserPlayedItems/film');
    expect(find.text('Not watched'), findsOneWidget);
  });

  testWidgets('home shows releases by day and the library', (tester) async {
    await start(tester);

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('S2 • E3 - Pilot Light'), findsOneWidget);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Digital release'), findsOneWidget);
    // Its cinema date is outside the range.
    expect(find.text('In cinemas'), findsNothing);
    expect(find.text('Recently added'), findsOneWidget);
    expect(find.text('Owned Film'), findsOneWidget);
  });

  testWidgets('one server down still shows the other', (tester) async {
    servers.down.add('7878');
    await start(tester);

    expect(find.text('Some Show'), findsWidgets);
    expect(find.textContaining('Cannot reach Radarr'), findsOneWidget);
  });

  testWidgets('falls back to the Tailscale address', (tester) async {
    configure({'sonarrAltUrl': 'tail:8989', 'radarrAltUrl': 'tail:7878'});
    servers.down.add('home');
    await start(tester);

    expect(find.text('Some Show'), findsWidgets);
    expect(find.textContaining('Cannot reach'), findsNothing);
  });

  testWidgets('search finds shows and movies as you type', (tester) async {
    await start(tester);
    await search(tester);

    expect(find.text('Hot Show'), findsOneWidget);
    expect(find.text('Hot Film'), findsOneWidget);
  });

  testWidgets('a library title offers no Add button', (tester) async {
    await start(tester);
    await tapText(tester, 'Owned Film');

    expect(find.text('IN LIBRARY'), findsOneWidget);
    expect(find.text('DOWNLOADED'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
  });

  testWidgets('adds a show, clear of the system bar', (tester) async {
    await start(tester);
    await search(tester);
    await tapText(tester, 'Hot Show');

    // The usable screen ends where the navigation bar begins.
    const usable = 2600 / 3 - 48;
    expect(tester.getRect(find.text('Add')).bottom, lessThan(usable));
    await tapText(tester, 'Add');
    expect(tester.getRect(find.text('Add to Sonarr')).bottom, lessThan(usable));
    await tapText(tester, 'Add to Sonarr');

    expect(find.text('Added Hot Show'), findsOneWidget);
    expect(servers.post.url.path, '/api/v3/series');
    expect(servers.post.headers['X-Api-Key'], 's-key');
    final body = jsonDecode(servers.post.body) as Map;
    expect(body, containsPair('tvdbId', 42));
    expect(body, containsPair('qualityProfileId', 4));
    expect(body, containsPair('rootFolderPath', '/tv/Cartoon'));
    expect(body['addOptions'], {
      'monitor': 'all',
      'searchForMissingEpisodes': true,
    });
  });

  testWidgets('adds to the folder used last time', (tester) async {
    configure({'SonarrFolder': '/tv/Web', 'SonarrProfile': '999'});
    await start(tester);
    await search(tester);
    await tapText(tester, 'Hot Show');
    await tapText(tester, 'Add');
    await tapText(tester, 'Add to Sonarr');

    final body = jsonDecode(servers.post.body) as Map;
    expect(body, containsPair('rootFolderPath', '/tv/Web'));
    // The remembered profile no longer exists.
    expect(body, containsPair('qualityProfileId', 4));
  });

  testWidgets('shows why adding failed and allows retry', (tester) async {
    servers.addError = [
      {'errorMessage': 'This movie has already been added'},
    ];
    await start(tester);
    await search(tester);
    await tapText(tester, 'Hot Film');
    await tapText(tester, 'Add');
    await tapText(tester, 'Add to Radarr');

    expect(
      find.text('Radarr: This movie has already been added'),
      findsOneWidget,
    );
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add to Radarr'),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('discover has movies to add without a TMDB key', (tester) async {
    await start(tester);
    await open(tester, 'Discover');

    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('Show lists need a TMDB key'), findsOneWidget);
    await tapText(tester, 'Hot Film');
    expect(find.text('Add'), findsOneWidget);
  });

  testWidgets('adds a trending show found through TMDB', (tester) async {
    configure({'tmdbKey': 'abc'});
    await start(tester);
    await open(tester, 'Discover');
    await tapText(tester, 'Hot Show');
    await tapText(tester, 'Add');
    await tapText(tester, 'Add to Sonarr');

    expect(
      servers.requests.map((r) => r.url.queryParameters['term']),
      contains('tvdb:42'),
    );
    expect(jsonDecode(servers.post.body), containsPair('tvdbId', 42));
  });

  testWidgets('starts from saved data when the servers are off', (
    tester,
  ) async {
    await start(tester);
    servers.down.add('home');
    // Old enough that everything is fetched again, and fails.
    for (final MapEntry(:key, :value) in store.files.entries.toList()) {
      store.files[key] = (
        bytes: value.bytes,
        at: value.at.subtract(const Duration(days: 2)),
      );
    }
    await start(tester);

    expect(find.textContaining('Cannot reach'), findsWidgets);
    expect(find.text('Owned Film'), findsOneWidget);
    expect(find.text('Some Show'), findsWidgets);
  });

  testWidgets('details show the file, cast and where to watch', (tester) async {
    configure({'tmdbKey': 'abc'});
    await start(tester);
    await tapText(tester, 'Owned Film');

    expect(find.text('Bluray-1080p'), findsOneWidget);
    expect(find.text('1.5 GB'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('More like this'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(DetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Ada Actor'), findsOneWidget);
    expect(find.text('Stream'), findsOneWidget);
  });

  testWidgets('searches, unmonitors and shows downloads', (tester) async {
    servers.queue = [
      {
        'id': 1,
        'title': 'Owned.Film.2020',
        'size': 100,
        'sizeleft': 25,
        'status': 'downloading',
      },
    ];
    await start(tester);
    await tapText(tester, 'Owned Film');

    expect(find.textContaining('Downloading • 75%'), findsOneWidget);
    await tapText(tester, 'Search');
    expect(jsonDecode(servers.post.body), {
      'name': 'MoviesSearch',
      'movieIds': [5],
    });
    await tester.tap(find.byTooltip('Stop monitoring'));
    await tester.pumpAndSettle();
    expect(servers.only('PUT').url.path, '/api/v3/movie/editor');
    expect(jsonDecode(servers.only('PUT').body), {
      'movieIds': [5],
      'monitored': false,
    });
  });

  testWidgets('delete keeps files unless asked', (tester) async {
    await start(tester);
    await tapText(tester, 'Owned Film');
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tapText(tester, 'Delete');
    expect(find.text('The files are kept.'), findsOneWidget);
    expect(servers.requests.where((r) => r.method == 'DELETE'), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    final request = servers.only('DELETE');
    expect(request.url.path, '/api/v3/movie/5');
    expect(request.url.queryParameters['deleteFiles'], 'false');
    // Back on Home, without the movie.
    expect(find.text('Recently added'), findsNothing);
  });

  testWidgets('a show lists its episodes and searches one', (tester) async {
    servers.shows.add({
      'id': 3,
      'tvdbId': 42,
      'title': 'My Show',
      'monitored': true,
      'seasons': [
        {
          'seasonNumber': 1,
          'monitored': true,
          'statistics': {'episodeFileCount': 0, 'episodeCount': 1},
        },
      ],
      'statistics': {'episodeFileCount': 0, 'episodeCount': 1},
    });
    await start(tester);
    await tapText(tester, 'My Show');
    await tester.scrollUntilVisible(
      find.text('Season 1'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(DetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapText(tester, 'Season 1');
    await tester.scrollUntilVisible(
      find.text('1. First One'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(DetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    expect(find.text('Missing'), findsWidgets);
    await tester.tap(find.byTooltip('Search 1. First One'));
    await tester.pumpAndSettle();
    expect(jsonDecode(servers.post.body), {
      'name': 'EpisodeSearch',
      'episodeIds': [31],
    });
  });

  testWidgets('offers a newer release only', (tester) async {
    servers.release = '1.1.0';
    await start(tester);
    expect(find.textContaining('is available'), findsNothing);

    servers.release = '1.2.0';
    await start(tester);
    expect(find.text('Version 1.2.0 is available'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
  });

  testWidgets('downloads an update once, then opens the installer', (
    tester,
  ) async {
    final installs = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      Updater.channel,
      (call) async {
        installs.add(call.arguments);
        return null;
      },
    );
    servers.release = '1.2.0';
    await start(tester);
    Future<void> update() async {
      await tester.tap(find.text('Update'));
      // Stream completion needs a turn of the real event loop.
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
      }
    }

    await update();
    // Tapped again, as after allowing installs in Android's settings.
    await update();

    expect(installs, ['updates/trakrr-1.2.0.apk', 'updates/trakrr-1.2.0.apk']);
    expect(
      servers.requests.where((r) => r.url.host == 'github.test'),
      hasLength(1),
    );
  });

  Map<String, Object> myShow() => {
    'id': 3,
    'tvdbId': 42,
    'title': 'My Show',
    'monitored': true,
    'seasons': [
      for (final number in [1, 2])
        {
          'seasonNumber': number,
          'monitored': true,
          'statistics': {'episodeFileCount': 0, 'episodeCount': 1},
        },
    ],
    'statistics': {'episodeFileCount': 0, 'episodeCount': 2},
  };

  testWidgets('API keys go only to something that answers as the server', (
    tester,
  ) async {
    configure({'sonarrAltUrl': 'tail:8989', 'radarrAltUrl': 'tail:7878'});
    servers.impostors.add('home');
    await start(tester);

    expect(find.text('Some Show'), findsWidgets);
    for (final request in servers.requests) {
      if (request.url.host != 'home') continue;
      expect(request.headers, isNot(contains('X-Api-Key')));
    }
  });

  testWidgets('a changed server does not show the old one\'s library', (
    tester,
  ) async {
    await start(tester);
    configure({'radarrUrl': 'other:7878'});
    servers.down.add('other');
    await start(tester);

    expect(find.text('Owned Film'), findsNothing);
  });

  testWidgets('a trending show does not hang without Sonarr', (tester) async {
    configure({'sonarrUrl': '', 'sonarrKey': '', 'tmdbKey': 'abc'});
    await start(tester);
    await open(tester, 'Discover');

    // Nothing to open it with, so it is not offered; films still open.
    expect(find.text('Hot Show'), findsNothing);
    await tapText(tester, 'Hot Film');
    expect(find.text('Add'), findsOneWidget);
  });

  testWidgets('setup works with only a Tailscale address', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await start(tester);
    await tapText(tester, 'Get started');
    await tester.enterText(
      find.widgetWithText(TextField, 'Sonarr Tailscale address (optional)'),
      'tail:8989',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Sonarr API key'),
      's-key',
    );
    await tapText(tester, 'Connect');
    await tapText(tester, 'Skip');
    await tapText(tester, 'Skip');
    await tapText(tester, 'Skip');

    expect(find.text('You are set'), findsOneWidget);
  });

  testWidgets('season changes wait for each other', (tester) async {
    servers.shows.add(myShow());
    await start(tester);
    await tapText(tester, 'My Show');
    await tester.ensureVisible(find.byTooltip('Unmonitor Season 2'));
    servers.stall = Completer<void>();
    await tester.tap(find.byTooltip('Unmonitor Season 1'));
    await tester.pump();
    await tester.tap(find.byTooltip('Unmonitor Season 2'));
    servers.stall!.complete();
    await tester.pumpAndSettle();

    // The second would have been built from the show before the first.
    expect(servers.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  testWidgets('a sheet closed while adding cannot add twice', (tester) async {
    await start(tester);
    await search(tester);
    await tapText(tester, 'Hot Show');
    await tapText(tester, 'Add');
    servers.stall = Completer<void>();
    await tester.tap(find.text('Add to Sonarr'));
    await tester.pump();
    await tester.tapAt(const Offset(20, 40)); // Outside the sheet.
    await tester.pump(const Duration(seconds: 1));

    final add = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add'),
    );
    expect(add.onPressed, isNull);
    servers.stall!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Added Hot Show'), findsOneWidget);
  });

  testWidgets('leaving during a delete stays on the page behind', (
    tester,
  ) async {
    await start(tester);
    await tapText(tester, 'Owned Film');
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tapText(tester, 'Delete');
    servers.stall = Completer<void>();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(BackButton));
    await tester.pump(const Duration(seconds: 1));
    servers.stall!.complete();
    await tester.pumpAndSettle();

    expect(find.byTooltip('Library'), findsOneWidget);
    expect(find.text('Removed Owned Film'), findsOneWidget);
  });

  testWidgets('a failed search can be tried again', (tester) async {
    await start(tester);
    servers.down.addAll(['8989', '7878']);
    await search(tester);
    expect(find.text('No matches.'), findsNothing);

    servers.down.clear();
    await tapText(tester, 'Try again');
    expect(find.text('Hot Show'), findsOneWidget);
  });

  testWidgets('nothing overflows with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    configure({...signedIn, 'tmdbKey': 'abc'});
    servers.shows.add(myShow());
    // An overflow is thrown as a test failure.
    await start(tester);
    for (final tab in ['Discover', 'Library', 'Search', 'Settings', 'Home']) {
      await open(tester, tab);
    }
    await open(tester, 'Library');
    for (final title in ['Owned Film', 'My Show']) {
      await tester.tap(find.text(title).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a damaged download is fetched again', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      Updater.channel,
      (call) async => null,
    );
    servers
      ..release = '1.2.0'
      ..apkSize = 3;
    await store.write('updates', 'trakrr-1.2.0.apk', [1]);
    await start(tester);
    await tester.tap(find.text('Update'));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    expect(store.files['updates/trakrr-1.2.0.apk']!.bytes, hasLength(3));
  });

  test('a test of the wrong app says so', () async {
    ArrClient sonarr(String address) => ArrClient(
      name: 'Sonarr',
      urls: [address],
      apiKey: 'k',
      client: servers.client,
    );
    await sonarr('home:8989').test();
    await expectLater(
      sonarr('home:7878').test(),
      throwsA(isA<WrongServerException>()),
    );
  });

  test('a page is not kept as a poster', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final image = CachedImage(
      'http://img/poster.jpg',
      store,
      MockClient((_) async => http.Response('<html>Sign in</html>', 200)),
    );
    final failed = Completer<Object>();
    image
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener((_, _) {}, onError: (e, _) => failed.complete(e)),
        );
    await failed.future;

    expect(store.files, isEmpty);
  });

  test('files are saved whole and the oldest trimmed', () async {
    final root = await Directory.systemTemp.createTemp('trakrr');
    addTearDown(() => root.delete(recursive: true));
    final files = FileStore(root);
    await files.write('data', 'old', [1, 2, 3]);
    await files.write('data', 'new', [4, 5, 6]);
    await File(files.path('data', 'old')).setLastModified(DateTime(2020));

    expect((await files.read('data', 'new'))!.bytes, [4, 5, 6]);
    expect(await files.read('data', 'none'), isNull);
    expect(files.path('updates', 'a.apk'), endsWith('.apk'));
    await files.trim('data', 4);
    expect(await files.read('data', 'old'), isNull);
    expect(await files.read('data', 'new'), isNotNull);
    await files.clear('data');
    expect(await files.read('data', 'new'), isNull);
  });

  testWidgets('a change of network moves to the address that works', (
    tester,
  ) async {
    configure({'sonarrAltUrl': 'tail:8989', 'radarrAltUrl': 'tail:7878'});
    servers.down.add('tail');
    await start(tester);
    await tapText(tester, 'Owned Film');

    // The phone leaves home.
    servers.down
      ..clear()
      ..add('home');
    network!.success(null);
    await tester.pumpAndSettle();
    // A change is never retried, so it must go to the right place first.
    await tapText(tester, 'Search');

    expect(servers.post.url.host, 'tail');
    expect(find.text('Radarr is searching'), findsOneWidget);
  });

  testWidgets('a change of network reloads what had failed', (tester) async {
    servers.down.add('home');
    await start(tester);
    expect(find.textContaining('Cannot reach'), findsWidgets);

    servers.down.clear();
    network!.success(null);
    await tester.pumpAndSettle();

    expect(find.textContaining('Cannot reach'), findsNothing);
    expect(find.text('Owned Film'), findsOneWidget);
  });

  testWidgets('the Tailscale address is used when both answer', (tester) async {
    configure({
      'sonarrAltUrl': '100.64.0.1:8989',
      'radarrAltUrl': '100.64.0.1:7878',
    });
    await start(tester);
    await tapText(tester, 'Owned Film');
    await tapText(tester, 'Search');

    expect(servers.post.url.host, '100.64.0.1');
    for (final request in servers.requests) {
      if (request.url.host != 'home') continue;
      expect(request.headers, isNot(contains('X-Api-Key')));
    }
  });

  test('what counts as encrypted', () {
    for (final url in [
      'https://media.example',
      'http://pc.tail1.ts.net:7878',
      'http://100.64.0.1:7878',
      'http://100.127.255.1',
      'http://[fd7a:115c:a1e0::1]:8096',
    ]) {
      expect(isEncrypted(url), isTrue, reason: url);
    }
    for (final url in [
      'http://192.168.1.10:7878',
      'http://100.128.0.1',
      'http://100.example.com',
      'http://media.local',
    ]) {
      expect(isEncrypted(url), isFalse, reason: url);
    }
  });

  testWidgets('a long season builds only the episodes in view', (tester) async {
    servers.shows.add(myShow());
    servers.episodes = 600;
    await start(tester);
    await tapText(tester, 'My Show');
    final page = find
        .descendant(
          of: find.byType(DetailsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Season 1'),
      200,
      scrollable: page,
    );
    await tapText(tester, 'Season 1');

    final rows = find.textContaining(
      RegExp(r'^\d+\. (First One|Part)'),
      skipOffstage: false,
    );
    expect(rows.evaluate().length, inExclusiveRange(0, 40));
    // The last one is reachable, and the season is still open on the way back.
    await tester.scrollUntilVisible(
      find.text('600. Part 600'),
      2000,
      scrollable: page,
      maxScrolls: 100,
    );
    expect(find.text('600. Part 600'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('1. First One'),
      -2000,
      scrollable: page,
      maxScrolls: 100,
    );
  });
}
