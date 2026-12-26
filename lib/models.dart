import 'media.dart';

/// One download, however many episodes it holds.
class Download {
  Download(this.records, {required this.isMovie})
    : raw = records.first,
      ids = [for (final r in records) r['id'] as int],
      titleIds = {
        for (final r in records)
          if (r[isMovie ? 'movieId' : 'seriesId'] case final int id) id,
      };

  /// Season packs are listed once per episode.
  static List<Download> group(Object? records, {required bool isMovie}) {
    final byDownload = <Object?, List<Map<String, dynamic>>>{};
    for (final r in (records as List).cast<Map<String, dynamic>>()) {
      (byDownload[_keyOf(r)] ??= []).add(r);
    }
    return [
      for (final records in byDownload.values)
        Download(records, isMovie: isMovie),
    ];
  }

  /// The download's id, or the record's own when the server has none.
  static Object _keyOf(Map<String, dynamic> r) => switch (r['downloadId']) {
    final String id when id.isNotEmpty => id,
    _ => r['id'] as int,
  };

  /// The first of [records], which share their size and progress.
  final Map<String, dynamic> raw;
  final List<Map<String, dynamic>> records;
  final bool isMovie;

  /// Queue ids, and the library ids of what it belongs to.
  final List<int> ids;
  final Set<int> titleIds;

  String get key => '${_keyOf(raw)}';

  /// The movie or show's name, or the release's when the server cannot tell.
  String get title =>
      raw[isMovie ? 'movie' : 'series']?['title'] as String? ?? release;

  String get release => raw['title'] as String? ?? '';

  String get detail {
    if (isMovie) return '';
    if (ids.length > 1) return '${ids.length} episodes';
    final e = raw['episode'] as Map?;
    if (e == null) return '';
    return 'S${e['seasonNumber']} • E${e['episodeNumber']}';
  }

  double get size => (raw['size'] as num?)?.toDouble() ?? 0;

  /// 0 to 1.
  double get done {
    final left = (raw['sizeleft'] as num?)?.toDouble() ?? size;
    return size > 0 ? (1 - left / size).clamp(0.0, 1.0) : 0;
  }

  /// Downloading if any part is.
  Object? get _status => records.any((r) => r['status'] == 'downloading')
      ? 'downloading'
      : raw['status'];

  static const _states = {
    'downloading': 'Downloading',
    'queued': 'Queued',
    'paused': 'Paused',
    'completed': 'Waiting to import',
    'delay': 'Delayed',
  };

  /// Finished but refused, failing, or in a state the app does not know, for
  /// any part: it will not sort itself out.
  bool get stuck => records.any(
    (r) =>
        r['trackedDownloadStatus'] == 'warning' ||
        r['trackedDownloadStatus'] == 'error' ||
        !_states.containsKey(r['status']),
  );

  /// Actually downloading now, not merely in the queue.
  bool get active => !stuck && _status == 'downloading';

  String get state =>
      stuck ? 'Needs attention' : _states[_status] ?? 'Needs attention';

  String get progressText => [
    state,
    '${(done * 100).round()}%',
    if (size > 0) formatSize(size.round()),
    if (raw['timeleft'] case final String time) '$time left',
  ].join(' • ');

  /// Everything the server says is wrong.
  List<String> get problems => {
    for (final r in records) ...[
      if (r['errorMessage'] case final String m) m,
      for (final status in r['statusMessages'] as List? ?? const []) ...[
        for (final m in status['messages'] as List? ?? const []) '$m',
        if ((status['messages'] as List?)?.isEmpty ?? true)
          '${status['title']}',
      ],
    ],
  }.toList();
}

/// Something a server's health check reports.
class Problem {
  Problem(Map<String, dynamic> raw, {required this.server})
    : message = raw['message'] as String? ?? '',
      level = raw['type'] as String? ?? 'notice',
      help = Uri.tryParse(raw['wikiUrl'] as String? ?? '');

  final String server;
  final String message;
  final String level;
  final Uri? help;

  /// A new version is news, not a fault.
  bool get matters =>
      level != 'notice' &&
      level != 'ok' &&
      !message.startsWith('New update is available');
}

/// Space on one disk, and the library folders that live on it.
typedef Disk = ({List<String> folders, int free, int total});

/// One result of a search for releases.
class Offer {
  Offer(this.raw);

  final Map<String, dynamic> raw;

  String get title => raw['title'] as String? ?? '';
  int get size => raw['size'] as int? ?? 0;
  int? get seeders => raw['seeders'] as int?;

  /// Why the server would not pick it by itself.
  List<String> get rejections => [
    for (final r in raw['rejections'] as List? ?? const []) '$r',
  ];

  String get detail => [
    ?raw['quality']?['quality']?['name'] as String?,
    if (size > 0) formatSize(size),
    if (seeders case final n?) '$n seeders',
    ?raw['indexer'] as String?,
    if (raw['age'] case final int days) _age(days),
  ].join(' • ');

  static String _age(int days) {
    if (days >= 730) return '${days ~/ 365} years old';
    if (days >= 60) return '${days ~/ 30} months old';
    return switch (days) {
      0 => 'today',
      1 => '1 day old',
      _ => '$days days old',
    };
  }
}

/// A film series Radarr knows about.
class FilmSet {
  FilmSet(Map<String, dynamic> raw)
    : tmdbId = raw['tmdbId'] as int? ?? 0,
      title = raw['title'] as String? ?? 'Collection',
      films = [
        for (final m in raw['movies'] as List? ?? const [])
          Media(m as Map<String, dynamic>, isMovie: true, partial: true),
      ]..sort((a, b) => (a.year ?? 9999).compareTo(b.year ?? 9999));

  final int tmdbId;
  final String title;
  final List<Media> films;
}
