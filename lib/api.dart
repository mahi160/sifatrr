import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

/// Large bodies are decoded off the UI thread.
Future<dynamic> decodeJson(String body) async => body.length < 256 * 1024
    ? jsonDecode(body)
    : Isolate.run(() => jsonDecode(body));

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

class NetworkException extends ApiException {
  NetworkException(super.message);
}

String normalizeUrl(String input) {
  var url = input.trim().replaceAll(RegExp(r'/+$'), '');
  if (url.isNotEmpty && !url.contains('://')) url = 'http://$url';
  return url;
}

/// Asks every address at once and keeps the first that answers, so the same
/// settings work at home and away.
Future<String> firstAnswering(
  List<String> urls,
  Future<Object?> Function(String url) check,
) {
  final found = Completer<String>();
  Object? firstError;
  var failures = 0;
  for (final url in urls) {
    check(url).then(
      (_) {
        if (!found.isCompleted) found.complete(url);
      },
      onError: (Object e) {
        firstError ??= e;
        if (++failures == urls.length && !found.isCompleted) {
          found.completeError(firstError!);
        }
      },
    );
  }
  return found.future;
}

/// Client for the v3 API shared by Sonarr and Radarr.
class ArrClient {
  ArrClient({
    required this.name,
    required List<String> urls,
    required this.apiKey,
    required this.client,
  }) : urls = urls.map(normalizeUrl).where((u) => u.isNotEmpty).toList();

  final String name;
  final List<String> urls;
  final String apiKey;
  final http.Client client;
  String? _base;

  bool get configured => urls.isNotEmpty && apiKey.isNotEmpty;

  Future<String> _probe() => firstAnswering(
    urls,
    (url) => _send(
      'GET',
      url,
      'system/status',
      timeout: const Duration(seconds: 6),
    ).then(_decode),
  );

  Future<void> test() async {
    if (!configured) throw ApiException('Enter an address and API key.');
    _base = await _probe();
  }

  ApiException get _wrongServer => ApiException(
    'That address did not answer like $name. Check the port and URL base.',
  );

  Future<dynamic> _decode(String body) async {
    if (body.isEmpty) return null;
    try {
      return await decodeJson(body);
    } on FormatException {
      throw _wrongServer;
    }
  }

  Future<dynamic> get(String path, [Map<String, String>? query]) async =>
      _decode(await getText(path, query));

  /// The response body as sent, for saving to disk.
  Future<String> getText(String path, [Map<String, String>? query]) async {
    final base = _base ??= await _probe();
    try {
      return await _send('GET', base, path, query: query);
    } on NetworkException {
      // The phone may have changed networks: pick an address again, once.
      final next = _base = await _probe();
      return _send('GET', next, path, query: query);
    }
  }

  // Changes are never retried: a repeated POST could add a title twice.
  Future<dynamic> post(String path, Object body) => _change('POST', path, body);

  Future<dynamic> put(String path, Object body) => _change('PUT', path, body);

  Future<dynamic> delete(String path, [Map<String, String>? query]) =>
      _change('DELETE', path, null, query);

  Future<dynamic> _change(
    String method,
    String path,
    Object? body, [
    Map<String, String>? query,
  ]) async {
    final base = _base ??= await _probe();
    return _decode(await _send(method, base, path, body: body, query: query));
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
        Uri.parse('$base/api/v3/$path').replace(queryParameters: query),
      )..headers['X-Api-Key'] = apiKey;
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
        'Cannot reach $name at $base. Check the address and Tailscale.',
      );
    }
    if (res.statusCode == 401) {
      throw ApiException('$name rejected the API key.');
    }
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    // A web page instead of JSON: usually a wrong port or URL base.
    if (text.trimLeft().startsWith('<')) throw _wrongServer;
    if (res.statusCode >= 300) {
      Object? data;
      try {
        data = text.isEmpty ? null : jsonDecode(text);
      } on FormatException {
        throw _wrongServer;
      }
      final detail = switch (data) {
        [{'errorMessage': final String m}, ...] => m,
        {'message': final String m} => m,
        _ => 'HTTP ${res.statusCode}',
      };
      throw ApiException('$name: $detail');
    }
    return text;
  }
}

class Tmdb {
  Tmdb({required this.key, required this.client});

  final String key;
  final http.Client client;

  bool get configured => key.isNotEmpty;

  /// The response body, for saving to disk.
  Future<String> getText(String path, [Map<String, String>? query]) async {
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
    return utf8.decode(res.bodyBytes);
  }

  /// Sonarr looks shows up by TVDB id, TMDB lists only give their own.
  Future<int?> tvdbId(int tmdbId) async =>
      (jsonDecode(await getText('tv/$tmdbId/external_ids')) as Map)['tvdb_id']
          as int?;
}
