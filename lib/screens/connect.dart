import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../jellyfin.dart';
import '../theme.dart';

typedef Fields = Map<String, TextEditingController>;

/// A settings input with a leading icon.
class ServerField extends StatelessWidget {
  const ServerField(
    this.controller,
    this.label, {
    super.key,
    required this.icon,
    this.hint,
    this.secret = false,
  });

  final TextEditingController? controller;
  final String label;
  final IconData icon;
  final String? hint;
  final bool secret;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.next,
        keyboardType: secret ? null : TextInputType.url,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Icon(icon, size: 20),
        ),
      ),
    );
  }
}

/// The two addresses every server has.
List<Widget> addressFields(
  Fields fields,
  String name,
  String prefix,
  int port,
) {
  return [
    ServerField(
      fields['${prefix}Url'],
      '$name address',
      icon: Icons.lan_outlined,
      hint: '192.168.1.10:$port',
    ),
    ServerField(
      fields['${prefix}AltUrl'],
      '$name Tailscale address (optional)',
      icon: Icons.vpn_lock_outlined,
      hint: '100.x.y.z:$port',
    ),
  ];
}

List<Widget> arrFields(Fields fields, String name, String prefix, int port) => [
  ...addressFields(fields, name, prefix, port),
  ServerField(
    fields['${prefix}Key'],
    '$name API key',
    icon: Icons.key_outlined,
    secret: true,
  ),
];

/// Signs in with a Quick Connect code, or a password that is not kept.
class JellyfinSignIn extends StatefulWidget {
  const JellyfinSignIn({
    super.key,
    required this.fields,
    required this.client,
    required this.version,
    required this.onSignedIn,
  });

  final Fields fields;
  final http.Client client;
  final String version;

  /// The token is in [fields] by the time this runs.
  final VoidCallback onSignedIn;

  @override
  State<JellyfinSignIn> createState() => _JellyfinSignInState();
}

enum _Mode { start, code, password }

class _JellyfinSignInState extends State<JellyfinSignIn> {
  static const _every = Duration(seconds: 3);

  _Mode _mode = _Mode.start;
  String _code = '';
  String? _error;
  bool _busy = false;
  Timer? _poll;
  final _user = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _poll?.cancel();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Jellyfin _server() {
    final id = widget.fields['deviceId']!.text;
    return Jellyfin(
      urls: [
        widget.fields['jellyfinUrl']!.text,
        widget.fields['jellyfinAltUrl']!.text,
      ],
      token: '',
      userId: '',
      deviceId: id.isEmpty ? 'trakrr' : id,
      version: widget.version,
      client: widget.client,
    );
  }

  void _done(JellyfinSession session) {
    _poll?.cancel();
    widget.fields['jellyfinToken']!.text = session.token;
    widget.fields['jellyfinUserId']!.text = session.userId;
    widget.fields['jellyfinUser']!.text = session.userName;
    widget.onSignedIn();
  }

  Future<void> _try(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      _poll?.cancel();
      if (mounted) {
        setState(() {
          _error = '$e';
          if (_mode == _Mode.code) _mode = _Mode.start;
        });
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _quickConnect() => _try(() async {
    final server = _server();
    if (!await server.quickConnectEnabled()) {
      if (mounted) {
        setState(() {
          _mode = _Mode.password;
          _error = 'Quick Connect is off on this server.';
        });
      }
      return;
    }
    final request = await server.startQuickConnect();
    if (!mounted) return;
    setState(() {
      _mode = _Mode.code;
      _code = request.code;
    });
    var checking = false;
    _poll?.cancel();
    _poll = Timer.periodic(_every, (poll) async {
      if (checking) return;
      checking = true;
      await _try(() async {
        final bool approved;
        try {
          approved = await server.quickConnectApproved(request.secret);
        } on NetworkException {
          return; // Likely while the user is over in Jellyfin; ask again.
        }
        // Cancel may have been tapped while the server was answering.
        if (approved && poll.isActive) {
          final session = await server.finishQuickConnect(request.secret);
          if (mounted && poll.isActive) _done(session);
        }
      });
      checking = false;
    });
  });

  Future<void> _signIn() => _try(() async {
    final session = await _server().signIn(_user.text.trim(), _password.text);
    if (mounted) _done(session);
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_mode != _Mode.code)
          ...addressFields(widget.fields, 'Jellyfin', 'jellyfin', 8096),
        if (_mode == _Mode.password) ...[
          ServerField(_user, 'Username', icon: Icons.person_outline),
          ServerField(
            _password,
            'Password',
            icon: Icons.lock_outline,
            secret: true,
          ),
        ],
        if (_mode == _Mode.code) _codeCard(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_mode == _Mode.start) ...[
          FilledButton.icon(
            onPressed: _busy ? null : _quickConnect,
            icon: const Icon(Icons.pin_outlined),
            label: const Text('Sign in with Quick Connect'),
          ),
          TextButton(
            onPressed: () => setState(() => _mode = _Mode.password),
            child: const Text('Use a password instead'),
          ),
        ],
        if (_mode == _Mode.password) ...[
          FilledButton.icon(
            onPressed: _busy ? null : _signIn,
            icon: const Icon(Icons.login),
            label: const Text('Sign in'),
          ),
          TextButton(
            onPressed: () => setState(() => _mode = _Mode.start),
            child: const Text('Use Quick Connect instead'),
          ),
        ],
      ],
    );
  }

  Widget _codeCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Text(
            _code,
            style: const TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
              color: accent,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'In Jellyfin, open your profile, choose Quick Connect and enter '
            'this code.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
          TextButton(
            onPressed: () {
              _poll?.cancel();
              setState(() => _mode = _Mode.start);
            },
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
