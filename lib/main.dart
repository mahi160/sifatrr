import 'dart:async';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'data.dart';
import 'images.dart';
import 'media.dart';
import 'screens/details.dart';
import 'screens/discover.dart';
import 'screens/home.dart';
import 'screens/library.dart';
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
    SifatrrApp(client: http.Client(), store: store, version: info.version),
  );
}

class SifatrrApp extends StatelessWidget {
  const SifatrrApp({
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
  Widget build(BuildContext context) {
    return Images(
      store: store,
      client: client,
      child: MaterialApp(
        title: 'Sifatrr',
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
        home: Shell(client: client, store: store, version: version, now: now),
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
  });

  final http.Client client;
  final Store store;
  final String version;
  final DateTime Function() now;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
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
  bool _opening = false;
  final _query = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    _query.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _services?.refreshStale();
    _updater.check();
  }

  void _apply(Settings settings) {
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _services = Services(
        settings,
        widget.client,
        store: widget.store,
        now: widget.now,
      );
      _version++;
    });
  }

  Future<void> _saved(Settings settings) async {
    // Saved lists may belong to the previous server.
    await widget.store.clear('data');
    _apply(settings);
    _select(0);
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
    if (_opening) return;
    final services = _services!;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _opening = true);
    final Media? media;
    try {
      media = await services.resolve(tapped);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return;
    } finally {
      if (mounted) setState(() => _opening = false);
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
    if (!services.configured) {
      return Center(
        child: FilledButton(
          onPressed: () => _select(_settingsTab),
          child: const Text('Connect Sonarr and Radarr'),
        ),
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
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final services = _services;
    if (services == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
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
              if (_opening) const LinearProgressIndicator(),
            ],
          ),
        ),
        bottomNavigationBar: FloatingNav(index: _tab, onSelect: _select),
      ),
    );
  }
}
