import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'data.dart';
import 'device.dart';
import 'diagnostics.dart';
import 'images.dart';
import 'marks.dart';
import 'media.dart';
import 'models.dart';
import 'queue.dart';
import 'screens/details.dart';
import 'screens/discover.dart';
import 'screens/home.dart';
import 'screens/library.dart';
import 'screens/onboarding.dart';
import 'screens/search.dart';
import 'screens/settings_screen.dart';
import 'settings.dart';
import 'store.dart';
import 'theme.dart';
import 'updater.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = FileStore(await getApplicationCacheDirectory());
  final info = await PackageInfo.fromPlatform();
  unawaited(store.trim('images', 200 << 20));
  unawaited(store.trim('data', 30 << 20));
  runApp(
    TrakrrApp(
      client: newClient(),
      store: store,
      queueStore: await queueStore(),
      device: AndroidDevice(),
      version: info.version,
    ),
  );
}

class TrakrrApp extends StatefulWidget {
  const TrakrrApp({
    super.key,
    required this.client,
    required this.store,
    required this.queueStore,
    required this.device,
    required this.version,
    this.now = DateTime.now,
  });

  final http.Client client;
  final Store store;
  final QueueStore queueStore;
  final Device device;
  final String version;
  final DateTime Function() now;

  @override
  State<TrakrrApp> createState() => _TrakrrAppState();
}

