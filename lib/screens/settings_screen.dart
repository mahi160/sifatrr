import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../api.dart';
import '../data.dart';
import '../jellyfin.dart';
import '../queue.dart';
import '../settings.dart';
import '../store.dart';
import '../theme.dart';
import '../updater.dart';
import '../widgets.dart';
import 'connect.dart';
import 'onboarding.dart';

/// The Settings tab.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.client,
    required this.store,
    required this.queue,
    required this.updater,
    required this.onSaved,
  });

  final Settings settings;
  final http.Client client;
  final Store store;
  final AddQueue queue;
  final Updater updater;

  /// Called once [Settings] are stored; [home] leaves this tab.
  final void Function(Settings settings, {bool home}) onSaved;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final Fields _fields = {
    for (final key in Settings.keys)
      key: TextEditingController(text: widget.settings[key]),
  };

  bool _saving = false;

  /// Follows changes made elsewhere, keeping what is still being typed.
  @override
  void didUpdateWidget(SettingsScreen old) {
    super.didUpdateWidget(old);
    for (final key in Settings.keys) {
      if (widget.settings[key] != old.settings[key]) {
        _fields[key]!.text = widget.settings[key];
      }
    }
  }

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

  Services get _services => Services(
    _current,
    widget.client,
    store: widget.store,
    queue: widget.queue,
    version: widget.updater.version,
  );

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Whether what is saved is enough to use the server.
  bool _saved(String prefix, String secret) =>
      widget.settings['$prefix$secret'].isNotEmpty &&
      (widget.settings['${prefix}Url'].isNotEmpty ||
          widget.settings['${prefix}AltUrl'].isNotEmpty);

  Future<void> _test({required bool movies}) async {
    final prefix = movies ? 'radarr' : 'sonarr';
    if (addressProblem(_fields, prefix) case final problem?) {
      return _say(problem);
    }
    final arr = _services.arr(movies: movies);
    String result;
    try {
      await arr.test();
      result = '${arr.name} connected.';
    } catch (e) {
      result = '$e';
    }
    if (mounted) _say(result);
  }

  Future<void> _signOut() async {
    try {
      // The server signed in to, whatever is typed by now.
      await Services(
        widget.settings,
        widget.client,
        store: widget.store,
        queue: widget.queue,
        version: widget.updater.version,
      ).jellyfin.signOut();
    } catch (_) {
      // Forget the sign-in here even if the server cannot be told.
    }
    if (!mounted) return;
    for (final key in ['jellyfinToken', 'jellyfinUserId', 'jellyfinUser']) {
      _fields[key]!.clear();
    }
    await _saveSignIn();
  }

  Future<void> _checkForUpdates() async {
    final result = await widget.updater.check(manual: true);
    if (mounted) _say(result);
  }

  Future<void> _save() async {
    for (final prefix in ['sonarr', 'radarr', 'jellyfin']) {
      if (addressProblem(_fields, prefix) case final problem?) {
        return _say(problem);
      }
    }
    setState(() => _saving = true);
    await _store(_current);
    if (mounted) setState(() => _saving = false);
  }

  /// Signing in or out keeps only that, not whatever else is half typed.
  Future<void> _saveSignIn() => _store(
    Settings({
      ...widget.settings.values,
      for (final key in Settings.keys)
        if (key.startsWith('jellyfin')) key: _current[key],
    }),
    home: false,
  );

  Future<void> _store(Settings settings, {bool home = true}) async {
    try {
      await _persist(settings, home: home);
    } catch (_) {
      if (mounted) _say('Could not save the settings.');
    }
  }

  /// Saves and applies [settings], running [saved] in between. A sign-in is not
  /// taken along to an address that may be another server.
  Future<void> _persist(
    Settings settings, {
    bool home = true,
    VoidCallback? saved,
  }) async {
    var next = settings;
    var signedOut = false;
    final token = widget.settings['jellyfinToken'];
    if (token.isNotEmpty &&
        next['jellyfinToken'] == token &&
        !await _sameJellyfin(next)) {
      next = Settings({
        ...next.values,
        'jellyfinToken': '',
        'jellyfinUserId': '',
        'jellyfinUser': '',
      });
      signedOut = true;
    }
    await next.save();
    saved?.call();
    if (!mounted) return;
    widget.onSaved(next, home: home && !signedOut);
    if (signedOut) {
      _say(
        'Sign in to Jellyfin again: the new address could not be confirmed as '
        'the same server.',
      );
    }
  }

  static Set<String> _jellyfinAddresses(Settings s) => {
    for (final key in ['jellyfinUrl', 'jellyfinAltUrl'])
      if (s[key].isNotEmpty) normalizeUrl(s[key]),
  };

  /// Whether every address new in [next] answers as the saved server.
  Future<bool> _sameJellyfin(Settings next) async {
    final old = _jellyfinAddresses(widget.settings);
    final added = _jellyfinAddresses(next).difference(old);
    if (added.isEmpty) return true;
    Future<Object?> id(String url) async {
      try {
        final info = await Jellyfin(
          urls: [url],
          token: '',
          userId: '',
          deviceId: widget.settings['deviceId'],
          version: widget.updater.version,
          client: widget.client,
        ).get('System/Info/Public', null, const Duration(seconds: 6));
        return (info as Map)['Id'];
      } catch (_) {
        return null;
      }
    }

    final known = (await Future.wait(old.map(id))).nonNulls.toSet();
    return (await Future.wait(added.map(id))).every(known.contains);
  }

  void _setUpAgain() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (route) => OnboardingScreen(
        settings: _current,
        client: widget.client,
        version: widget.updater.version,
        // Stays open, with what was typed, unless saving works.
        onDone: (settings) => _persist(
          settings,
          saved: () {
            if (route.mounted && (ModalRoute.of(route)?.isCurrent ?? false)) {
              Navigator.pop(route);
            }
          },
        ),
      ),
    ),
  );

  Widget _section(
    String title,
    IconData icon, {
    required bool connected,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: outline),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (connected)
                const Icon(
                  Icons.check_circle,
                  size: 18,
                  color: accent,
                  semanticLabel: 'Set up',
                ),
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }

  Widget _arr(String name, String prefix, int port, IconData icon) {
    final movies = prefix == 'radarr';
    return _section(
      name,
      icon,
      connected: _saved(prefix, 'Key'),
      children: [
        ...arrFields(_fields, name, prefix, port),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => _test(movies: movies),
            icon: const Icon(Icons.wifi_tethering, size: 18),
            label: Text('Test $name'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _fields['jellyfinToken']!.text.isNotEmpty;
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
          _arr('Sonarr', 'sonarr', 8989, Icons.live_tv_rounded),
          _arr('Radarr', 'radarr', 7878, Icons.movie_filter_rounded),
          _section(
            'Jellyfin',
            Icons.play_circle_rounded,
            connected: signedIn && _saved('jellyfin', 'Token'),
            children: signedIn
                ? [
                    Text(
                      'Signed in as ${_fields['jellyfinUser']!.text}',
                      style: const TextStyle(color: muted),
                    ),
                    const SizedBox(height: 12),
                    ...addressFields(_fields, 'Jellyfin', 'jellyfin', 8096),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _saving ? null : _signOut,
                        icon: const Icon(Icons.logout, size: 18),
                        label: const Text('Sign out'),
                      ),
                    ),
                  ]
                : [
                    JellyfinSignIn(
                      fields: _fields,
                      client: widget.client,
                      version: widget.updater.version,
                      onSignedIn: _saveSignIn,
                    ),
                  ],
          ),
          _section(
            'TMDB',
            Icons.auto_awesome_rounded,
            connected: widget.settings['tmdbKey'].isNotEmpty,
            children: [
              ServerField(
                _fields['tmdbKey'],
                'TMDB API key (for show lists)',
                icon: Icons.key_outlined,
                secret: true,
              ),
              Text(
                'This product uses the TMDB API but is not endorsed or '
                'certified by TMDB.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _setUpAgain,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Run setup again'),
          ),
          const SizedBox(height: 24),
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
