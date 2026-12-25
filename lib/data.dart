import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api.dart';
import 'extras.dart';
import 'jellyfin.dart';
import 'media.dart';
import 'resource.dart';
import 'settings.dart';
import 'store.dart';

enum Kind {
  all,
  shows,
  movies;

  bool includes(Media m) => this == all || (this == movies) == m.isMovie;
}

/// Results from several servers: one being down must not hide the others.
typedef Batch<T> = ({List<T> items, List<String> errors});

/// Takes one item from each list in turn.
List<T> interleave<T>(List<List<T>> lists) => [
  for (var i = 0; lists.any((l) => i < l.length); i++)
    for (final list in lists)
      if (i < list.length) list[i],
];

Future<Batch<T>> gather<T>(List<Future<List<T>>> requests) async {
  final errors = <String>{};
  final lists = await Future.wait([
    for (final request in requests)
      request.then<List<T>>(
        (items) => items,
        onError: (Object e) {
          errors.add('$e');
          return <T>[];
        },
      ),
  ]);
  return (items: interleave(lists), errors: errors.toList());
}

typedef Release = ({Media media, DateTime day, String detail, bool downloaded});

const releaseDays = 30;

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

String dayLabel(DateTime day, DateTime now) {
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final today = dayOf(now);
  if (day == today) return 'Today';
  if (day == DateTime(today.year, today.month, today.day + 1)) {
    return 'Tomorrow';
  }
  final date =
      '${weekdays[day.weekday - 1]} ${day.day} '
      '${months[day.month - 1]}';
  return day.year == today.year ? date : '$date ${day.year}';
}

class Services {
  Services(
    Settings s,
    http.Client client, {
    required this.store,
    this.now = DateTime.now,
    String version = '',
  }) : jellyfin = Jellyfin(
         urls: [s['jellyfinUrl'], s['jellyfinAltUrl']],
         token: s['jellyfinToken'],
         userId: s['jellyfinUserId'],
         deviceId: s['deviceId'],
         version: version,
         client: client,
       ),
       sonarr = ArrClient(
         name: 'Sonarr',
         urls: [s['sonarrUrl'], s['sonarrAltUrl']],
         apiKey: s['sonarrKey'],
         client: client,
       ),
       radarr = ArrClient(
         name: 'Radarr',
         urls: [s['radarrUrl'], s['radarrAltUrl']],
         apiKey: s['radarrKey'],
         client: client,
       ),
       tmdb = Tmdb(key: s['tmdbKey'], client: client);

  final ArrClient sonarr;
  final ArrClient radarr;
  final Tmdb tmdb;
  final Jellyfin jellyfin;
  final Store store;
  final DateTime Function() now;

  ArrClient arr({required bool movies}) => movies ? radarr : sonarr;

  bool get configured => sonarr.configured || radarr.configured;

  static List<Media> _media(dynamic json, {required bool movies}) => [
    for (final raw in json as List)
      Media(raw as Map<String, dynamic>, isMovie: movies),
  ];

  final _used = <Resource<Object?>>{};

  R _track<R extends Resource<Object?>>(R resource) {
    _used.add(resource);
    return resource;
  }

  /// Fetches again whatever has aged, e.g. when the app comes back.
  void refreshStale() {
    for (final resource in _used) {
      resource.load();
    }
  }

  late final _movies = _track(
    Resource<List<Media>>(
      store: store,
      name: 'movies',
      fetch: () => radarr.getText('movie'),
      parse: (json) => _media(json, movies: true),
    ),
  );

  late final _series = _track(
    Resource<List<Media>>(
      store: store,
      name: 'series',
      fetch: () => sonarr.getText('series'),
      parse: (json) => _media(json, movies: false),
    ),
  );

  Resource<List<Media>> library({required bool movies}) =>
      movies ? _movies : _series;

  /// The libraries of the servers that are set up.
  List<Resource<List<Media>>> get libraries => [
    if (sonarr.configured) _series,
    if (radarr.configured) _movies,
  ];

  List<Media> get owned => [for (final l in libraries) ...?l.data];

