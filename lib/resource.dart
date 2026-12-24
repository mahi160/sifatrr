import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'store.dart';

/// Server data that shows the saved copy at once and refreshes it when stale.
class Resource<T> extends ChangeNotifier {
  Resource({
    required this.store,
    required this.name,
    required this.fetch,
    required this.parse,
    this.maxAge = const Duration(minutes: 5),
  });

  final Store store;
  final String name;

  /// The server's JSON text.
  final Future<String> Function() fetch;
  final T Function(dynamic json) parse;
  final Duration maxAge;

  T? data;

  /// Why the last refresh failed; [data] may still hold an older copy.
  String? error;
  bool loading = false;
  DateTime? _updated;
  bool _restored = false;
  Future<void>? _running;

  /// Never throws; see [error].
  Future<void> load({bool force = false}) {
    final running = _running;
    if (running != null) {
      // A forced load must not settle for a request that started earlier.
      return force ? running.then((_) => load(force: true)) : running;
    }
    return _running = _load(force).whenComplete(() => _running = null);
  }

  Future<void> _load(bool force) async {
    await null; // Never notify while a widget is building.
    if (!_restored) {
      _restored = true;
      try {
        final saved = await store.read('data', name);
        if (saved != null) {
          data = parse(await decodeJson(utf8.decode(saved.bytes)));
          _updated = saved.at;
          notifyListeners();
        }
      } catch (_) {
        // A damaged or outdated copy is simply fetched again.
      }
    }
    final updated = _updated;
    if (!force &&
        updated != null &&
        DateTime.now().difference(updated) < maxAge) {
      return;
    }
    loading = true;
    notifyListeners();
    try {
      final body = await fetch();
      data = parse(await decodeJson(body));
      error = null;
      _updated = DateTime.now();
      try {
        await store.write('data', name, utf8.encode(body));
      } catch (_) {
        // Only the next start is slower.
      }
    } on FormatException {
      error = 'The server sent an answer that could not be read.';
    } catch (e) {
      error = '$e';
    }
    loading = false;
    notifyListeners();
  }
}
