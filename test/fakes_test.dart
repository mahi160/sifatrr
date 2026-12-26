import 'package:flutter_test/flutter_test.dart';
import 'package:trakrr/api.dart';

import 'fakes.dart';

/// The fake servers change only what a request names.
void main() {
  late FakeServers servers;
  late ArrClient radarr, sonarr;

  setUp(() {
    servers = FakeServers();
    ArrClient client(String name, int port) => ArrClient(
      name: name,
      urls: ['home:$port'],
      apiKey: 'k',
      client: servers.client,
    );
    radarr = client('Radarr', 7878);
    sonarr = client('Sonarr', 8989);
  });

  test('deleting one of two films leaves the other', () async {
    servers.movies.add({'id': 6, 'title': 'Other Film'});

    await radarr.delete('movie/5');

    expect([for (final m in await radarr.get('movie') as List) m['id']], [6]);
  });

  test('a grabbed release adds no title', () async {
    await radarr.post('release', {'guid': 'g', 'indexerId': 1});

    expect(servers.movies, hasLength(1));
    expect(servers.shows, isEmpty);
  });

  test('a change of monitoring is there at the next read', () async {
    await radarr.put('movie/editor', {
      'movieIds': [5],
      'monitored': false,
    });

    expect((await radarr.get('movie') as List).single['monitored'], false);
  });

  test('a misspelled endpoint fails', () async {
    for (final request in [
      () => radarr.post('movies', {'title': 'x'}),
      () => radarr.delete('movei/5'),
      () => sonarr.put('series/editr', <String, Object>{}),
      () => sonarr.get('qualityprofiles'),
    ]) {
      await expectLater(request(), throwsA(isA<ApiException>()));
    }

    expect(servers.unexpected, hasLength(4));
    expect(servers.movies, hasLength(1));
  });
}