  /// Radarr's own trending, popular and recommended movies (no TMDB key).
  late final discovery = _track(
    Resource<List<Media>>(
      store: store,
      name: 'discovery',
      maxAge: const Duration(hours: 6),
      fetch: () => radarr.getText('importlist/movie', {
        'includeRecommendations': 'true',
        'includeTrending': 'true',
        'includePopular': 'true',
      }),
      parse: (json) => [
        for (final raw in (json as List).cast<Map<String, dynamic>>())
          if (raw['isExcluded'] != true)
            Media(raw, isMovie: true, partial: true),
      ],
    ),
  );

  Resource<List<Media>> _showList(String path) => _track(
    Resource<List<Media>>(
      store: store,
      name: path,
      maxAge: const Duration(hours: 6),
      fetch: () => tmdb.getText(path),
      parse: (json) => [
        for (final item in json['results'] as List)
          Media(
            {
              'tmdbId': item['id'],
              'title': item['name'],
              'year': int.tryParse(
                '${item['first_air_date']}'.split('-').first,
              ),
              if (item['poster_path'] != null)
                'remotePoster':
                    'https://image.tmdb.org/t/p/w342${item['poster_path']}',
            },
            isMovie: false,
            partial: true,
          ),
      ],
    ),
  );

  late final trendingShows = _showList('trending/tv/week');
  late final popularShows = _showList('tv/popular');

  Map<String, String> _range() {
    final from = dayOf(now());
    final to = DateTime(from.year, from.month, from.day + releaseDays + 1);
    return {
      'start': from.toUtc().toIso8601String(),
      'end': to.toUtc().toIso8601String(),
    };
  }

  bool _upcoming(DateTime day) {
    final from = dayOf(now());
    return !day.isBefore(from) &&
        !day.isAfter(DateTime(from.year, from.month, from.day + releaseDays));
  }

  late final _episodeReleases = _track(
    Resource<List<Release>>(
      store: store,
      name: 'calendar-sonarr',
      fetch: () =>
          sonarr.getText('calendar', {..._range(), 'includeSeries': 'true'}),
      parse: (json) => [
        for (final e in json as List)
          if (e['airDateUtc'] != null && e['series'] != null)
            if (dayOf(DateTime.parse(e['airDateUtc'] as String).toLocal())
                case final day when _upcoming(day))
              (
                media: Media(
                  e['series'] as Map<String, dynamic>,
                  isMovie: false,
                ),
                day: day,
                detail:
                    'S${e['seasonNumber']} • E${e['episodeNumber']}'
                    '${e['title'] == null ? '' : ' - ${e['title']}'}',
                downloaded: e['hasFile'] == true,
              ),
      ],
    ),
  );

  late final _movieReleases = _track(
    Resource<List<Release>>(
      store: store,
      name: 'calendar-radarr',
      fetch: () => radarr.getText('calendar', _range()),
      parse: (json) {
        const kinds = {
          'inCinemas': 'In cinemas',
          'digitalRelease': 'Digital release',
          'physicalRelease': 'Disc release',
        };
        return [
          for (final movie in (json as List).cast<Map<String, dynamic>>())
            for (final MapEntry(:key, value: label) in kinds.entries)
              if (movie[key] case final String value)
                // Release dates are calendar days; zones would shift them.
                if (DateTime.parse(value.substring(0, 10)) case final day
                    when _upcoming(day))
                  (
                    media: Media(movie, isMovie: true),
                    day: day,
                    detail: label,
                    downloaded: movie['hasFile'] == true,
                  ),
        ];
      },
    ),
  );

  List<Resource<List<Release>>> get calendars => [
    if (sonarr.configured) _episodeReleases,
    if (radarr.configured) _movieReleases,
  ];

  List<Release> get releases =>
      [for (final c in calendars) ...?c.data]
        ..sort((a, b) => a.day.compareTo(b.day));

  Future<List<Media>> _lookup(String term, {required bool movies}) async =>
      _media(
        await arr(movies: movies)
            .get('${movies ? 'movie' : 'series'}/lookup', {'term': term}),
        movies: movies,
      );

  Future<Batch<Media>> search(String term) => gather([
    if (radarr.configured) _lookup(term, movies: true),
    if (sonarr.configured) _lookup(term, movies: false),
  ]);

