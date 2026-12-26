String formatSize(int bytes) {
  if (bytes >= 1 << 40) {
    return '${(bytes / (1 << 40)).toStringAsFixed(1)} TB';
  }
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  return '${(bytes / (1 << 20)).round()} MB';
}

/// How a title stands: it is here, on its way, wanted, or nothing to do.
enum Tone { good, busy, wanted, quiet }

/// A title's place in the library, in words.
typedef Status = ({String label, Tone tone});

/// A movie or show. [raw] is Radarr/Sonarr's own object, kept whole because
/// adding a title means posting that same object back.
class Media {
  Media(this.raw, {required this.isMovie, this.partial = false});

  /// What a TMDB list says about a title: not yet the server's object.
  factory Media.fromTmdb(
    Map<String, dynamic> item, {
    required bool isMovie,
  }) => Media(
    {
      'tmdbId': item['id'],
      'title': item[isMovie ? 'title' : 'name'],
      'year': int.tryParse(
        '${item[isMovie ? 'release_date' : 'first_air_date']}'.split('-').first,
      ),
      'overview': item['overview'],
      if (item['poster_path'] != null)
        'remotePoster': 'https://image.tmdb.org/t/p/w342${item['poster_path']}',
    },
    isMovie: isMovie,
    partial: true,
  );

  final Map<String, dynamic> raw;
  final bool isMovie;

  /// From a discovery list: must be looked up before it can be shown or added.
  final bool partial;

  int get id => raw['id'] as int? ?? 0;
  bool get inLibrary => id > 0;
  int get tmdbId => raw['tmdbId'] as int? ?? 0;
  int get tvdbId => raw['tvdbId'] as int? ?? 0;
  String get title => raw['title'] as String? ?? 'Untitled';
  String get overview => raw['overview'] as String? ?? '';
  bool get monitored => raw['monitored'] == true;
  int? get qualityProfileId => raw['qualityProfileId'] as int?;
  String? get path => _text('path');

  // Parsed once: library sorting reads these for every comparison.
  late final DateTime added =
      DateTime.tryParse(raw['added'] as String? ?? '') ?? DateTime(0);
  late final String sortName = title.toLowerCase();

  /// The same film or show, whichever list it came from.
  bool isSameAs(Media other) {
    if (isMovie != other.isMovie) return false;
    if (inLibrary && other.inLibrary) return id == other.id;
    if (isMovie || tvdbId == 0 || other.tvdbId == 0) {
      return tmdbId != 0 && tmdbId == other.tmdbId;
    }
    return tvdbId == other.tvdbId;
  }

  int? get year {
    final year = raw['year'] as int? ?? 0;
    return year > 0 ? year : null;
  }

  String? _text(String key) {
    final value = raw[key] as String? ?? '';
    return value.isEmpty ? null : value;
  }

  String? get imdbId => _text('imdbId');
  String? get trailerId => _text('youTubeTrailerId');
  String? get byline => _text(isMovie ? 'studio' : 'network');

  String? _image(String type) {
    for (final image in raw['images'] as List? ?? const []) {
      if (image['coverType'] == type && image['remoteUrl'] != null) {
        return image['remoteUrl'] as String;
      }
    }
    return null;
  }

  String? get poster => _image('poster') ?? _text('remotePoster');
  String? get fanart => _image('fanart') ?? poster;

  String? get runtime {
    final minutes = raw['runtime'] as int? ?? 0;
    if (minutes <= 0) return null;
    final hours = minutes ~/ 60;
    return hours == 0 ? '${minutes}m' : '${hours}h ${minutes % 60}m';
  }

  Map? get _stats => raw['statistics'] as Map?;

  String? get _episodes {
    final count = _stats?['episodeCount'] as int? ?? 0;
    return count > 0 ? '$count eps' : null;
  }

  /// The line under a poster.
  String get meta => [?year, ?(isMovie ? runtime : _episodes)].join(' • ');

  /// The line under the title on the details page.
  String get facts => [
    ?year,
    ?runtime,
    ?_text('certification'),
    ...(raw['genres'] as List? ?? const []).take(2),
  ].join(' • ');

  String? get releaseStatus => switch (raw['status']) {
    'released' => 'Released',
    'inCinemas' => 'In cinemas',
    'announced' => 'Announced',
    'continuing' => 'Continuing',
    'ended' => 'Ended',
    'upcoming' => 'Upcoming',
    _ => null,
  };

