import 'dart:async';
import 'dart:convert';
import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'diagnostics.dart';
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

/// The one APK of a release that is wanted: release.sh uploads arm64 only,
/// under this name.
String apkName(String version) => 'trakrr-$version.apk';

const _noApk = {Abi.androidArm, Abi.androidIA32, Abi.androidX64};

typedef _Offer = ({String version, Uri url, int? size, String? sha256});

/// Finds newer releases on GitHub, downloads them and opens the installer.
class Updater extends ChangeNotifier {
  Updater({
    required this.client,
    required this.store,
    required this.version,
    this.now = DateTime.now,
    Abi? abi,
  }) : abi = abi ?? Abi.current();

  static const channel = MethodChannel('trakrr/update');

  final http.Client client;
  final Store store;

  /// The installed version.
  final String version;
  final DateTime Function() now;

  /// What this build of the app runs as.
  final Abi abi;

  _Offer? _offer;

  /// What is being installed, which a later check must not change.
  _Offer? _installing;

  String? get available => (_installing ?? _offer)?.version;

  /// 0 to 1 while downloading.
  double? progress;
  String? error;
  DateTime? _checked;
  int _checks = 0;
  Future<String>? _latest;

  /// Returns a sentence for the user; only [manual] checks ignore the
  /// six-hour pause between automatic ones.
  Future<String> check({bool manual = false}) {
    final last = _checked;
    if (!manual && last != null) {
      final age = now().difference(last);
      // A clock set back must not stop the checks.
      if (!age.isNegative && age < const Duration(hours: 6)) {
        return Future.value('');
      }
    }
    return _latest = _check(++_checks, manual);
  }

  Future<String> _check(int request, bool manual) async {
    try {
      final response = await client
          .get(Uri.https('api.github.com', '/repos/$_repo/releases/latest'))
          .timeout(const Duration(seconds: 15));
      // Overtaken: the later check has the say.
      if (request != _checks) return await _latest!;
      if (response.statusCode == 404) {
        _replace(null);
        return 'No releases yet.';
      }
      if (response.statusCode != 200) {
        return 'GitHub did not answer (HTTP ${response.statusCode}).';
      }
      final release = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = (release['tag_name'] as String).replaceFirst('v', '');
      if (!isNewer(tag, version)) {
        _checked = now();
        _replace(null);
        // Frees the download of the version now installed.
        if (_installing == null) {
          unawaited(store.clear('updates').catchError((Object _) {}));
        }
        return 'You have the latest version.';
      }
      final apk = _noApk.contains(abi)
          ? null
          : (release['assets'] as List)
                .cast<Map<String, dynamic>>()
                .where((a) => a['name'] == apkName(tag))
                .firstOrNull;
      if (apk == null) {
        _checked = now();
        _replace(null);
        return 'Version $tag has no download for this phone.';
      }
      final digest = apk['digest'] as String?;
      final offer = (
        version: tag,
        url: Uri.parse(apk['browser_download_url'] as String),
        size: apk['size'] as int?,
        sha256: digest != null && digest.startsWith('sha256:')
            ? digest.substring('sha256:'.length)
            : null,
      );
      // With nothing to check it against, asking again fetches it again.
      if (manual && offer.sha256 == null && _installing == null) {
        await store.clear('updates').catchError((Object _) {});
        if (request != _checks) return await _latest!;
      }
      _checked = now();
      _replace(offer);
      return 'Version $tag is available.';
    } catch (e) {
      diagnose('update check', e);
      return 'Cannot reach GitHub.';
    }
  }

  void _replace(_Offer? offer) {
    if (offer == _offer) return;
    _offer = offer;
    error = null;
    notifyListeners();
  }

  Future<void> install() async {
    final offer = _offer;
    if (offer == null || progress != null) return;
    _installing = offer;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      final key = apkName(offer.version);
      final path = store.path('updates', key);
      // Kept from an earlier try, e.g. before installs were allowed.
      final saved = await store.length('updates', key);
      if (saved == null ||
          !_complete(offer, saved) ||
          !await _intact(offer, path)) {
        await _download(offer, key);
        if (!await _intact(offer, path)) {
          await store.clear('updates');
          throw const FormatException('Damaged download.');
        }
      }
      await channel.invokeMethod('install', path);
    } catch (e) {
      diagnose('update install', e);
      error = 'Update failed. Try again.';
    }
    _installing = null;
    progress = null;
    notifyListeners();
  }

  /// Whether [length] is what GitHub says the APK weighs.
  static bool _complete(_Offer offer, int length) =>
      offer.size == null || length == offer.size;

  /// Whether the file holds what GitHub says it should; Android does the sums.
  static Future<bool> _intact(_Offer offer, String path) async =>
      offer.sha256 == null ||
      await channel.invokeMethod<String>('sha256', path) == offer.sha256;

  Future<void> _download(_Offer offer, String key) async {
    final response = await client
        .send(http.Request('GET', offer.url))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final total = response.contentLength ?? 0;
    // Checked as it passes: failing the stream keeps the file from being used.
    Stream<List<int>> checked() async* {
      var received = 0;
      var shown = 0.0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        received += chunk.length;
        yield chunk;
        if (total > 0 && received / total - shown >= 0.02) {
          shown = progress = received / total;
          notifyListeners();
        }
      }
      if (total > 0 && received != total || !_complete(offer, received)) {
        throw http.ClientException('Incomplete download');
      }
    }

    // Older downloads go first, which also makes room.
    await store.clear('updates');
    await store.save('updates', key, checked());
  }
}