  /// The full object behind a title from a list, preferring the library's
  /// copy. Null when the server cannot match it.
  Future<Media?> resolve(Media m) async {
    final incomplete = m.inLibrary && !m.isMovie && m.raw['statistics'] == null;
    if (!m.partial && !incomplete) return m;
    final library = this.library(movies: m.isMovie);
    if (library.data == null) await library.load();
    for (final item in library.data ?? const <Media>[]) {
      if (m.isSameAs(item)) return item;
    }
    if (incomplete) return m;
    final id = m.isMovie ? m.tmdbId : await tmdb.tvdbId(m.tmdbId);
    if (id == null) return null;
    final found = await _lookup(
      '${m.isMovie ? 'tmdb' : 'tvdb'}:$id',
      movies: m.isMovie,
    );
    return found.firstOrNull;
  }

  /// Cast, streaming services and similar titles from TMDB, saved for a day.
  Future<Extras?> extras(Media m, String region) async {
    if (!tmdb.configured || m.tmdbId == 0) return null;
    final name = 'title-${m.isMovie ? 'movie' : 'tv'}-${m.tmdbId}';
    final saved = await store.read('data', name);
    String? body;
    if (saved != null &&
        DateTime.now().difference(saved.at) < const Duration(days: 1)) {
      body = utf8.decode(saved.bytes);
    }
    if (body == null) {
      body = await tmdb.getText('${m.isMovie ? 'movie' : 'tv'}/${m.tmdbId}', {
        'append_to_response':
            '${m.isMovie ? 'credits' : 'aggregate_credits'},'
            'recommendations,videos,watch/providers',
      });
      await store.write('data', name, utf8.encode(body));
    }
    return Extras.fromTmdb(
      jsonDecode(body) as Map<String, dynamic>,
      isMovie: m.isMovie,
      region: region,
    );
  }

  Future<List<Person>> radarrCast(int movieId) async => Extras.castFromRadarr(
    await radarr.get('credit', {'movieId': '$movieId'}) as List,
  );

  // Actions on titles in the library.

  Future<void> add(Media m, Map<String, Object?> options) async {
    await arr(movies: m.isMovie)
        .post(m.isMovie ? 'movie' : 'series', {...m.raw, ...options});
    await library(movies: m.isMovie).load(force: true);
  }

  Future<void> _edit(Media m, Map<String, Object> change) async {
    await arr(movies: m.isMovie)
        .put('${m.isMovie ? 'movie' : 'series'}/editor', {
          m.isMovie ? 'movieIds' : 'seriesIds': [m.id],
          ...change,
        });
    await library(movies: m.isMovie).load(force: true);
  }

  Future<void> setMonitored(Media m, bool value) =>
      _edit(m, {'monitored': value});

  Future<void> setProfile(Media m, int profile) =>
      _edit(m, {'qualityProfileId': profile});

  Future<void> delete(Media m, {required bool files}) async {
    await arr(movies: m.isMovie).delete(
      '${m.isMovie ? 'movie' : 'series'}/${m.id}',
      {'deleteFiles': '$files'},
    );
    await library(movies: m.isMovie).load(force: true);
  }

  Future<void> _command(Media m, Map<String, Object> command) =>
      arr(movies: m.isMovie).post('command', command);

  Future<void> searchReleases(Media m) => _command(
    m,
    m.isMovie
        ? {
            'name': 'MoviesSearch',
            'movieIds': [m.id],
          }
        : {'name': 'SeriesSearch', 'seriesId': m.id},
  );

  Future<void> rescan(Media m) => _command(
    m,
    m.isMovie
        ? {
            'name': 'RefreshMovie',
            'movieIds': [m.id],
          }
        : {'name': 'RefreshSeries', 'seriesId': m.id},
  );

  Future<void> searchSeason(Media m, int season) => _command(m, {
    'name': 'SeasonSearch',
    'seriesId': m.id,
    'seasonNumber': season,
  });

  Future<void> searchEpisode(Media m, int episode) => _command(m, {
    'name': 'EpisodeSearch',
    'episodeIds': [episode],
  });

