import 'dart:typed_data';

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

  /// The server's JSON, as sent.
  final Future<Uint8List> Function() fetch;
  final T Function(dynamic json) parse;
  final Duration maxAge;

  T? data;

  /// Why the last refresh failed; [data] may still hold an older copy.
  String? error;
  bool loading = false;
  DateTime? _updated;
  bool _restored = false;
  Future<void>? _running;
  Future<void>? _queued;

  /// Never throws; see [error].
  Future<void> load({bool force = false}) {
    final running = _running;
    if (running == null) {
      return _running = _load(force).whenComplete(() => _running = null);
    }
    if (!force) return running;
    // A forced load must not settle for a request that started earlier, but one
    // more request serves everyone who asks meanwhile.
    return _queued ??= running.then((_) {
      _queued = null;
      return load(force: true);
    });
  }

  Future<void> _load(bool force) async {
    await null; // Never notify while a widget is building.
    if (!_restored) {
      _restored = true;
      try {
        final saved = await store.read('data', name);
        if (saved != null) {
          data = parse(await decodeJson(saved.bytes));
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
        await store.write('data', name, body);
      } catch (_) {
        // Only the next start is slower.
      }
    } on ApiException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'The server sent an answer that could not be read.';
    }
    loading = false;
    notifyListeners();
  }
}
