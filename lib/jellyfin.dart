import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api.dart';
import 'media.dart';

typedef JellyfinSession = ({String token, String userId, String userName});

/// Client for one user's Jellyfin.
class Jellyfin {
  Jellyfin({
    required List<String> urls,
    required this.token,
    required this.userId,
    required this.deviceId,
    required this.version,
    required this.client,
  }) : urls = urls.map(normalizeUrl).where((u) => u.isNotEmpty).toList();

  final List<String> urls;
  final String token;
  final String userId;
  final String deviceId;
  final String version;
  final http.Client client;
  String? _base;

  bool get configured =>
      urls.isNotEmpty && token.isNotEmpty && userId.isNotEmpty;

  /// The address in use, or the first one while none has answered yet.
  String get base => _base ?? urls.first;

  Map<String, String> get _headers => {
    'Authorization':
        'MediaBrowser Client="Sifatrr", Device="Phone", '
        'DeviceId="$deviceId", Version="$version"'
        '${token.isEmpty ? '' : ', Token="$token"'}',
  };

  Future<String> _probe() {
    if (urls.isEmpty) throw ApiException('Enter the Jellyfin address.');
    return firstAnswering(
      urls,
      (url) async => _checkJson(
        await _send(
          'GET',
          url,
          'System/Info/Public',
          timeout: const Duration(seconds: 6),
        ),
      ),
    );
  }

  ApiException get _wrongServer =>
      ApiException('That address did not answer like Jellyfin.');

  Object? _checkJson(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw _wrongServer;
    }
  }

  Future<String> _send(
    String method,
    String base,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final http.Response res;
    try {
      final request = http.Request(
        method,
        Uri.parse('$base/$path').replace(queryParameters: query),
      )..headers.addAll(_headers);
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      res = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } catch (_) {
      throw NetworkException(
        'Cannot reach Jellyfin at $base. Check the address and Tailscale.',
      );
    }
    if (res.statusCode == 401) {
      throw ApiException(
        token.isEmpty
            ? 'Jellyfin rejected that sign-in.'
            : 'Jellyfin signed this phone out. Sign in again in Settings.',
      );
    }
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    if (text.trimLeft().startsWith('<')) throw _wrongServer;
    if (res.statusCode >= 300) {
      throw ApiException('Jellyfin: HTTP ${res.statusCode}');
    }
    return text;
  }

  Future<String> getText(String path, [Map<String, String>? query]) async {
    final base = _base ??= await _probe();
    try {
      return await _send('GET', base, path, query: query);
    } on NetworkException {
      final next = _base = await _probe();
      return _send('GET', next, path, query: query);
    }
  }

  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      _checkJson(await getText(path, query));

  Future<dynamic> _change(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final base = _base ??= await _probe();
    final text = await _send(method, base, path, query: query, body: body);
    return text.isEmpty ? null : _checkJson(text);
  }

  // Sign-in. The password is sent once and never kept.

  Future<bool> quickConnectEnabled() async =>
      await get('QuickConnect/Enabled') == true;

  Future<({String secret, String code})> startQuickConnect() async {
    final result = await _change('POST', 'QuickConnect/Initiate');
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
    await _change(
      'POST',
      'Users/AuthenticateWithQuickConnect',
      body: {'Secret': secret},
    ),
  );

  Future<JellyfinSession> signIn(String user, String password) async =>
      _session(
        await _change(
          'POST',
          'Users/AuthenticateByName',
          body: {'Username': user, 'Pw': password},
        ),
      );

  Future<void> signOut() => _change('POST', 'Sessions/Logout');

  Future<void> setPlayed(String itemId, bool played) => _change(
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
  String get detail => isEpisode
      ? 'S$season • E$number${name.isEmpty ? '' : ' - $name'}'
      : '${year ?? ''}';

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

  String? provider(String name) =>
      (raw['ProviderIds'] as Map?)?[name] as String?;
}

/// Finds Jellyfin's copy of a Sonarr or Radarr title.
class WatchIndex {
  WatchIndex(this.items) {
    for (final item in items) {
      _byId[item.id] = item;
      for (final key in _keys(item.isMovie, {
        for (final source in const ['Tmdb', 'Tvdb', 'Imdb'])
          source: item.provider(source),
      })) {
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

  JellyItem? find(Media m) {
    for (final key in _keys(m.isMovie, {
      'Tmdb': '${m.tmdbId}',
      'Tvdb': '${m.tvdbId}',
      'Imdb': m.imdbId,
    })) {
      final item = _byKey[key];
      if (item != null) return item;
    }
    return null;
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
  bool get paused => session['PlayState']?['IsPaused'] == true;

  double get progress {
    final position = session['PlayState']?['PositionTicks'] as num? ?? 0;
    final length = item.raw['RunTimeTicks'] as num? ?? 0;
    return length > 0 ? (position / length).clamp(0, 1).toDouble() : 0;
  }
}
