import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'resource.dart';
import 'theme.dart';

/// Shows the saved copy of [resources] at once, refreshes what is stale and
/// reloads all on pull. [builder] must return something scrollable.
class Synced extends StatefulWidget {
  const Synced({
    super.key,
    required this.resources,
    required this.builder,
    this.local = const [],
    this.onRefresh,
  });

  final List<Resource<Object?>> resources;
  final Widget Function(BuildContext context, List<String> errors) builder;

  /// Shown above the loading or error state while nothing has arrived.
  final List<Widget> local;

  /// What else a pull or a retry fetches again.
  final Future<void> Function()? onRefresh;

  @override
  State<Synced> createState() => _SyncedState();
}

class _SyncedState extends State<Synced> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(Synced old) {
    super.didUpdateWidget(old);
    // Another list may be the same length, e.g. one server swapped for another.
    if (!listEquals(old.resources, widget.resources)) _load();
  }

  void _load() {
    for (final resource in widget.resources) {
      resource.load();
    }
  }

  Future<void> _reload() => Future.wait([
    for (final r in widget.resources) r.load(force: true),
    ?widget.onRefresh?.call(),
  ]);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(widget.resources),
      builder: (context, _) {
        final resources = widget.resources;
        final errors = {for (final r in resources) ?r.error}.toList();
        if (resources.isNotEmpty && resources.every((r) => r.data == null)) {
          final waiting =
              resources.any((r) => r.loading) ||
              !resources.every((r) => r.error != null);
          final state = waiting
              ? const Center(child: CircularProgressIndicator())
              : Message(
                  errors.join('\n'),
                  action: FilledButton(
                    onPressed: _reload,
                    child: const Text('Try again'),
                  ),
                );
          if (widget.local.isEmpty) return state;
          return ListView(
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16,
            ),
            children: [
              ...widget.local,
              Padding(padding: const EdgeInsets.only(top: 16), child: state),
            ],
          );
        }
        final first = resources.any((r) => r.data == null && r.loading);
        return Stack(
          children: [
            RefreshIndicator(
              onRefresh: _reload,
              child: widget.builder(context, errors),
            ),
            if (first) const LinearProgressIndicator(minHeight: 2),
          ],
        );
      },
    );
  }
}

/// Loading and error states around one request that is not saved.
class Loader<T> extends StatefulWidget {
  const Loader({
    super.key,
    required this.load,
    required this.builder,
    this.waiting,
  });

  final Future<T> Function() load;

  /// Explains a long wait.
  final String? waiting;
  final Widget Function(BuildContext context, T data) builder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  void _retry() {
    final next = widget.load();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: _future,
      builder: (context, snapshot) {
        // A retry still carries the old error until it finishes.
        if (snapshot.connectionState != ConnectionState.done) {
          final waiting = widget.waiting;
          return waiting == null
              ? const Center(child: CircularProgressIndicator())
              : Message(waiting, action: const CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Message(
            '${snapshot.error}',
            action: FilledButton(
              onPressed: _retry,
              child: const Text('Try again'),
            ),
          );
        }
        return widget.builder(context, snapshot.data as T);
      },
    );
  }
}

class Message extends StatelessWidget {
  const Message(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    // Scrolls when long, and shrinks to fit inside something that scrolls.
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 15),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class Errors extends StatelessWidget {
  const Errors(this.errors, {super.key});

  final Iterable<String> errors;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final error in errors)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// The changes a page makes on a server: one at a time, and reported even if
/// the page has closed meanwhile.
class Changes extends ChangeNotifier {
  late ScaffoldMessengerState messenger;
  bool busy = false;

  /// What the running change is about, to mark it on the page.
  Object? item;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _setBusy(bool value) {
    busy = value;
    if (!value) item = null;
    if (!_disposed) notifyListeners();
  }

  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Runs [change] unless one is already running. [showError] may show a
  /// failure in place, returning false to leave it to the snack bar.
  Future<bool> run(
    Future<void> Function() change, {
    String? done,
    bool Function(String error)? showError,
    Object? item,
  }) async {
    if (busy) return false;
    this.item = item;
    _setBusy(true);
    try {
      await change();
    } catch (e) {
      _setBusy(false);
      if (!(showError?.call('$e') ?? false)) say('$e');
      return false;
    }
    _setBusy(false);
    if (done != null) say(done);
    return true;
  }
}

/// Calls [poll] regularly while the widget's page is on screen.
mixin Polling<T extends StatefulWidget> on State<T> {
  Duration get every;

  /// False while hidden in a way the route cannot tell, such as in a tab.
  bool get shown => true;

  /// Must handle its own errors.
  Future<void> poll();

  Timer? _timer;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    pollNow();
    _timer = Timer.periodic(every, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (shown &&
          (state == null || state == AppLifecycleState.resumed) &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        pollNow();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> pollNow() async {
    if (_polling) return;
    _polling = true;
    try {
      await poll();
    } finally {
      _polling = false;
    }
  }
}

/// Runs [action], saying why when it fails.
Future<void> report(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
  }
}

/// Opens [uri] in another app, saying so when nothing can.
Future<void> openLink(BuildContext context, Uri uri) async {
  final messenger = ScaffoldMessenger.of(context);
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Reported below.
  }
  if (!opened) {
    messenger.showSnackBar(
      SnackBar(content: Text('Nothing could open ${uri.host}.')),
    );
  }
}
