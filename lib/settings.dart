import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _storage = FlutterSecureStorage();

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
    'jellyfinUrl',
    'jellyfinAltUrl',
    'jellyfinToken',
    'jellyfinUserId',
    'jellyfinUser',
    'deviceId',
  ];

  final Map<String, String> values;

  String operator [](String key) => values[key] ?? '';

  static Future<Settings> load() async {
    final values = {
      for (final key in keys) key: await _storage.read(key: key) ?? '',
    };
    // Jellyfin ties a sign-in to the device that made it.
    if (values['deviceId']!.isEmpty) {
      final random = Random.secure();
      final id = List.generate(16, (_) => random.nextInt(16).toRadixString(16));
      values['deviceId'] = 'sifatrr-${id.join()}';
      await _storage.write(key: 'deviceId', value: values['deviceId']);
    }
    return Settings(values);
  }

  Future<void> save() async {
    for (final key in keys) {
      await _storage.write(key: key, value: this[key]);
    }
  }
}

/// The quality profile and folder used last time, per server.
Future<({int? profile, String? folder})> lastChoice(String server) async => (
  profile: int.tryParse(await _storage.read(key: '${server}Profile') ?? ''),
  folder: await _storage.read(key: '${server}Folder'),
);

Future<void> saveChoice(String server, int profile, String folder) async {
  await _storage.write(key: '${server}Profile', value: '$profile');
  await _storage.write(key: '${server}Folder', value: folder);
}
