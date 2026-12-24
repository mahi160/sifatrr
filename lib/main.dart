import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import 'media.dart';
import 'screens/details.dart';
import 'screens/discover.dart';
import 'screens/library.dart';
import 'screens/settings_screen.dart';
import 'screens/upcoming.dart';
import 'settings.dart';

void main() => runApp(SifatrrApp(client: http.Client()));

class SifatrrApp extends StatelessWidget {
  const SifatrrApp({super.key, required this.client, this.now = DateTime.now});

  final http.Client client;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFFE5484D),
      brightness: Brightness.dark,
    ).copyWith(surface: const Color(0xFF111113));
    return MaterialApp(
      title: 'Sifatrr',
      theme: ThemeData(
        colorScheme: colors,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
        ),
      ),
      home: HomeScreen(client: client, now: now),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.client, required this.now});

  final http.Client client;
  final DateTime Function() now;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Settings? _settings;
  Services? _services;
  int _tab = 0;
  // Bumping these rebuilds the tabs so they load fresh data.
  int _settingsVersion = 0;
  int _libraryVersion = 0;

  @override
  void initState() {
    super.initState();
    Settings.load().then(
      _apply,
      // Unreadable storage (e.g. restored backup): start over in Settings.
      onError: (Object _) => _apply(Settings({})),
    );
  }

  void _apply(Settings settings) {
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _services = Services(settings, widget.client);
      _settingsVersion++;
    });
  }

  Future<void> _openSettings() async {
    final saved = await Navigator.push<Settings>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SettingsScreen(settings: _settings!, client: widget.client),
      ),
    );
    if (saved != null) _apply(saved);
  }

  Future<void> _open(Media media) async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DetailsScreen(media: media, services: _services!),
      ),
    );
    if (added == true && mounted) setState(() => _libraryVersion++);
  }

  @override
  Widget build(BuildContext context) {
    final services = _services;
    if (services == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final configured = services.sonarr.configured || services.radarr.configured;
    const titles = ['Upcoming', 'Library', 'Discover'];
    final data = ValueKey((_settingsVersion, _libraryVersion));

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tab]),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: !configured
          ? Center(
              child: FilledButton(
                onPressed: _openSettings,
                child: const Text('Connect Sonarr and Radarr'),
              ),
            )
          : IndexedStack(
              index: _tab,
              children: [
                UpcomingScreen(
                  key: data,
                  services: services,
                  now: widget.now,
                  onOpen: _open,
                ),
                LibraryScreen(key: data, services: services, onOpen: _open),
                DiscoverScreen(
                  key: ValueKey(_settingsVersion),
                  services: services,
                  onOpen: _open,
                ),
              ],
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.calendar_today_outlined),
            label: 'Upcoming',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            label: 'Discover',
          ),
        ],
      ),
    );
  }
}
