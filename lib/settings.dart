import 'dart:convert';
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

  /// Everything in one entry, so a save is never half done. 0.3.0 kept an entry
  /// per key, which is read until the first save.
  static const _snapshot = 'settings';
  static const _version = 1;

  static Future<void>? _saving;

  static Future<Settings> load() async {
    final saved = await _storage.read(key: _snapshot);
    final settings = Settings(
      saved != null
          ? _parse(saved)
          : {for (final key in keys) key: await _storage.read(key: key) ?? ''},
    );
    // Jellyfin ties a sign-in to the device that made it.
    if (settings['deviceId'].isEmpty) {
      settings.values['deviceId'] = _newDeviceId();
      await settings.save();
    }
    return settings;
  }

  static Map<String, String> _parse(String body) {
    if (jsonDecode(body) case {
      'version': _version,
      'values': final Map<String, dynamic> values,
    }) {
      return {for (final key in keys) key: values[key] as String? ?? ''};
    }
    throw const FormatException('Not saved settings.');
  }

  static String _newDeviceId() {
    final random = Random.secure();
    final id = List.generate(16, (_) => random.nextInt(16).toRadixString(16));
    return 'trakrr-${id.join()}';
  }

  /// Erases what cannot be read, only when the user asks for it.
  static Future<Settings> reset() async {
    await _storage.deleteAll();
    final settings = Settings({'deviceId': _newDeviceId()});
    await settings.save();
    return settings;
  }

  /// One at a time, in the order asked.
  Future<void> save() async {
    final body = jsonEncode({
      'version': _version,
      'values': {for (final key in keys) key: this[key]},
    });
    while (_saving != null) {
      try {
        await _saving;
      } catch (_) {
        // Its own caller hears of it.
      }
    }
    final write = _saving = _storage.write(key: _snapshot, value: body);
    try {
      await write;
    } finally {
      _saving = null;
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
