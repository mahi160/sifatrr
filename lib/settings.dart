import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'api.dart';

/// Addresses and keys, kept in the Android keystore-backed storage.
class Settings {
  Settings(this.values);

  static const keys = [
    'sonarrUrl',
    'sonarrAltUrl',
    'sonarrKey',
    'radarrUrl',
    'radarrAltUrl',
    'radarrKey',
    'tmdbKey',
  ];
  static const _storage = FlutterSecureStorage();

  final Map<String, String> values;

  String operator [](String key) => values[key] ?? '';

  static Future<Settings> load() async => Settings({
    for (final key in keys) key: await _storage.read(key: key) ?? '',
  });

  Future<void> save() async {
    for (final key in keys) {
      await _storage.write(key: key, value: this[key]);
    }
  }
}

class Services {
  Services(Settings s, http.Client client)
    : sonarr = ArrClient(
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

  ArrClient arr({required bool movies}) => movies ? radarr : sonarr;
}