class _TrakrrAppState extends State<TrakrrApp> {
  // Above the navigator, so pushed pages see these too.
  final _marks = ValueNotifier(Marks.empty);
  final _opening = ValueNotifier(false);
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void dispose() {
    _marks.dispose();
    _opening.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Images(
      store: widget.store,
      client: widget.client,
      child: Marked(
        notifier: _marks,
        child: MaterialApp(
          title: 'Trakrr',
          theme: buildTheme(),
          scaffoldMessengerKey: _messenger,
          builder: (context, child) => AnnotatedRegion(
            value: SystemUiOverlayStyle.light.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.light,
              systemNavigationBarContrastEnforced: false,
            ),
            child: Stack(
              children: [
                child!,
                // Looking a title up can take a while, from any page.
                Positioned(
                  left: 0,
                  right: 0,
                  top: MediaQuery.paddingOf(context).top,
                  child: ValueListenableBuilder(
                    valueListenable: _opening,
                    builder: (context, opening, _) => opening
                        ? const LinearProgressIndicator()
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
          home: Shell(
            client: widget.client,
            store: widget.store,
            queueStore: widget.queueStore,
            device: widget.device,
            version: widget.version,
            now: widget.now,
            marks: _marks,
            opening: _opening,
            messenger: _messenger,
          ),
        ),
      ),
    );
  }
}

/// The most releases of one day the widget can show.
const _perDay = 12;

const _discover = 1, _library = 2, _settingsTab = 3, _search = 4;

class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.client,
    required this.store,
    required this.queueStore,
    required this.device,
    required this.version,
    required this.now,
    required this.marks,
    required this.opening,
    required this.messenger,
  });

  final http.Client client;
  final Store store;
  final QueueStore queueStore;
  final Device device;
  final String version;
  final DateTime Function() now;
  final ValueNotifier<Marks> marks;
  final ValueNotifier<bool> opening;
  final GlobalKey<ScaffoldMessengerState> messenger;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  /// An event each time Android gains or loses a network, VPNs included.
  static const _networks = EventChannel('trakrr/network');
  StreamSubscription<Object?>? _networkChanges;
  Settings? _settings;
  Services? _services;
  // The settings could not be read, which is not the same as having none.
  bool _unreadable = false;
  // Counts changes of tab and of settings, to drop what they have overtaken.
  int _moves = 0;
  late final _updater = Updater(
    client: widget.client,
    store: widget.store,
    version: widget.version,
    now: widget.now,
  );
  int _tab = 0;
  // Tabs are built on first visit, so nothing loads before it is needed.
  final _visited = {0};
  // Bumping this rebuilds the tabs around new settings.
  int _version = 0;
  late final _queue = AddQueue(widget.queueStore);

  /// What the marks and the widget are built from.
  Listenable? _sources;
  Timer? _sender;
  int _pending = 0;
  // What was last seen waiting, by name, and whether it is Radarr's.
  Map<String, bool> _queued = const {};
  bool _busy = false;
  bool _again = false;
  bool _asked = false;
  // Whether the background task was last set up; null to do it again.
  bool? _watching;
  Future<void> _scheduling = Future.value();
  // What the widget was last given, and the writes to it, one at a time.
  String? _upcoming;
  Future<void> _writing = Future.value();
  // The widget still shows releases from servers since changed.
  bool _foreign = false;
  // What the marks and the widget's releases were last made from.
  List<Object?> _marked = const [], _released = const [];
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchKind = ValueNotifier(Kind.all);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _networkChanges = _networks.receiveBroadcastStream().listen(
      (_) => _reconnect(),
    );
    _queue.addListener(_queueChanged);
    // While the app is open; the background task covers the rest.
    _sender = Timer.periodic(const Duration(seconds: 30), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) {
        _rollOver();
        _send();
        // A widget write that failed is tried again.
        if (_upcoming == null && _services != null) _publish();
      }
    });
    _start();
    _updater.check();
  }

  Future<void> _start() async {
    final Settings settings;
    try {
      settings = await Settings.load();
    } catch (e) {
      // Unreadable storage, e.g. a restored backup, or a passing fault.
      diagnose('settings load', e);
      if (mounted) setState(() => _unreadable = true);
      return;
    }
    await _begin(settings);
  }

  void _retry() {
    setState(() => _unreadable = false);
    _start();
  }

  Future<void> _startOver() async {
    final sure = await confirm(
      context,
      title: 'Start over?',
      body: 'Saved addresses, keys and the Jellyfin sign-in are erased.',
      action: 'Erase',
    );
    if (!sure || !mounted) return;
    final Settings settings;
    try {
      settings = await Settings.reset();
    } catch (e) {
      diagnose('settings reset', e);
      widget.messenger.currentState?.showSnackBar(
        const SnackBar(content: Text('Could not erase the settings.')),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _unreadable = false);
    // Whatever the widget shows came from what was just erased.
    _foreign = true;
    await _begin(settings);
  }

  Future<void> _begin(Settings settings) async {
    try {
      await _queue.load();
    } catch (e) {
      // Nothing waiting that can be read.
      diagnose('queue load', e);
    }
    _apply(settings);
    await _send();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _networkChanges?.cancel();
    _sender?.cancel();
    _sources?.removeListener(_publish);
    _queue.dispose();
    _query.dispose();
    _searchFocus.dispose();
    _searchKind.dispose();
    super.dispose();
  }

  void _publish() {
    if (!mounted) return;
    final services = _services!;
    final downloads = services.downloads;
    Set<String> ids(bool Function(Download) test) => {
      for (final d in downloads.where(test))
        for (final id in d.titleIds) Marks.idOf(d.isMovie, id),
    };
    final downloading = ids((d) => d.active);
    final stuck = ids((d) => d.stuck);
    final queued = ids((d) => !d.active && !d.stuck);
    final waiting = _queue.keys;
    // A poll mostly finds the same badges; indexing the library again and
    // rebuilding every poster for them would be for nothing.
    final marked = [
      services.watchIndex,
      for (final l in services.libraries) l.data,
      for (final keys in [downloading, stuck, queued, waiting])
        (keys.toList()..sort()).join(','),
    ];
    if (!listEquals(marked, _marked)) {
      _marked = marked;
      widget.marks.value = Marks(
        watched: services.watchIndex,
        owned: services.owned,
        downloading: downloading,
        stuck: stuck,
        queued: queued,
        waiting: waiting,
      );
    }
    _publishUpcoming(services);
  }

  void _publishUpcoming(Services services) {
    final calendars = services.calendars;
    // Not while one is still on its way; one that failed leaves a partial list.
    final ready =
        calendars.every((c) => c.data != null || c.error != null) &&
        calendars.any((c) => c.data != null);
    if (!ready && !_foreign) return;
    final released = [
      dayOf(widget.now()),
      for (final c in calendars) ...[c.data, c.error != null],
    ];
    if (listEquals(released, _released)) return;
    _released = released;
    // Bounded by day, so a busy one never crowds out those after it.
    final days = <DateTime, int>{};
    final synced = [
      for (final c in calendars)
        if (c.data != null) ?c.updated,
    ]..sort();
    final json = jsonEncode({
      'synced': synced.firstOrNull?.toIso8601String(),
      'partial': calendars.any((c) => c.data == null || c.error != null),
      'releases': [
        for (final r in services.releases)
          if ((days[r.day] = (days[r.day] ?? 0) + 1) <= _perDay)
            {
              'day': r.day.toIso8601String().substring(0, 10),
              'title': r.media.title,
              'detail': r.detail,
              'downloaded': r.downloaded,
            },
      ],
    });
    _writing = _writing.then((_) async {
      if (json == _upcoming) return;
      try {
        await widget.device.upcoming(json);
        _upcoming = json;
        _foreign = false;
      } catch (e) {
        // The widget is a nicety: tried again, without a message.
        diagnose('widget write', e);
        _upcoming = null;
        _released = const [];
      }
    });
  }

  void _queueChanged() {
    final pending = _queue.items.where((w) => w.sendable).length;
    final more = pending > _pending;
    _pending = pending;
    _schedule();
    if (more) {
      if (!_asked) {
        _asked = true;
        widget.device.askToNotify().catchError(
          (Object e) => diagnose('notification permission', e),
        );
      }
      // Not from inside the change that is being reported.
      scheduleMicrotask(_send);
    }
    // Gone from the queue, so its server may have it now, whoever dealt with it.
    final queued = {for (final w in _queue.items) w.name: w.isMovie};
    final gone = {
      for (final MapEntry(:key, :value) in _queued.entries)
        if (!queued.containsKey(key)) value,
    };
    _queued = queued;
    for (final movies in gone) {
      _services?.changed(movies: movies);
    }
    if (_services != null) _publish();
  }

  /// Sets up or cancels the background task, one change at a time.
  void _schedule() {
    _scheduling = _scheduling.then((_) async {
      final wanted = _queue.pending;
      // An unreadable queue may still hold something.
      if (wanted == _watching || !wanted && _queue.failure != null) return;
      try {
        await widget.device.watchQueue(wanted);
        _watching = wanted;
      } catch (e) {
        // Tried again at the next look at the queue.
        diagnose('background job', e);
      }
    });
  }

  /// Adds what was waiting. A call while doing so asks for one more round.
  Future<void> _send() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        await _sendOnce();
      } while (_again);
    } finally {
      _busy = false;
    }
  }

  /// Adds what was waiting, if the servers can be reached now.
  Future<void> _sendOnce() async {
    final services = _services;
    if (services == null || !mounted) return;
    // The background task may have dealt with some.
    await _queue.load();
    // A task that could not be set up is tried again, though nothing changed.
    _schedule();
    if (!_queue.pending) return;
    final sent = await _queue.send(services);
    if (!mounted || sent.isEmpty) return;
    // Added, though still queued because it could not be cleared.
    for (final movies in {
      for (final s in sent)
        if (s.error == null && _queued.containsKey(s.title.name))
          s.title.isMovie,
    }) {
      services.changed(movies: movies);
    }
    widget.messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          [
            for (final (:title, :error) in sent)
              error == null
                  ? 'Added ${title.title}'
                  : 'Could not add ${title.title}: $error',
          ].join('\n'),
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _watching = null;
    _reconnect();
    _rollOver();
    _updater.check();
  }

  /// Yesterday's releases go once the day has changed.
  void _rollOver() {
    if (!(_services?.rollOver() ?? false)) return;
    setState(() {});
    _publish();
  }

  /// The phone may have left home, or come back.
  void _reconnect() {
    _services?.reconnect();
    _services?.refreshStale();
    _queue.resume();
    _send();
  }

  void _apply(Settings settings) {
    if (!mounted) return;
    _moves++;
    _sources?.removeListener(_publish);
    final services = Services(
      settings,
      widget.client,
      store: widget.store,
      queue: _queue,
      version: widget.version,
      now: widget.now,
    );
    final previous = _services;
    if (previous != null &&
        (previous.sonarr.identity != services.sonarr.identity ||
            previous.radarr.identity != services.radarr.identity)) {
      _foreign = true;
    }
    setState(() {
      _settings = settings;
      _services = services;
      _version++;
    });
    _marked = _released = const [];
    _queue.resume();
    _sources = Listenable.merge([
      ...services.libraries,
      ...services.calendars,
      ...services.queues,
      if (services.jellyfin.configured) services.watched,
    ])..addListener(_publish);
    _publish();
    _remember(services);
  }

  /// Saves folders and qualities now, for adding while away later.
  Future<void> _remember(Services services) async {
    for (final movies in [true, false]) {
      if (!services.arr(movies: movies).configured) continue;
      try {
        await services.choices(movies: movies);
      } catch (_) {
        // Next time.
      }
    }
  }

  void _saved(Settings settings, {bool home = true}) {
    _apply(settings);
    if (home) _select(0);
  }

  void _select(int tab) {
    _moves++;
    if (tab == _search && _tab == _search) _searchFocus.requestFocus();
    if (tab != _search) _searchFocus.unfocus();
    _services?.refreshStale();
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  Future<void> _open(Media tapped) async {
    if (widget.opening.value) return;
    // Otherwise the keyboard returns when the title page closes.
    FocusManager.instance.primaryFocus?.unfocus();
    final services = _services!;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    Route<dynamic>? top;
    navigator.popUntil((route) {
      top = route;
      return true;
    });
    final moves = _moves;
    // Back, another tab or new settings: the answer is no longer wanted.
    bool left() => !mounted || moves != _moves || !top!.isCurrent;
    widget.opening.value = true;
    final Media? media;
    try {
      media = await services.resolve(tapped);
    } catch (e) {
      if (!left()) messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    } finally {
      if (mounted) widget.opening.value = false;
    }
    if (left()) return;
    if (media == null) {
      // No id match: let the user choose from a title search.
      _query.text = tapped.title;
      _searchKind.value = tapped.isMovie ? Kind.movies : Kind.shows;
      navigator.popUntil((route) => route.isFirst);
      _select(_search);
      return;
    }
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              DetailsScreen(media: media!, services: services, onOpen: _open),
        ),
      ),
    );
  }

  Widget _page(int tab, Services services) {
    final key = ValueKey(_version);
    if (tab == _settingsTab) {
      return SettingsScreen(
        settings: _settings!,
        client: widget.client,
        store: widget.store,
        queue: _queue,
        updater: _updater,
        onSaved: _saved,
      );
    }
    return switch (tab) {
      _discover => DiscoverScreen(
        key: key,
        services: services,
        onOpen: _open,
        onSettings: () => _select(_settingsTab),
      ),
      _library => LibraryScreen(key: key, services: services, onOpen: _open),
      _search => SearchScreen(
        key: key,
        services: services,
        query: _query,
        focus: _searchFocus,
        kind: _searchKind,
        onOpen: _open,
      ),
      _ => HomeScreen(
        key: key,
        services: services,
        now: widget.now,
        onOpen: _open,
        updater: _updater,
        active: _tab == 0,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final services = _services;
    if (_unreadable) {
      return Scaffold(
        body: SafeArea(
          child: Message(
            'Your settings could not be read from this phone.',
            action: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton(onPressed: _retry, child: const Text('Try again')),
                TextButton(
                  onPressed: _startOver,
                  child: const Text('Start over'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (services == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!services.configured) {
      return OnboardingScreen(
        settings: _settings!,
        client: widget.client,
        version: widget.version,
        onDone: (settings) async {
          await settings.save();
          _saved(settings);
        },
      );
    }
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Scaffold(
        extendBody: true,
        body: SafeArea(
          bottom: false,
          child: IndexedStack(
            index: _tab,
            children: [
              for (var i = 0; i <= _search; i++)
                _visited.contains(i)
                    ? _page(i, services)
                    : const SizedBox.shrink(),
            ],
          ),
        ),
        bottomNavigationBar: FloatingNav(index: _tab, onSelect: _select),
      ),
    );
  }
}
