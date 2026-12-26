import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

dynamic _parse(Uint8List bytes) =>
    const Utf8Decoder(allowMalformed: true)
        .fuse(const JsonDecoder())
        .convert(bytes);

/// Large bodies are decoded off the UI thread.
Future<dynamic> decodeJson(Uint8List bytes) async => bytes.length < 256 * 1024
    ? _parse(bytes)
    : Isolate.run(() => _parse(bytes));

class ApiException implements Exception {
  ApiException(this.message, {this.status});
  final String message;

  /// The HTTP status, when the server answered with one.
  final int? status;
  @override
  String toString() => message;
}

class NetworkException extends ApiException {
  NetworkException(super.message);
}

/// Something answered, but not the server that was expected.
class WrongServerException extends ApiException {
  WrongServerException(String name, {super.status})
    : super(
        'That address did not answer like $name. Check the port and URL base.',
      );
}

String normalizeUrl(String input) {
  var url = input.trim().replaceAll(RegExp(r'/+$'), '');
  if (url.isNotEmpty && !url.contains('://')) url = 'http://$url';
  return url;
}

/// What is wrong with an address as typed; null when it can be used or is empty.
String? urlProblem(String input) {
  final url = normalizeUrl(input);
  if (url.isEmpty) return null;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      url.contains(RegExp(r'\s')) ||
      // A scheme typed without its host.
      url.startsWith(RegExp('http://https?:')) ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
    return 'Enter an address like 192.168.1.10:8989 or '
        'https://example.com/sonarr.';
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return 'Use http:// or https://.';
  }
  if (uri.userInfo.isNotEmpty) {
    return 'Leave the user name and password out of the address.';
  }
  if (uri.hasQuery || uri.hasFragment) {
    return 'Leave out “?”, “#” and what follows them.';
  }
  return null;
}

/// Whether what is sent to [url] is encrypted: by HTTPS, or by Tailscale.
bool isEncrypted(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final host = uri.host;
  if (uri.scheme == 'https' || host.endsWith('.ts.net')) return true;
  if (host.startsWith('fd7a:115c:a1e0:')) return true;
  // Tailscale's addresses are 100.64.0.0/10.
  final parts = host.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.contains(null)) return false;
  return parts[0] == 100 && parts[1]! >= 64 && parts[1]! < 128;
}

/// Asks every address at once and keeps the first that answers, except that a
/// plain one waits [patience] for an encrypted one to answer too.
Future<String> _choose(
  List<String> urls,
  Future<void> Function(String url) check, {
  Duration patience = const Duration(milliseconds: 1500),
}) {
  final found = Completer<String>();
  var pending = urls.length;
  var encryptedPending = urls.where(isEncrypted).length;
  String? plain;
  Object? firstError;
  Timer? timer;
  void choose(String url) {
    if (found.isCompleted) return;
    timer?.cancel();
    found.complete(url);
  }

  for (final url in urls) {
    final encrypted = isEncrypted(url);
    check(url)
        .then(
          (_) {
            if (encrypted) return choose(url);
            plain ??= url;
            if (!found.isCompleted) {
              timer ??= Timer(patience, () => choose(plain!));
            }
          },
          onError: (Object e) {
            firstError ??= e;
          },
        )
        .then((_) {
          pending--;
          if (encrypted) encryptedPending--;
          // Nothing better is coming.
          if (plain != null && encryptedPending == 0) choose(plain!);
          if (pending == 0 && !found.isCompleted) {
            found.completeError(firstError!);
          }
        });
  }
  return found.future;
}

/// A server with more than one address, so the same settings work at home and
/// away.
abstract class Server {
  Server({
    required this.name,
    required List<String> urls,
    required this.client,
    this.now = DateTime.now,
  }) : urls = urls.map(normalizeUrl).where((u) => u.isNotEmpty).toList();

  final String name;
  final List<String> urls;
  final http.Client client;
  final DateTime Function() now;

  /// Sent with every request except the one that looks for the server.
  Map<String, String> get credentials;

  /// What comes before every API path.
  String get root => '';

  /// A path that answers without credentials, so they are only ever sent to
  /// something that looks like the right server.
  String get probePath;
  bool isProbeAnswer(Object? json);

  String get rejected;

  String? _base;
  String? _last;
  DateTime? _unreachable;
  Future<String>? _probing;

  /// Counts [reconnect]s, to tell answers from an earlier network apart.
  int _network = 0;

  /// Which server the settings point at, however its addresses are ordered.
  String get identity => ([...urls]..sort()).join(',');

  /// The address in use, or the best guess while none has answered.
  String get base => _base ?? _last ?? urls.first;

  /// Picks an address again before the next request, because the phone may have
  /// changed networks.
  void reconnect() {
    _last = _base ?? _last;
    _base = null;
    _probing = null;
    _unreachable = null;
    _network++;
  }

  /// No address answered a moment ago, so searches need not wait to find out.
  bool get recentlyUnreachable {
    final since = _unreachable;
    if (since == null) return false;
    final age = now().difference(since);
    return !age.isNegative && age < const Duration(seconds: 30);
  }

  /// The address that answers.
  Future<String> address() {
    final known = _base;
    if (known != null) return Future.value(known);
    return _probing ??= _look();
  }

  Future<String> _look() async {
    final network = _network;
    try {
      final url = await _probe();
      if (network == _network) {
        _base = url;
        _unreachable = null;
        return url;
      }
    } on ApiException {
      if (network == _network) {
        _unreachable = now();
        rethrow;
      }
    } finally {
      if (network == _network) _probing = null;
    }
    // Found on a network since left: nothing is to be sent there.
    return address();
  }

