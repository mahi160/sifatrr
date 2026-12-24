import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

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

  /// Asks every address at once and keeps the first that answers, so the
  /// same settings work at home and away.
  Future<String> _probe() {
    final found = Completer<String>();
    Object? firstError;
    var failures = 0;
    for (final url in urls) {
      _send(
        'GET',
        url,
        'system/status',
        timeout: const Duration(seconds: 6),
      ).then(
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

  Future<void> test() async {
    if (!configured) throw ApiException('Enter an address and API key.');
    _base = await _probe();
  }

  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    final base = _base ??= await _probe();
    try {
      return await _send('GET', base, path, query: query);
    } on NetworkException {
      // The phone may have changed networks: pick an address again, once.
      final next = _base = await _probe();
      return _send('GET', next, path, query: query);
    }
  }

  /// Never retried: a repeated POST could add the same title twice.
  Future<dynamic> post(String path, Object body) async {
    final base = _base ??= await _probe();
    return _send('POST', base, path, body: body);
  }

  Future<dynamic> _send(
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
    final dynamic data;
    try {
      data = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      throw ApiException(
        'That address did not answer like $name. Check the port and URL base.',
      );
    }
    if (res.statusCode >= 300) {
      final detail = switch (data) {
        [{'errorMessage': final String m}, ...] => m,
        {'message': final String m} => m,
        _ => 'HTTP ${res.statusCode}',
      };
      throw ApiException('$name: $detail');
    }
    return data;
  }
}

class Tmdb {
  Tmdb({required this.key, required this.client});

  final String key;
  final http.Client client;

  bool get configured => key.isNotEmpty;

  Future<Map<String, dynamic>> _get(String path) async {
    // TMDB issues both a short API key and a long "read access token".
    final isToken = key.startsWith('eyJ');
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/$path',
      isToken ? null : {'api_key': key},
    );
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
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> trending({required bool movies}) async {
    final data = await _get('trending/${movies ? 'movie' : 'tv'}/week');
    return (data['results'] as List).cast<Map<String, dynamic>>();
  }

  /// Sonarr looks shows up by TVDB id, TMDB trending only gives its own.
  Future<int?> tvdbId(int tmdbId) async =>
      (await _get('tv/$tmdbId/external_ids'))['tvdb_id'] as int?;
}
