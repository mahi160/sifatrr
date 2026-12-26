import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'diagnostics.dart';
import 'store.dart';

/// Server data that shows the saved copy at once and refreshes it when stale.
class Resource<T> extends ChangeNotifier {
  Resource({
    required this.store,
    required this.name,
    required this.fetch,
    required this.parse,
    this.maxAge = const Duration(minutes: 5),
    this.now = DateTime.now,
  });

  final Store store;
  final String name;

  /// The server's JSON, as sent.
  final Future<Uint8List> Function() fetch;
  final T Function(dynamic json) parse;
  final Duration maxAge;

  /// The clock [maxAge] is measured by.
  final DateTime Function() now;

  T? data;

  /// Why the last refresh failed; [data] may still hold an older copy.
  String? error;
  bool loading = false;
  DateTime? _updated;

  /// When [data] was fetched.
  DateTime? get updated => _updated;
  bool _restored = false;
  Future<void>? _running;
  Future<void>? _queued;
  bool _expired = false;

  /// Successful fetches so far, to tell a new list from the one already held.
  int fetches = 0;

  /// Whether [load] has ever run.
  bool get started => _restored;
  bool get expired => _expired;

  /// Whether anything on screen, or the app itself, is following it.
  bool get listened => hasListeners;

  /// What is held is out of date: fetched now if on screen, else at the next
  /// [load], however recent it is.
  void expire() {
    _expired = true;
    if (hasListeners) load(force: true);
  }

  /// Shows what is known to have changed, until a fetch succeeds.
  void amend(T value) {
    data = value;
    _expired = true;
    notifyListeners();
  }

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
      } catch (e) {
        // A damaged or outdated copy is simply fetched again.
        diagnose('cache read', e);
      }
    }
    final updated = _updated;
    if (!force && !_expired && updated != null) {
      final age = now().difference(updated);
      // Negative when the clock was set back: how old it is, is unknown.
      if (!age.isNegative && age < maxAge) return;
    }
    loading = true;
    // Cleared before, so that expiring during the fetch is not lost.
    final wasExpired = _expired;
    _expired = false;
    notifyListeners();
    try {
      final body = await fetch();
      data = parse(await decodeJson(body));
      error = null;
      fetches++;
      _updated = now();
      try {
        await store.write('data', name, body);
      } catch (e) {
        // Only the next start is slower.
        diagnose('cache write', e);
      }
    } on ApiException catch (e) {
      diagnose('refresh', e);
      _expired |= wasExpired;
      error = e.message;
    } catch (e) {
      diagnose('refresh', e);
      _expired |= wasExpired;
      error = 'The server sent an answer that could not be read.';
    }
    loading = false;
    notifyListeners();
  }
}
