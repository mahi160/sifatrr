import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sifatrr/main.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

/// Fake Sonarr (port 8989), Radarr (port 7878) and TMDB.
class FakeServers {
  final requests = <http.Request>[];
  final down = <String>{};
  Object? addError;

  late final client = MockClient((request) async {
    requests.add(request);
    final url = request.url;
    if (down.contains(url.host) || down.contains('${url.port}')) {
      throw http.ClientException('unreachable');
    }
    if (url.host == 'api.themoviedb.org') {
      if (url.path.endsWith('/external_ids')) return json({'tvdb_id': 42});
      return json({
        'results': [
          {'id': 7, 'name': 'Hot Show', 'poster_path': null},
        ],
      });
    }
    final path = url.path.replaceFirst('/api/v3/', '');
    final sonarr = url.port == 8989;
    if (request.method == 'POST') {
      return addError == null ? json({'id': 1}, 201) : json(addError!, 400);
    }
    return switch (path) {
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
      'series/lookup' => json([
        {'title': 'Hot Show', 'tvdbId': 42, 'year': 2026},
      ]),
      'qualityprofile' => json([
        {'id': 4, 'name': 'HD-1080p'},
      ]),
      'rootfolder' => json([
        {'path': '/tv'},
      ]),
      _ => json(<Object>[]),
    };
  });
}

void main() {
  late FakeServers servers;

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
    configure();
  });

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(
      SifatrrApp(client: servers.client, now: () => DateTime(2026, 3, 10, 9)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('first launch asks to connect', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await start(tester);

    expect(find.text('Connect Sonarr and Radarr'), findsOneWidget);
    expect(servers.requests, isEmpty);
  });

  testWidgets('upcoming lists episodes and movies by day', (tester) async {
    await start(tester);

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('S02E03  Pilot Light'), findsOneWidget);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Digital release'), findsOneWidget);
    // Its cinema date is outside the range.
    expect(find.text('In cinemas'), findsNothing);

    // The calendar's show has no episode counts: none must be made up.
    await tester.tap(find.text('Some Show'));
    await tester.pumpAndSettle();
    expect(find.textContaining('episodes'), findsNothing);
  });

  testWidgets('one server down still shows the other', (tester) async {
    servers.down.add('7878');
    await start(tester);

    expect(find.text('Some Show'), findsOneWidget);
    expect(find.textContaining('Cannot reach Radarr'), findsOneWidget);
  });

  testWidgets('falls back to the Tailscale address', (tester) async {
    configure({'sonarrAltUrl': 'tail:8989', 'radarrAltUrl': 'tail:7878'});
    servers.down.add('home');
    await start(tester);

    expect(find.text('Some Show'), findsOneWidget);
    expect(find.text('Some Movie'), findsOneWidget);
    expect(find.textContaining('Cannot reach'), findsNothing);
  });

  Future<void> openTrendingShow(WidgetTester tester) async {
    configure({'tmdbKey': 'abc'});
    await start(tester);
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hot Show'));
    await tester.pumpAndSettle();
  }

  testWidgets('adds a trending show to Sonarr', (tester) async {
    await openTrendingShow(tester);
    await tester.tap(find.text('Add to Sonarr'));
    await tester.pumpAndSettle();

    expect(find.text('Added Hot Show'), findsOneWidget);
    final post = servers.requests.singleWhere((r) => r.method == 'POST');
    expect(post.url.path, '/api/v3/series');
    expect(post.headers['X-Api-Key'], 's-key');
    expect(jsonDecode(post.body), {
      'title': 'Hot Show',
      'tvdbId': 42,
      'year': 2026,
      'qualityProfileId': 4,
      'rootFolderPath': '/tv',
      'monitored': true,
      'seasonFolder': true,
      'addOptions': {'monitor': 'all', 'searchForMissingEpisodes': true},
    });
  });

  testWidgets('shows why adding failed and allows retry', (tester) async {
    servers.addError = [
      {'errorMessage': 'This series has already been added'},
    ];
    await openTrendingShow(tester);
    await tester.tap(find.text('Add to Sonarr'));
    await tester.pumpAndSettle();

    expect(
      find.text('Sonarr: This series has already been added'),
      findsOneWidget,
    );
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNotNull);
  });
}
