import 'api.dart';
import 'media.dart';

typedef JellyfinSession = ({String token, String userId, String userName});

/// Client for one user's Jellyfin.
class Jellyfin extends Server {
  Jellyfin({
    required super.urls,
    required this.token,
    required this.userId,
    required this.deviceId,
    required this.version,
    required super.client,
    super.now,
  }) : super(name: 'Jellyfin');

  final String token;
  final String userId;
  final String deviceId;
  final String version;

  bool get configured =>
      urls.isNotEmpty && token.isNotEmpty && userId.isNotEmpty;

  @override
  Map<String, String> get credentials => {
    'Authorization':
        'MediaBrowser Client="Trakrr", Device="Phone", '
        'DeviceId="$deviceId", Version="$version"'
        '${token.isEmpty ? '' : ', Token="$token"'}',
  };
  @override
  String get probePath => 'System/Info/Public';
  @override
  bool isProbeAnswer(Object? json) =>
      json is Map && json['ProductName'] == 'Jellyfin Server';
  @override
  String get rejected => token.isEmpty
      ? 'Jellyfin rejected that sign-in.'
      : 'Jellyfin signed this phone out. Sign in again in Settings.';

  // Sign-in. The password is sent once and never kept.

  Future<bool> quickConnectEnabled() async =>
      await get('QuickConnect/Enabled') == true;

  Future<({String secret, String code})> startQuickConnect() async {
    final result = await change('POST', 'QuickConnect/Initiate');
    return (secret: result['Secret'] as String, code: result['Code'] as String);
  }

  Future<bool> quickConnectApproved(String secret) async =>
      (await get('QuickConnect/Connect', {
        'secret': secret,
      }))['Authenticated'] ==
      true;

  JellyfinSession _session(dynamic result) => (
    token: result['AccessToken'] as String,
    userId: result['User']['Id'] as String,
    userName: result['User']['Name'] as String,
  );

  Future<JellyfinSession> finishQuickConnect(String secret) async => _session(
    await change(
      'POST',
      'Users/AuthenticateWithQuickConnect',
      body: {'Secret': secret},
    ),
  );

  Future<JellyfinSession> signIn(String user, String password) async =>
      _session(
        await change(
          'POST',
          'Users/AuthenticateByName',
          body: {'Username': user, 'Pw': password},
        ),
      );

  Future<void> signOut() => change('POST', 'Sessions/Logout');

  Future<void> setPlayed(String itemId, bool played) => change(
    played ? 'POST' : 'DELETE',
    'UserPlayedItems/$itemId',
    query: {'userId': userId},
  );
}

/// A movie, show or episode as Jellyfin knows it, with this user's progress.
class JellyItem {
  JellyItem(this.raw);

  final Map<String, dynamic> raw;

  String get id => raw['Id'] as String;
  bool get isMovie => raw['Type'] == 'Movie';
  bool get isEpisode => raw['Type'] == 'Episode';
  String get name => raw['Name'] as String? ?? '';
  String? get seriesId => raw['SeriesId'] as String?;
  String? get seriesName => raw['SeriesName'] as String?;
  int? get season => raw['ParentIndexNumber'] as int?;
  int? get number => raw['IndexNumber'] as int?;
  int? get year => raw['ProductionYear'] as int?;

  /// The show for an episode, otherwise the item itself.
  String get title => seriesName ?? name;

  /// What tells this one apart under its title.
  String get detail {
    if (!isEpisode) return '${year ?? ''}';
    return [
      if (season != null && number != null) 'S$season • E$number',
      if (name.isNotEmpty) name,
    ].join(' - ');
  }

  Map get _user => raw['UserData'] as Map? ?? const {};

  bool get played => _user['Played'] == true;
  int get unplayed => _user['UnplayedItemCount'] as int? ?? 0;

  /// How far through, 0 to 1. Zero when not started or finished.
  double get progress {
    final percent = _user['PlayedPercentage'] as num?;
    if (percent != null) return (percent / 100).clamp(0, 1).toDouble();
    final position = _user['PlaybackPositionTicks'] as num? ?? 0;
    final length = raw['RunTimeTicks'] as num? ?? 0;
    return length > 0 ? (position / length).clamp(0, 1).toDouble() : 0;
  }

  late final DateTime? lastPlayed = DateTime.tryParse(
    _user['LastPlayedDate'] as String? ?? '',
  )?.toLocal();