  /// Sonarr applies a season's flag to its episodes when the show is saved.
  Future<void> setSeasonMonitored(Media m, int season, bool value) async {
    final fresh = await sonarr.get('series/${m.id}') as Map<String, dynamic>;
    for (final s in fresh['seasons'] as List) {
      if (s['seasonNumber'] == season) s['monitored'] = value;
    }
    await sonarr.put('series/${m.id}', fresh);
    await _series.load(force: true);
  }

  Future<void> setEpisodeMonitored(int episode, bool value) =>
      sonarr.put('episode/monitor', {
        'episodeIds': [episode],
        'monitored': value,
      });

  Future<List<Map<String, dynamic>>> episodes(int seriesId) async =>
      (await sonarr.get('episode', {
        'seriesId': '$seriesId',
        'includeEpisodeFile': 'true',
      }) as List).cast<Map<String, dynamic>>();

  /// What is downloading for this title right now.
  Future<List<Map<String, dynamic>>> queue(Media m) async =>
      (await arr(movies: m.isMovie).get('queue/details', {
        m.isMovie ? 'movieId' : 'seriesId': '${m.id}',
      }) as List).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>> profiles({required bool movies}) async =>
      (await arr(movies: movies).get('qualityprofile') as List)
          .cast<Map<String, dynamic>>();

  // Watching, from Jellyfin.

  Map<String, String> get _me => {'userId': jellyfin.userId};

  late final watched = _track(
    Resource<WatchIndex>(
      store: store,
      name: 'jellyfin-items',
      maxAge: const Duration(minutes: 2),
      fetch: () => jellyfin.getText('Items', {
        ..._me,
        'recursive': 'true',
        'includeItemTypes': 'Movie,Series',
        'fields': 'ProviderIds',
        'enableImages': 'false',
      }),
      parse: WatchIndex.parse,
    ),
  );

  Resource<List<JellyItem>> _playlist(
    String name,
    String path,
    Map<String, String> query,
  ) => _track(
    Resource<List<JellyItem>>(
      store: store,
      name: name,
      maxAge: const Duration(minutes: 1),
      fetch: () => jellyfin.getText(path, {..._me, ...query, 'limit': '20'}),
      parse: (json) => [
        for (final raw in json['Items'] as List)
          JellyItem(raw as Map<String, dynamic>),
      ],
    ),
  );

  late final resume = _playlist('jellyfin-resume', 'UserItems/Resume', {
    'mediaTypes': 'Video',
  });

  // Part-watched episodes are already under Continue watching.
  late final nextUp = _playlist('jellyfin-nextup', 'Shows/NextUp', {
    'enableResumable': 'false',
  });

  List<Resource<Object?>> get watching => [
    if (jellyfin.configured) ...[watched, resume, nextUp],
  ];

  /// The Sonarr or Radarr title behind something Jellyfin lists.
  Media? mediaFor(JellyItem item) {
    final index = watched.data;
    // The index's copy has the provider ids; an episode goes by its show's.
    final entry = index?.byId(item.isEpisode ? item.seriesId : item.id);
    if (entry == null) return null;
    final single = WatchIndex([entry]);
    final movies = entry.isMovie;
    for (final m in library(movies: movies).data ?? const <Media>[]) {
      if (single.find(m) != null) return m;
    }
    return null;
  }

  /// Sessions playing something, for everyone this user may see.
  Future<List<Playing>> nowPlaying() async => [
    for (final session in await jellyfin.get('Sessions', {
      'activeWithinSeconds': '960',
    }) as List)
      if (session['NowPlayingItem'] != null)
        Playing(session as Map<String, dynamic>),
  ];

  /// A show's episodes in Jellyfin, by season and episode number.
  Future<Map<(int, int), JellyItem>> watchedEpisodes(String seriesId) async {
    final json = await jellyfin.get('Shows/$seriesId/Episodes', _me);
    return {
      for (final raw in json['Items'] as List)
        if (raw['ParentIndexNumber'] != null && raw['IndexNumber'] != null)
          (raw['ParentIndexNumber'] as int, raw['IndexNumber'] as int):
              JellyItem(raw as Map<String, dynamic>),
    };
  }

  Future<void> setPlayed(String itemId, bool played) async {
    await jellyfin.setPlayed(itemId, played);
    await Future.wait([for (final r in watching) r.load(force: true)]);
  }
}
