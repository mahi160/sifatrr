import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'data.dart';
import 'device.dart';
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
  late final _updater = Updater(
    client: widget.client,
    store: widget.store,
    version: widget.version,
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
  String? _upcoming;
  final _query = TextEditingController();
  final _searchFocus = FocusNode();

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
      if (state == null || state == AppLifecycleState.resumed) _send();
    });
    _start();
    _updater.check();
  }

  Future<void> _start() async {
    Settings settings;
    try {
      settings = await Settings.load();
    } catch (_) {
      // Unreadable storage (e.g. restored backup): start over in Settings.
      settings = Settings({});
    }
    try {
      await _queue.load();
    } catch (_) {
      // Nothing waiting that can be read.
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
    widget.marks.value = Marks(
      watched: services.watchIndex,
      owned: services.owned,
      downloading: ids((d) => !d.stuck),
      stuck: ids((d) => d.stuck),
      waiting: _queue.keys,
    );
    _publishUpcoming(services);
  }

  void _publishUpcoming(Services services) {
    if (services.calendars.any((c) => c.data == null)) return;
    final json = jsonEncode([
      for (final r in services.releases.take(30))
        {
          'day': r.day.toIso8601String().substring(0, 10),
          'title': r.media.title,
          'detail': r.detail,
          'downloaded': r.downloaded,
        },
    ]);
    if (json == _upcoming) return;
    _upcoming = json;
    // The widget is a nicety; failing to update it is not worth a message.
    widget.device.upcoming(json).ignore();
  }

  void _queueChanged() {
    final pending = _queue.items.where((w) => w.error == null).length;
    final more = pending > _pending;
    if ((pending > 0) != (_pending > 0)) {
      widget.device.watchQueue(pending > 0).ignore();
    }
    _pending = pending;
    if (more) {
      widget.device.askToNotify().ignore();
      // Not from inside the change that is being reported.
      scheduleMicrotask(_send);
    }
    if (_services != null) _publish();
  }

  /// Adds what was waiting, if the servers can be reached now.
  Future<void> _send() async {
    final services = _services;
    if (services == null || !mounted) return;
    // The background task may have dealt with some.
    await _queue.load();
    if (!_queue.pending) return;
    final sent = await _queue.send(services);
    if (!mounted || sent.isEmpty) return;
    for (final movies in {for (final s in sent) s.title.isMovie}) {
      services.library(movies: movies).load(force: true);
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
    _reconnect();
    _updater.check();
  }

  /// The phone may have left home, or come back.
  void _reconnect() {
    _services?.reconnect();
    _services?.refreshStale();
    _send();
  }

  void _apply(Settings settings) {
    if (!mounted) return;
    _sources?.removeListener(_publish);
    final services = Services(
      settings,
      widget.client,
      store: widget.store,
      queue: _queue,
      version: widget.version,
      now: widget.now,
    );
    setState(() {
      _settings = settings;
      _services = services;
      _version++;
    });
    _upcoming = null;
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
    widget.opening.value = true;
    final Media? media;
    try {
      media = await services.resolve(tapped);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    } finally {
      if (mounted) widget.opening.value = false;
    }
    if (media == null) {
      // No id match: let the user choose from a title search.
      _query.text = tapped.title;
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