  Future<String> _probe() async {
    if (urls.isEmpty) throw ApiException('Set up $name in Settings first.');
    return _choose(urls, (url) async {
      final answer = await _decode(
        await _send(
          'GET',
          url,
          probePath,
          signed: false,
          timeout: const Duration(seconds: 6),
        ),
      );
      if (!isProbeAnswer(answer)) throw WrongServerException(name);
    });
  }

  /// The response body as sent, for saving to disk.
  Future<Uint8List> getBytes(
    String path, [
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  ]) async {
    final network = _network;
    String? url;
    try {
      url = await address();
      return await _send(
        'GET',
        url,
        '$root$path',
        query: query,
        timeout: timeout,
      );
    } on ApiException catch (e) {
      if (e is! NetworkException && e is! WrongServerException) rethrow;
      // No address answered, and the phone is still on the same network.
      if (url == null && network == _network) rethrow;
      // Try once more, with whichever address answers now.
      if (network == _network) reconnect();
      return _send(
        'GET',
        await address(),
        '$root$path',
        query: query,
        timeout: timeout,
      );
    }
  }

  Future<dynamic> get(
    String path, [
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  ]) async => _decode(await getBytes(path, query, timeout));

  /// Changes are never retried: a repeated POST could add a title twice.
  Future<dynamic> change(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final url = await address();
    try {
      return await _decode(
        await _send(
          method,
          url,
          '$root$path',
          query: query,
          body: body,
          timeout: timeout,
        ),
      );
    } on NetworkException {
      reconnect();
      rethrow;
    }
  }

  Future<dynamic> _decode(Uint8List bytes) async {
    if (bytes.isEmpty) return null;
    try {
      return await decodeJson(bytes);
    } on FormatException {
      throw WrongServerException(name);
    }
  }

  Future<Uint8List> _send(
    String method,
    String url,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool signed = true,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final int status;
    final Uint8List bytes;
    try {
      final request =
          http.Request(
              method,
              Uri.parse('$url/$path').replace(queryParameters: query),
            )
            // A redirect would carry the API key to wherever it points.
            ..followRedirects = false;
      if (signed) request.headers.addAll(credentials);
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await client.send(request).timeout(timeout);
      status = response.statusCode;
      // A big library on a slow link takes longer to arrive than to start.
      bytes = await response.stream.toBytes().timeout(timeout * 4);
    } catch (_) {
      throw NetworkException(
        'Cannot reach $name at $url. Check the address and Tailscale.',
      );
    }
    if (status == 401) throw ApiException(rejected, status: status);
    // A redirect or web page instead of JSON: usually a wrong port or URL base.
    if (status >= 300 && status < 400 || _isPage(bytes)) {
      throw WrongServerException(name, status: status);
    }
    if (status >= 300) {
      Object? answer;
      try {
        answer = await _decode(bytes);
      } on WrongServerException {
        // A server that failed or is busy may say so in plain text.
        if (status != 500 && status != 429) {
          throw WrongServerException(name, status: status);
        }
      }
      final detail = switch (answer) {
        [{'errorMessage': final String m}, ...] => m,
        {'message': final String m} => m,
        _ => 'HTTP $status',
      };
      throw ApiException('$name: $detail', status: status);
    }
    return bytes;
  }

  static bool _isPage(Uint8List bytes) {
    for (final byte in bytes) {
      // Skip leading white space.
      if (byte > 0x20) return byte == 0x3C;
    }
    return false;
  }
}

/// Client for the v3 API shared by Sonarr and Radarr.
class ArrClient extends Server {
  ArrClient({
    required super.name,
    required super.urls,
    required this.apiKey,
    required super.client,
    super.now,
  });

  final String apiKey;

  bool get configured => urls.isNotEmpty && apiKey.isNotEmpty;

  @override
  Map<String, String> get credentials => {'X-Api-Key': apiKey};
  @override
  String get root => 'api/v3/';
  @override
  String get probePath => 'ping';
  @override
  bool isProbeAnswer(Object? json) => json is Map && json['status'] == 'OK';
  @override
  String get rejected => '$name rejected the API key.';

  /// Checks the address, the key and that this is the app it claims to be.
  Future<void> test() async {
    if (!configured) throw ApiException('Enter an address and API key.');
    final status = await get('system/status');
    if (status is! Map || status['appName'] != name) {
      throw WrongServerException(name);
    }
  }

  Future<dynamic> post(String path, Object body) =>
      change('POST', path, body: body);

  Future<dynamic> put(String path, Object body) =>
      change('PUT', path, body: body);

  Future<dynamic> delete(
    String path, [
    Map<String, String>? query,
    Object? body,
  ]) => change('DELETE', path, query: query, body: body);
}

class Tmdb {
  Tmdb({required this.key, required this.client});

  final String key;
  final http.Client client;

  bool get configured => key.isNotEmpty;

  /// The response body, for saving to disk.
  Future<Uint8List> getBytes(String path, [Map<String, String>? query]) async {
    // TMDB issues both a short API key and a long "read access token".
    final isToken = key.startsWith('eyJ');
    final uri = Uri.https('api.themoviedb.org', '/3/$path', {
      ...?query,
      if (!isToken) 'api_key': key,
    });
    final http.Response res;
    try {
      res = await client
          .get(uri, headers: {if (isToken) 'Authorization': 'Bearer $key'})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw NetworkException('Cannot reach TMDB.');
    }
    if (res.statusCode == 401) throw ApiException('TMDB rejected the key.');
    if (res.statusCode != 200) {
      throw ApiException('TMDB: HTTP ${res.statusCode}');
    }
    return res.bodyBytes;
  }

  /// Sonarr looks shows up by TVDB id, TMDB lists only give their own.
  Future<int?> tvdbId(int tmdbId) async =>
      (await decodeJson(await getBytes('tv/$tmdbId/external_ids'))
              as Map)['tvdb_id']
          as int?;
}
