import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../data.dart';
import '../settings.dart';
import '../store.dart';
import '../updater.dart';
import '../widgets.dart';

/// The Settings tab.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.client,
    required this.store,
    required this.updater,
    required this.onSaved,
  });

  final Settings settings;
  final http.Client client;
  final Store store;
  final Updater updater;
  final ValueChanged<Settings> onSaved;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _fields = {
    for (final key in Settings.keys)
      key: TextEditingController(text: widget.settings[key]),
  };

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Settings get _current => Settings({
    for (final MapEntry(:key, :value) in _fields.entries)
      key: value.text.trim(),
  });

  Future<void> _test({required bool movies}) async {
    final messenger = ScaffoldMessenger.of(context);
    final arr = Services(
      _current,
      widget.client,
      store: widget.store,
    ).arr(movies: movies);
    String result;
    try {
      await arr.test();
      result = '${arr.name} connected.';
    } catch (e) {
      result = '$e';
    }
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _checkForUpdates() async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await widget.updater.check(manual: true);
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _save() async {
    final settings = _current;
    await settings.save();
    if (mounted) widget.onSaved(settings);
  }

  Widget _field(String key, String label, {String? hint, bool secret = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: _fields[key],
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: secret ? null : TextInputType.url,
        decoration: InputDecoration(labelText: label, hintText: hint),
      ),
    );
  }

  List<Widget> _server(String name, String prefix, int port, bool movies) => [
    Text(name, style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 8),
    _field('${prefix}Url', '$name address', hint: '192.168.1.10:$port'),
    _field(
      '${prefix}AltUrl',
      '$name Tailscale address (optional)',
      hint: '100.x.y.z:$port',
    ),
    _field('${prefix}Key', '$name API key', secret: true),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton(
        onPressed: () => _test(movies: movies),
        child: Text('Test $name'),
      ),
    ),
    const SizedBox(height: 24),
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.paddingOf(context).bottom + 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Settings',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          ..._server('Sonarr', 'sonarr', 8989, false),
          ..._server('Radarr', 'radarr', 7878, true),
          _field('tmdbKey', 'TMDB API key (for show lists)', secret: true),
          Text(
            'This product uses the TMDB API but is not endorsed or '
            'certified by TMDB.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Save')),
          const SizedBox(height: 32),
          Text(
            'Version ${widget.updater.version}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          UpdateCard(widget.updater),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: _checkForUpdates,
              child: const Text('Check for updates'),
            ),
          ),
        ],
      ),
    );
  }
}
