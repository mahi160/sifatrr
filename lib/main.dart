import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'data.dart';
import 'images.dart';
import 'jellyfin.dart';
import 'media.dart';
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
  // An address left behind by a change of network fails soon, not in 30 seconds.
  final client = IOClient(
    HttpClient()..connectionTimeout = const Duration(seconds: 8),
  );
  runApp(TrakrrApp(client: client, store: store, version: info.version));
}

class TrakrrApp extends StatefulWidget {
  const TrakrrApp({
    super.key,
    required this.client,
    required this.store,
    required this.version,
    this.now = DateTime.now,
  });

  final http.Client client;
  final Store store;
  final String version;
  final DateTime Function() now;

  @override
  State<TrakrrApp> createState() => _TrakrrAppState();
}

class _TrakrrAppState extends State<TrakrrApp> {
  // Above the navigator, so pushed pages see it too.
  final _watched = ValueNotifier(WatchIndex.empty);

  @override
  void dispose() {
    _watched.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Images(
      store: widget.store,
      client: widget.client,
      child: Watched(
        notifier: _watched,
        child: MaterialApp(
          title: 'Trakrr',
          theme: buildTheme(),
          builder: (context, child) => AnnotatedRegion(
            value: SystemUiOverlayStyle.light.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.light,
              systemNavigationBarContrastEnforced: false,
            ),
            child: child!,
          ),
          home: Shell(
            client: widget.client,
            store: widget.store,
            version: widget.version,
            now: widget.now,
            watched: _watched,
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
    required this.version,
    required this.now,
    required this.watched,
  });

  final http.Client client;
  final Store store;
  final String version;
  final DateTime Function() now;
  final ValueNotifier<WatchIndex> watched;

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
  final _opening = ValueNotifier(false);
  final _query = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _networkChanges = _networks.receiveBroadcastStream().listen(
      (_) => _reconnect(),
    );
    Settings.load().then(
      _apply,
      // Unreadable storage (e.g. restored backup): start over in Settings.
      onError: (Object _) => _apply(Settings({})),
    );
    _updater.check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _networkChanges?.cancel();
    _opening.dispose();
    _query.dispose();
    _searchFocus.dispose();
    if (_services?.jellyfin.configured ?? false) {
      _services!.watched.removeListener(_publishWatched);
    }
    super.dispose();
  }

  void _publishWatched() {
    final services = _services;
    widget.watched.value = services != null && services.jellyfin.configured
        ? services.watched.data ?? WatchIndex.empty
        : WatchIndex.empty;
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
  }

  void _apply(Settings settings) {
    if (!mounted) return;
    if (_services?.jellyfin.configured ?? false) {
      _services!.watched.removeListener(_publishWatched);
    }
    setState(() {
      _settings = settings;
      _services = Services(
        settings,
        widget.client,
        store: widget.store,
        version: widget.version,
        now: widget.now,
      );
      _version++;
    });
    _publishWatched();
    if (_services!.jellyfin.configured) {
      _services!.watched.addListener(_publishWatched);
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
    if (_opening.value) return;
    // Otherwise the keyboard returns when the title page closes.
    FocusManager.instance.primaryFocus?.unfocus();
    final services = _services!;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    _opening.value = true;
    final Media? media;
    try {
      media = await services.resolve(tapped);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    } finally {
      if (mounted) _opening.value = false;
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
          child: Stack(
            children: [
              IndexedStack(
                index: _tab,
                children: [
                  for (var i = 0; i <= _search; i++)
                    _visited.contains(i)
                        ? _page(i, services)
                        : const SizedBox.shrink(),
                ],
              ),
              ValueListenableBuilder(
                valueListenable: _opening,
                builder: (context, opening, _) => opening
                    ? const LinearProgressIndicator()
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
        bottomNavigationBar: FloatingNav(index: _tab, onSelect: _select),
      ),
    );
  }
}
