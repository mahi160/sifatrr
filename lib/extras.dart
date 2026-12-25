import 'media.dart';

typedef Person = ({String name, String? role, String? photo});
typedef Provider = ({String name, String? logo, String how});

String? _tmdbImage(Object? path, String size) =>
    path == null ? null : 'https://image.tmdb.org/t/p/$size$path';

/// What TMDB knows beyond Radarr and Sonarr.
class Extras {
  Extras({
    required this.cast,
    required this.similar,
    required this.providers,
    required this.region,
    this.trailerId,
  });

  factory Extras.fromTmdb(
    Map<String, dynamic> json, {
    required bool isMovie,
    required String region,
  }) {
    final credits =
        json[isMovie ? 'credits' : 'aggregate_credits']?['cast'] as List?;
    final watch = json['watch/providers']?['results']?[region] as Map?;
    const ways = {'flatrate': 'Stream', 'free': 'Free', 'ads': 'With ads'};
    final providers = <Provider>[];
    final seen = <String>{};
    for (final MapEntry(:key, value: how) in {
      ...ways,
      'rent': 'Rent',
      'buy': 'Buy',
    }.entries) {
      for (final p in watch?[key] as List? ?? const []) {
        final name = p['provider_name'] as String;
        if (seen.add(name)) {
          providers.add((
            name: name,
            logo: _tmdbImage(p['logo_path'], 'w92'),
            how: how,
          ));
        }
      }
    }
    String? trailer;
    for (final v in json['videos']?['results'] as List? ?? const []) {
      if (v['site'] == 'YouTube' && v['type'] == 'Trailer') {
        trailer = v['key'] as String;
        break;
      }
    }
    return Extras(
      region: region,
      trailerId: trailer,
      providers: providers,
      cast: [
        for (final c in (credits ?? const []).take(20))
          (
            name: c['name'] as String,
            role:
                (isMovie
                        ? c['character']
                        : (c['roles'] as List?)?.firstOrNull?['character'])
                    as String?,
            photo: _tmdbImage(c['profile_path'], 'w185'),
          ),
      ],
      similar: [
        for (final item
            in (json['recommendations']?['results'] as List? ?? const []).take(
              20,
            ))
          Media(
            {
              'tmdbId': item['id'],
              'title': item['title'] ?? item['name'],
              'year': int.tryParse(
                '${item['release_date'] ?? item['first_air_date']}'
                    .split('-')
                    .first,
              ),
              if (item['poster_path'] != null)
                'remotePoster': _tmdbImage(item['poster_path'], 'w342'),
            },
            isMovie: isMovie,
            partial: true,
          ),
      ],
    );
  }

  static int _order(dynamic credit) => credit['order'] as int? ?? 1 << 20;

  /// Radarr's own cast list, for when there is no TMDB key.
  static List<Person> castFromRadarr(List<dynamic> credits) {
    final cast = [
      for (final c in credits)
        if (c['type'] == 'cast') c,
    ]..sort((a, b) => _order(a).compareTo(_order(b)));
    return [
      for (final c in cast.take(20))
        (
          name: c['personName'] as String,
          role: c['character'] as String?,
          photo: ((c['images'] as List?)?.firstOrNull?['remoteUrl'] as String?)
              ?.replaceFirst('/h632/', '/w185/'),
        ),
    ];
  }

  final List<Person> cast;
  final List<Media> similar;
  final List<Provider> providers;
  final String region;
  final String? trailerId;
}
