import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../settings.dart';

/// Pops the saved [Settings].
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.client,
  });

  final Settings settings;
  final http.Client client;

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
    final arr = Services(_current, widget.client).arr(movies: movies);
    String result;
    try {
      await arr.test();
      result = '${arr.name} connected.';
    } catch (e) {
      result = '$e';
    }
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _save() async {
    final settings = _current;
    await settings.save();
    if (mounted) Navigator.pop(context, settings);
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
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._server('Sonarr', 'sonarr', 8989, false),
            ..._server('Radarr', 'radarr', 7878, true),
            _field('tmdbKey', 'TMDB API key (optional)', secret: true),
            Text(
              'This product uses the TMDB API but is not endorsed or '
              'certified by TMDB.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _save, child: const Text('Save')),
          ],
        ),
      ),
    );
  }
}