  Duration get runtime =>
      Duration(microseconds: (raw['RunTimeTicks'] as int? ?? 0) ~/ 10);

  String? provider(String name) =>
      (raw['ProviderIds'] as Map?)?[name] as String?;
}

/// Finds Jellyfin's copy of a Sonarr or Radarr title.
class WatchIndex {
  WatchIndex(this.items) {
    for (final item in items) {
      _byId[item.id] = item;
      for (final key in keysOfItem(item)) {
        (_allByKey[key] ??= []).add(item);
        // Two copies of a film: the watched one counts.
        if (!(_byKey[key]?.played ?? false)) _byKey[key] = item;
      }
    }
  }

  static final empty = WatchIndex(const []);

  static WatchIndex parse(dynamic json) => WatchIndex([
    for (final raw in json['Items'] as List)
      JellyItem(raw as Map<String, dynamic>),
  ]);

  final List<JellyItem> items;
  final _byKey = <String, JellyItem>{};
  final _byId = <String, JellyItem>{};
  final _allByKey = <String, List<JellyItem>>{};

  /// What both sides know a title by, most reliable first.
  static Iterable<String> keysOfItem(JellyItem item) => _keys(item.isMovie, {
    for (final source in const ['Tmdb', 'Tvdb', 'Imdb'])
      source: item.provider(source),
  });

  static Iterable<String> keysOfMedia(Media m) => _keys(m.isMovie, {
    'Tmdb': '${m.tmdbId}',
    'Tvdb': '${m.tvdbId}',
    'Imdb': m.imdbId,
  });

  static Iterable<String> _keys(bool movie, Map<String, String?> ids) sync* {
    // TMDB numbers movies and shows separately; TVDB ids are for shows.
    final order = movie
        ? const ['Tmdb', 'Imdb']
        : const ['Tvdb', 'Tmdb', 'Imdb'];
    for (final source in order) {
      final id = ids[source];
      if (id != null && id.isNotEmpty && id != '0') {
        yield '${movie ? 'movie' : 'show'}:$source:$id';
      }
    }
  }

  JellyItem? byId(String? id) => _byId[id];

  /// Which sources both have an id from, and it is not the same one.
  static Set<String> _conflicts(Media m, JellyItem item) {
    final theirs = {for (final k in keysOfItem(item)) k.split(':')[1]: k};
    return {
      for (final k in keysOfMedia(m))
        if (theirs[k.split(':')[1]] case final other? when other != k)
          k.split(':')[1],
    };
  }

  /// Whether the id trusted most, TMDB for films and TVDB for shows, says
  /// these are different titles.
  static bool disagree(Media m, JellyItem item) =>
      _conflicts(m, item).contains(m.isMovie ? 'Tmdb' : 'Tvdb');

  /// The best match, for showing.
  JellyItem? find(Media m) {
    for (final key in keysOfMedia(m)) {
      final item = _byKey[key];
      if (item != null && !disagree(m, item)) return item;
    }
    return null;
  }

  /// The match to delete by. Null when any id conflicts, when copies of a film
  /// differ in being watched, or when a show has more than one copy.
  JellyItem? certain(Media m) {
    final matches = {for (final key in keysOfMedia(m)) ...?_allByKey[key]};
    if (matches.isEmpty || !m.isMovie && matches.length > 1) return null;
    final played = matches.first.played;
    if (matches.any((i) => i.played != played || _conflicts(m, i).isNotEmpty)) {
      return null;
    }
    return matches.first;
  }
}

/// Something being played right now.
class Playing {
  Playing(this.session);

  final Map<String, dynamic> session;

  late final item = JellyItem(
    session['NowPlayingItem'] as Map<String, dynamic>,
  );
  String get who => [
    session['UserName'],
    session['DeviceName'],
  ].whereType<String>().join(' on ');

  /// One session's one title: two may be playing the same.
  (Object?, String) get key => (session['Id'] ?? who, item.id);

  bool get paused => session['PlayState']?['IsPaused'] == true;

  double get progress {
    final position = session['PlayState']?['PositionTicks'] as num? ?? 0;
    final length = item.raw['RunTimeTicks'] as num? ?? 0;
    return length > 0 ? (position / length).clamp(0, 1).toDouble() : 0;
  }
}