  List<({String source, String value})> get ratings {
    final ratings = raw['ratings'] as Map? ?? const {};
    num positive(Object? v) => v is num && v > 0 ? v : 0;
    if (!isMovie) {
      final value = positive(ratings['value']);
      return [
        if (value > 0) (source: 'Rating', value: value.toStringAsFixed(1)),
      ];
    }
    final imdb = positive(ratings['imdb']?['value']);
    final tmdb = positive(ratings['tmdb']?['value']);
    final rotten = positive(ratings['rottenTomatoes']?['value']);
    final trakt = positive(ratings['trakt']?['value']);
    return [
      if (imdb > 0) (source: 'IMDb', value: imdb.toStringAsFixed(1)),
      if (tmdb > 0) (source: 'TMDB', value: '${(tmdb * 10).round()}%'),
      if (rotten > 0) (source: 'Rotten', value: '${rotten.round()}%'),
      if (trakt > 0) (source: 'Trakt', value: '${(trakt * 10).round()}%'),
    ];
  }

  int get sizeOnDisk =>
      (raw['sizeOnDisk'] ?? _stats?['sizeOnDisk']) as int? ?? 0;

  /// Regular seasons first to last, specials at the end.
  List<Map<String, dynamic>> get seasons {
    final all = (raw['seasons'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .toList();
    int order(Map<String, dynamic> s) =>
        s['seasonNumber'] == 0 ? 1 << 20 : s['seasonNumber'] as int;
    return all..sort((a, b) => order(a).compareTo(order(b)));
  }

  /// Label and value pairs about a movie's file.
  List<String> get fileFacts {
    final file = raw['movieFile'] as Map?;
    if (file == null) return const [];
    final info = file['mediaInfo'] as Map? ?? const {};
    String? text(Object? v) => v == null || '$v'.isEmpty ? null : '$v';
    final audio = [
      ?text(info['audioCodec']),
      ?text(info['audioChannels']),
    ].join(' ');
    return [
      ?text(file['quality']?['quality']?['name']),
      if (file['size'] is int) formatSize(file['size'] as int),
      ?text(info['resolution']),
      ?text(info['videoCodec']),
      ?text(info['videoDynamicRangeType']),
      if (audio.isNotEmpty) audio,
      if (text(info['audioLanguages']) case final l?) 'Audio: $l',
      if (text(info['subtitles']) case final s?) 'Subtitles: $s',
    ];
  }

  String? _date(String key) {
    final value = _text(key);
    return value != null && value.length >= 10 ? value.substring(0, 10) : null;
  }

  /// Rows for the "About" table.
  List<(String, String)> get about => [
    if (byline case final v?) (isMovie ? 'Studio' : 'Network', v),
    if (raw['originalLanguage']?['name'] case final String v) ('Language', v),
    if ((raw['genres'] as List? ?? const []).isNotEmpty)
      ('Genres', (raw['genres'] as List).join(', ')),
    if (_date('inCinemas') case final v?) ('In cinemas', v),
    if (_date('digitalRelease') case final v?) ('Digital', v),
    if (_date('physicalRelease') case final v?) ('Disc', v),
    if (_date('firstAired') case final v?) ('First aired', v),
    if (_date('nextAiring') case final v?) ('Next episode', v),
    if (inLibrary) ...[
      if (added.year > 1) ('Added', '$added'.substring(0, 10)),
      if (sizeOnDisk > 0) ('Size on disk', formatSize(sizeOnDisk)),
      if (path case final v?) ('Folder', v),
    ],
  ];

  bool get downloaded {
    if (isMovie) return raw['hasFile'] == true;
    final total = _stats?['episodeCount'] as int? ?? 0;
    final have = _stats?['episodeFileCount'] as int? ?? 0;
    return have > 0 && have >= total;
  }

  bool get missing {
    if (!inLibrary || downloaded || !monitored) return false;
    if (isMovie) return raw['isAvailable'] != false;
    return (_stats?['episodeCount'] as int? ?? 0) > 0;
  }

  /// Where a library title stands. Null when it is not in the library.
  Status? get state {
    if (!inLibrary) return null;
    const downloaded = (label: 'Downloaded', tone: Tone.good);
    const unmonitored = (label: 'Not monitored', tone: Tone.quiet);
    const unreleased = (label: 'Not released', tone: Tone.quiet);
    const missing = (label: 'Missing', tone: Tone.wanted);
    if (isMovie) {
      if (this.downloaded) return downloaded;
      if (!monitored) return unmonitored;
      return raw['isAvailable'] == false ? unreleased : missing;
    }
    final stats = _stats;
    // Sonarr's calendar sends shows without counts.
    if (stats == null) return (label: 'In library', tone: Tone.good);
    final total = stats['episodeCount'] as int? ?? 0;
    final have = stats['episodeFileCount'] as int? ?? 0;
    if (this.downloaded) return downloaded;
    if (total == 0) return monitored ? unreleased : unmonitored;
    if (have == 0) return monitored ? missing : unmonitored;
    return (
      label: '$have of $total episodes',
      tone: monitored ? Tone.wanted : Tone.quiet,
    );
  }
}
