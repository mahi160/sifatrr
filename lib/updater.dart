import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'store.dart';

const _repo = 'mahi160/trakrr';

/// True when [a] is a later `major.minor.patch` than [b].
bool isNewer(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('+').first.split('.')) int.tryParse(p) ?? 0,
  ];
  final left = parts(a), right = parts(b);
  for (var i = 0; i < left.length || i < right.length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l > r;
  }
  return false;
}

/// Finds newer releases on GitHub, downloads them and opens the installer.
class Updater extends ChangeNotifier {
  Updater({required this.client, required this.store, required this.version});

  static const channel = MethodChannel('trakrr/update');

  final http.Client client;
  final Store store;

  /// The installed version.
  final String version;

  String? available;
  Uri? _apk;
  int? _size;

  /// 0 to 1 while downloading.
  double? progress;
  String? error;
  DateTime? _checked;

  /// Returns a sentence for the user; only [manual] checks ignore the
  /// six-hour pause between automatic ones.
  Future<String> check({bool manual = false}) async {
    final last = _checked;
    if (!manual &&
        last != null &&
        DateTime.now().difference(last) < const Duration(hours: 6)) {
      return '';
    }
    try {
      final response = await client
          .get(Uri.https('api.github.com', '/repos/$_repo/releases/latest'))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 404) return 'No releases yet.';
      if (response.statusCode != 200) {
        return 'GitHub did not answer (HTTP ${response.statusCode}).';
      }
      final release = jsonDecode(response.body) as Map<String, dynamic>;
      _checked = DateTime.now();
      final tag = (release['tag_name'] as String).replaceFirst('v', '');
      final apk = (release['assets'] as List)
          .cast<Map<String, dynamic>>()
          .where((a) => (a['name'] as String).endsWith('.apk'))
          .firstOrNull;
      if (apk == null || !isNewer(tag, version)) {
        // Frees the download of the version now installed.
        unawaited(store.clear('updates').catchError((Object _) {}));
        return 'You have the latest version.';
      }
      available = tag;
      _size = apk['size'] as int?;
      _apk = Uri.parse(apk['browser_download_url'] as String);
      notifyListeners();
      return 'Version $tag is available.';
    } catch (_) {
      return 'Cannot reach GitHub.';
    }
  }

  Future<void> install() async {
    final url = _apk;
    if (url == null || progress != null) return;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      final key = 'trakrr-$available.apk';
      // Kept from an earlier try, e.g. before installs were allowed.
      final saved = await store.read('updates', key);
      if (saved == null || !_complete(saved.bytes.length)) {
        await _download(url, key);
      }
      await channel.invokeMethod('install', store.path('updates', key));
    } catch (e) {
      error = 'Update failed. Try again.';
    }
    progress = null;
    notifyListeners();
  }

  /// Whether [length] is what GitHub says the APK weighs.
  bool _complete(int length) => _size == null || length == _size;

  Future<void> _download(Uri url, String key) async {
    final response = await client
        .send(http.Request('GET', url))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final total = response.contentLength ?? 0;
    final bytes = BytesBuilder(copy: false);
    var shown = 0.0;
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      bytes.add(chunk);
      if (total > 0 && bytes.length / total - shown >= 0.02) {
        shown = progress = bytes.length / total;
        notifyListeners();
      }
    }
    if (total > 0 && bytes.length != total || !_complete(bytes.length)) {
      throw http.ClientException('Incomplete download');
    }
    await store.clear('updates');
    await store.write('updates', key, bytes.takeBytes());
  }
}
